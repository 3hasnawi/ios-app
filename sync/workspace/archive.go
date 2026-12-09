package workspace

import (
	"archive/zip"
	"bufio"
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	bolt "go.etcd.io/bbolt"
	"howett.net/plist"
	"io"
	"math"
	"sort"
	"strings"
	"unicode/utf8"
)

const approvalVersion = 16
const rowLimit = 64 << 20
const trustFile = "salary-trust.plist"
const trustKey = "salaryTrustLedgerV1"

var b64 = base64.StdEncoding

func must(e error) {
	if e != nil {
		panic(e)
	}
}
func check(ok bool, msg string) {
	if !ok {
		panic(errors.New(msg))
	}
}
func un64(s string) []byte { b, e := b64.DecodeString(s); must(e); return b }

// Inventory grows with the records that supply the month names and execution markers.
func manifestBudget(z *zip.Reader) int64 {
	limit := int64(1_000_000)
	for _, f := range z.File {
		if f.Name == "months.jsonl" || f.Name == "settings.json" || strings.HasPrefix(f.Name, "ledger-part-") {
			limit += int64(min(f.UncompressedSize64, uint64((math.MaxInt64-1-limit)/64))) * 64
		}
	}
	return limit
}
func ledgerIndexBudget(z *zip.Reader) int64 { return max(32_000_000, int64(len(z.File))*8192) }

func readEntry(z *zip.Reader, name string, limit int64) []byte {
	f, e := z.Open(name)
	must(e)
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, limit+1))
	must(e)
	check(int64(len(b)) <= limit, "Archive member exceeds size limit")
	return b
}

type batchWriter struct {
	index *index
	tx    *bolt.Tx
	size  int
}

func (w *batchWriter) put(k string, v []byte) {
	if w.tx == nil {
		tx, e := w.index.db.Begin(true)
		must(e)
		w.tx = tx
	}
	b := rows(w.tx)
	check(b.Get([]byte(k)) == nil, "Duplicate record identity: "+k)
	must(b.Put([]byte(k), v))
	w.size += len(v) + len(k)
	if w.size > 4<<20 {
		w.flush()
	}
}
func (w *batchWriter) flush() {
	if w.tx != nil {
		must(w.tx.Commit())
		w.tx = nil
		w.size = 0
	}
}
func (w *batchWriter) stop() {
	if w.tx != nil {
		w.tx.Rollback()
	}
}
func (w *batchWriter) group(k string, m Object) {
	// Exact duplicates are allowed for legacy payroll rows. Preserve their multiplicity.
	if w.tx == nil {
		tx, e := w.index.db.Begin(true)
		must(e)
		w.tx = tx
	}
	b := rows(w.tx)
	v := b.Get([]byte(k))
	list := [][]byte{}
	if v != nil {
		must(decode(v, &list))
	}
	list = append(list, encode(m))
	sort.Slice(list, func(i, j int) bool { return bytes.Compare(list[i], list[j]) < 0 })
	must(b.Put([]byte(k), encode(list)))
	w.size += len(list[len(list)-1]) + len(k)
	if w.size > 4<<20 {
		w.flush()
	}
}
func readLines(z *zip.Reader, name string, visit func(Object)) {
	f, e := z.Open(name)
	must(e)
	defer f.Close()
	s := bufio.NewScanner(f)
	s.Buffer(make([]byte, 65536), rowLimit)
	for s.Scan() {
		var m Object
		must(decode(s.Bytes(), &m))
		check(m != nil, "Invalid accounting row")
		visit(m)
	}
	must(s.Err())
}
func number(v any) int { var n int; _, e := fmt.Sscan(fmt.Sprint(v), &n); must(e); return n }
func settingRows(w *batchWriter, k string, raw []byte) {
	var value any
	_, e := plist.Unmarshal(raw, &value)
	must(e)
	// JSON ledgers split at stable item IDs or dictionary keys. Opaque plists retain their bytes.
	data, ok := value.([]byte)
	if k == contractKey && ok && len(data) > 0 {
		contractRows(w, data)
		return
	}
	var v any
	if !ok || len(data) == 0 || decode(data, &v) != nil {
		w.put(recKey("setting", k), encode(raw))
		return
	}
	w.put(recKey("jsonSetting", k), encode(v))
}
func monthlyApprovalCount(settings map[string][]byte) (int, bool) {
	raw, exists := settings["monthlyTransferApprovalsV1"]
	if !exists {
		return 0, false
	}
	data, ok := readPlist(raw).([]byte)
	check(ok, "Invalid monthly approval register")
	if len(data) == 0 {
		return 0, false
	}
	var records []json.RawMessage
	must(decode(data, &records))
	check(records != nil, "Invalid monthly approval register")
	return len(records), true
}

func archiveIndex(i *index, path string) {
	if path == "" {
		return
	}
	z, e := zip.OpenReader(path)
	must(e)
	defer z.Close()
	var manifest Object
	must(decode(readEntry(&z.Reader, "manifest.json", manifestBudget(&z.Reader)), &manifest))
	ver := number(manifest["version"])
	check(ver >= 1 && (ver <= ledgerVersion && ver != 7), "Unsupported payroll archive")
	w := &batchWriter{index: i}
	defer w.stop()
	headers := []string{}
	if ver >= 12 {
		must(decode(readEntry(&z.Reader, "payroll-headers.json", 48<<20), &headers))
	}
	for _, section := range []string{"months", "employees", "deductions", "staff", "accounts"} {
		if section == "accounts" && ver < 2 {
			continue
		}
		readLines(&z.Reader, section+".jsonl", func(m Object) {
			switch section {
			case "months":
				m["syncEmployeeCount"] = m["employeeCount"]
				delete(m, "employeeCount")
				delete(m, "deductionCount")
				if n := m["syncEmployeeCount"]; n != nil && number(n) > 0 {
					delete(m, "summary")
				}
				delete(m, "syncEmployeeCount")
				w.put(recKey(section, str(m, "name")), encode(m))
			case "employees":
				if n := m["headerIndex"]; n != nil {
					idx := number(n)
					check(idx >= 0 && idx < len(headers), "Invalid payroll schema")
					header := headers[idx]
					id := sum([]byte(header))
					if w.tx == nil {
						tx, e := i.db.Begin(true)
						must(e)
						w.tx = tx
					}
					if rows(w.tx).Get([]byte(recKey("schema", id))) == nil {
						w.put(recKey("schema", id), []byte(header))
					}
					m["syncHeader"] = id
					delete(m, "headerIndex")
				}
				var detail map[string]any
				if raw := str(m, "details"); raw != "" {
					_ = decode(un64(raw), &detail)
				}
				identity := str(m, "name")
				for _, key := range []string{"الرقم الموحد", "الرقم الوظيفي"} {
					if id := strings.TrimSpace(str(detail, key)); id != "" && id != "0" {
						identity = key + " " + id
						break
					}
				}
				w.group(recKey(section, str(m, "month"), identity), m)
			case "deductions":
				note := str(m, "note")
				if strings.HasPrefix(note, "⟦حالة الاستقطاع:") {
					if n := strings.Index(note, "⟧"); n >= 0 {
						note = strings.TrimSpace(note[n+len("⟧"):])
					}
				}
				w.group(recKey(section, str(m, "month"), str(m, "name"), str(m, "title"), note), m)
			case "staff":
				id := str(m, "unified")
				if id == "" {
					id = str(m, "stat")
				}
				if strings.TrimSpace(id) != "" && id != "0" {
					w.group(recKey(section, id), m)
				} else {
					w.group(recKey(section, "", str(m, "name"), str(m, "mother")), m)
				}
			case "accounts":
				w.group(recKey(section, str(m, "entity")), m)
			}
		})
	}
	if ver >= 3 {
		names := map[string]bool{}
		for _, file := range z.File {
			names[file.Name] = true
		}
		var books []Object
		count := number(manifest["books"])
		check(count >= 0 && count <= len(z.File), "Invalid book count")
		budget := int64(10_000_000)
		if ver == ledgerVersion {
			budget *= int64(max(1, count))
		}
		must(decode(readEntry(&z.Reader, "books/index.json", budget), &books))
		check(len(books) == count, "Invalid book inventory")
		for _, book := range books {
			id := str(book, "id")
			check(validID(id), "Invalid PDF id")
			book["id"] = strings.ToUpper(id)
			filename := "books/" + strings.ToUpper(id) + ".pdf"
			if !names[filename] {
				filename = "books/" + id + ".pdf"
			}
			pdf := readEntry(&z.Reader, filename, 60_000_000)
			book["syncPDF"] = sum(pdf)
			w.put(recKey("books", strings.ToUpper(id)), encode(book))
			// Content address the bytes. The chosen book metadata selects its matching PDF.
			hash := sum(pdf)
			if w.tx == nil {
				tx, e := i.db.Begin(true)
				must(e)
				w.tx = tx
			}
			if rows(w.tx).Get([]byte(recKey("pdf", hash))) == nil {
				w.put(recKey("pdf", hash), pdf)
			}
		}
	}
	if ver == 14 || (ver >= 15 && manifest["refundBatchCount"] != nil) {
		counts := map[string]int{}
		readLines(&z.Reader, "refunds.jsonl", func(m Object) {
			if str(m, "id") != "draft" {
				var batch Object
				must(decode(un64(str(m, "contents")), &batch))
				counts[strings.ToUpper(str(batch, "batchID"))]++
			}
		})
		readLines(&z.Reader, "refunds.jsonl", func(m Object) {
			var batch Object
			must(decode(un64(str(m, "contents")), &batch))
			id := strings.ToUpper(str(batch, "batchID"))
			check(validID(id), "Invalid refund batch")
			if str(m, "id") == "draft" {
				id = "draft"
			}
			// Legacy histories can contain two archived instances with the same batchID. Keep both.
			archiveID := str(m, "id")
			if id == "draft" || counts[id] == 1 {
				archiveID = id
			}
			w.put(recKey("refund", archiveID), encode(batch))
		})
	}
	settings := readLedgerSettings(&z.Reader, manifest)
	if ver >= approvalVersion {
		count, _ := monthlyApprovalCount(settings)
		check((ver != approvalVersion || count > 0) && ((manifest["approvalCount"] == nil && count == 0) || (manifest["approvalCount"] != nil && number(manifest["approvalCount"]) == count)), "Invalid monthly approval count")
		_, embedded := settings[trustKey]
		check(!embedded || (ver == ledgerVersion && manifest["salaryTrustEntries"] != nil), "Unexpected embedded salary trust ledger")
		hasTrust := false
		for _, file := range z.File {
			if file.Name == trustFile {
				hasTrust = true
				break
			}
		}
		check(hasTrust == (manifest["salaryTrustEntries"] != nil), "Invalid salary trust inventory")
	}
	if ver == 15 || (ver >= approvalVersion && manifest["salaryTrustEntries"] != nil) {
		_, duplicate := settings[trustKey]
		data := readEntry(&z.Reader, trustFile, 64_000_000)
		if duplicate {
			check(ver == ledgerVersion && len(data) == 0, "Duplicate salary trust ledger")
		} else {
			check(len(data) > 0, "Missing salary trust ledger")
			settings[trustKey] = data
		}
	}
	for k, raw := range settings {
		if deviceSettings[k] {
			continue
		}
		settingRows(w, k, raw)
	}
	w.flush()
}
func validID(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i, c := range s {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
		} else if !strings.ContainsRune("abcdefABCDEF0123456789", c) {
			return false
		}
	}
	return utf8.ValidString(s)
}
