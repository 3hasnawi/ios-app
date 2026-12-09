package workspace

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"fmt"
	"howett.net/plist"
	"sort"
	"strings"
)

const ledgerVersion = 17
const ledgerIndex = "ledger-parts.json"
const ledgerChunk = 8_000_000
const settlementKey = "contractGuaranteeSettlementsV1"
const payrollArchiveKey = "contractPayrollArchiveV1"

type ledgerPart struct {
	Kind string `json:"kind"`
	Key  string `json:"key"`
	Size int    `json:"size"`
}
type contractMonthMap = map[string]json.RawMessage
type monthlyArchive struct {
	Sources   contractMonthMap `json:"sources"`
	Approvals contractMonthMap `json:"approvals"`
}

func ledgerName(i, j int) string { return fmt.Sprintf("ledger-part-%d-%d.bin", i, j) }
func wrapLedger(v any) []byte {
	b, e := plist.Marshal(encode(v), plist.BinaryFormat)
	must(e)
	return b
}
func unwrapLedger(raw []byte, v any) {
	var data []byte
	_, e := plist.Unmarshal(raw, &data)
	must(e)
	must(decode(data, v))
}
func writeLedgerParts(settings map[string][]byte, manifest Object, write func(string, []byte)) {
	parts := []ledgerPart{}
	add := func(kind, key string, data []byte) {
		check(len(data) > 0 && key != "", "Empty ledger member")
		i := len(parts)
		parts = append(parts, ledgerPart{kind, key, len(data)})
		for j := 0; len(data) > 0; j++ {
			n := min(ledgerChunk, len(data))
			write(ledgerName(i, j), data[:n])
			data = data[n:]
		}
	}
	emit := func(kind string, months contractMonthMap) {
		keys := make([]string, 0, len(months))
		for key := range months {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			add(kind, key, months[key])
		}
	}
	if raw, ok := settings[settlementKey]; ok {
		var months contractMonthMap
		unwrapLedger(raw, &months)
		check(months != nil, "Invalid settlement ledger")
		emit("settlement", months)
		settings[settlementKey] = wrapLedger(contractMonthMap{})
	}
	if raw, ok := settings[payrollArchiveKey]; ok {
		var archive monthlyArchive
		unwrapLedger(raw, &archive)
		check(archive.Sources != nil && archive.Approvals != nil, "Invalid payroll archive")
		emit("payroll", archive.Sources)
		emit("history", archive.Approvals)
		settings[payrollArchiveKey] = wrapLedger(monthlyArchive{contractMonthMap{}, contractMonthMap{}})
	}
	var remaining int64
	keys := make([]string, 0, len(settings))
	for key, raw := range settings {
		remaining += int64(len(raw))
		if key != settlementKey && key != payrollArchiveKey {
			keys = append(keys, key)
		}
	}
	sort.Slice(keys, func(i, j int) bool {
		a, b := len(settings[keys[i]]), len(settings[keys[j]])
		if a == b {
			return keys[i] < keys[j]
		}
		return a > b
	})
	for _, key := range keys {
		if remaining <= 40_000_000 {
			break
		}
		add("setting", key, settings[key])
		remaining -= int64(len(settings[key]))
		delete(settings, key)
	}
	if len(encode(settings)) > 64_000_000 {
		for _, key := range keys {
			if raw, ok := settings[key]; ok {
				add("setting", key, raw)
				delete(settings, key)
			}
		}
	}
	if len(parts) > 0 || number(manifest["version"]) == ledgerVersion {
		manifest["version"] = ledgerVersion
		write(ledgerIndex, encode(parts))
	}
}

func readLedgerSettings(z *zip.Reader, manifest Object) map[string][]byte {
	var settings map[string][]byte
	must(decode(readEntry(z, "settings.json", 64_000_000), &settings))
	members := map[string]bool{}
	for _, f := range z.File {
		if strings.HasPrefix(f.Name, "ledger-part-") {
			check(!members[f.Name], "Duplicate ledger member")
			members[f.Name] = true
		}
	}
	present := false
	for _, f := range z.File {
		if f.Name == ledgerIndex {
			check(!present, "Duplicate ledger index")
			present = true
		}
	}
	check(present == (number(manifest["version"]) == ledgerVersion), "Invalid ledger version")
	if !present {
		check(len(members) == 0, "Unexpected ledger file")
		return settings
	}
	_, inlineTrust := settings[trustKey]
	check(!inlineTrust, "Unexpected inline salary trust")
	var parts []ledgerPart
	must(decode(readEntry(z, ledgerIndex, ledgerIndexBudget(z)), &parts))
	check(parts != nil, "Missing ledger index")
	var settlements contractMonthMap
	if raw, ok := settings[settlementKey]; ok {
		unwrapLedger(raw, &settlements)
		check(settlements != nil && len(settlements) == 0, "Duplicate settlements")
	}
	var archive monthlyArchive
	if raw, ok := settings[payrollArchiveKey]; ok {
		unwrapLedger(raw, &archive)
		check(archive.Sources != nil && archive.Approvals != nil && len(archive.Sources)+len(archive.Approvals) == 0, "Duplicate contract history")
	}
	for i, p := range parts {
		check(p.Size > 0 && p.Key != "" && (p.Size-1)/ledgerChunk+1 <= len(members), "Invalid ledger part")
		var data bytes.Buffer
		for j := 0; data.Len() < p.Size; j++ {
			name := ledgerName(i, j)
			check(members[name], "Missing ledger member")
			delete(members, name)
			n := min(p.Size-data.Len(), ledgerChunk)
			piece := readEntry(z, name, int64(n))
			check(len(piece) == n, "Incomplete ledger member")
			data.Write(piece)
		}
		var months contractMonthMap
		switch p.Kind {
		case "setting":
			_, found := settings[p.Key]
			check(!found && p.Key != settlementKey && p.Key != payrollArchiveKey, "Duplicate setting")
			settings[p.Key] = data.Bytes()
			continue
		case "settlement":
			months = settlements
		case "payroll":
			months = archive.Sources
		case "history":
			months = archive.Approvals
		}
		_, found := months[p.Key]
		check(months != nil && !found && json.Valid(data.Bytes()), "Invalid month ledger")
		months[p.Key] = data.Bytes()
	}
	check(len(members) == 0, "Unlisted ledger member")
	if settlements != nil {
		settings[settlementKey] = wrapLedger(settlements)
	}
	if archive.Sources != nil {
		settings[payrollArchiveKey] = wrapLedger(archive)
	}
	return settings
}
