package workspace

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	bolt "go.etcd.io/bbolt"
	"io"
	"net/url"
	"os"
	"path/filepath"
	"time"
)

type Request struct {
	NativePlan                                    *nativePlan
	Automatic                                     bool
	SHA                                           string
	Size                                          int64
	RecentBackups                                 bool
	Action, Dir, Token, Stamp, Local, Transaction string
	Reason                                        string
	Revision, Head, Cursor                        string
	Until                                         int64
	Empty, ResumeDeferred                         bool
	Choices                                       map[string]decision
}
type Result struct {
	Plan        *nativePlan     `json:"plan,omitempty"`
	Warning     string          `json:"warning,omitempty"`
	Head        string          `json:"head,omitempty"`
	Cursor      string          `json:"cursor,omitempty"`
	Points      []historyPoint  `json:"points,omitempty"`
	Preview     *historyPreview `json:"preview,omitempty"`
	Status      string          `json:"status"`
	Error       string          `json:"error,omitempty"`
	Conflicts   []conflict      `json:"conflicts,omitempty"`
	File        string          `json:"file,omitempty"`
	Transaction string          `json:"transaction,omitempty"`
	Apply       bool            `json:"apply,omitempty"`
}
type checkpoint struct{ Folder, Marker, Base, Stamp, Generation, LastReceipt, BaseSHA string }
type prepared struct {
	Transaction, ETag, Seen, Target, Stamp, Generation, Restore string
	ChoicesDigest, SHA                                          string
	Apply, Publish, Confirmed                                   bool
}

func load(path string, v any) bool {
	b, e := os.ReadFile(path)
	if os.IsNotExist(e) {
		return false
	}
	must(e)
	must(decode(b, v))
	return true
}
func copyFile(src, dest string) {
	copyChecked(src, dest, "")
}

func archiveSHA(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	_, err = io.Copy(h, f)
	return hex.EncodeToString(h.Sum(nil)), err
}

func copyChecked(src, dest, expected string) {
	s, e := os.Open(src)
	must(e)
	defer s.Close()
	f, e := os.CreateTemp(filepath.Dir(dest), "copy-")
	must(e)
	defer os.Remove(f.Name())
	defer f.Close()
	var target io.Writer = f
	h := sha256.New()
	if expected != "" {
		target = io.MultiWriter(f, h)
	}
	_, e = io.Copy(target, s)
	must(e)
	check(expected == "" || expected == hex.EncodeToString(h.Sum(nil)), "تغيّر محتوى الملف المؤقت. أعد تجهيز المزامنة.")
	must(f.Sync())
	must(f.Close())
	must(os.Rename(f.Name(), dest))
}
func sameIndex(a, b *index) bool {
	x, e := a.db.Begin(false)
	must(e)
	defer x.Rollback()
	y, e := b.db.Begin(false)
	must(e)
	defer y.Rollback()
	ac, bc := rows(x).Cursor(), rows(y).Cursor()
	ak, av := ac.First()
	bk, bv := bc.First()
	for ak != nil && bk != nil {
		if !bytes.Equal(ak, bk) || !bytes.Equal(av, bv) {
			return false
		}
		ak, av = ac.Next()
		bk, bv = bc.Next()
	}
	return ak == nil && bk == nil
}

// Every active device retains its last acknowledged common ancestor until its local commit succeeds.

func runWith(r Request, openDrive func(string) *drive) Result {
	check(!r.Automatic && r.Action != "native-poll", "اختر رفع النسخة أو استرجاعها يدوياً.")
	check(filepath.IsAbs(r.Dir), "Missing workspace directory")
	must(os.MkdirAll(r.Dir, 0700))
	if r.Action == "note" {
		return rememberPoint(r)
	}
	lock, e := bolt.Open(filepath.Join(r.Dir, "session.lock"), 0600, &bolt.Options{Timeout: time.Second})
	must(e)
	defer lock.Close()
	stateFile := filepath.Join(r.Dir, "checkpoint.json")
	pendingFile := filepath.Join(r.Dir, "prepared.json")
	fileFor := func(transaction string) string {
		id, e := hex.DecodeString(transaction)
		check(e == nil && len(id) == 16, "Invalid sync transaction")
		return filepath.Join(r.Dir, "candidate-"+transaction+".zip")
	}
	var s checkpoint
	bound := load(stateFile, &s)
	var p prepared
	cached := func(hash string) string {
		check(validHash(hash), "Invalid revision")
		return filepath.Join(r.Dir, "revision-"+hash+".zip")
	}
	if r.Action == "backup-ack" {
		var receipt backupReceipt
		path := filepath.Join(r.Dir, "received.json")
		if bound && r.Transaction != "" && s.LastReceipt == r.Transaction && s.Stamp == r.Stamp {
			return Result{Status: "imported"}
		}
		check(bound && load(path, &receipt) && receipt.Transaction == r.Transaction && validHash(receipt.Revision), "انتهت جلسة استيراد النسخة.")
		s.BaseSHA = ""
		s.Base, s.Stamp, s.Generation, s.LastReceipt = receipt.Revision, r.Stamp, receipt.Generation, r.Transaction
		must(atomicFile(stateFile, encode(s)))
		os.Remove(path)
		return Result{Status: "imported"}
	}
	if r.Action == "ack" {
		check(load(pendingFile, &p) && r.Transaction == p.Transaction && validHash(p.Target) && p.Confirmed, "Expired sync transaction")
		candidate := fileFor(p.Transaction)
		dest := cached(p.Target)
		check(validHash(p.SHA), "أعد تجهيز المزامنة للتحقق من بصمة النسخة.")
		copyChecked(candidate, dest, p.SHA)
		s.BaseSHA = p.SHA
		previous := s.Base
		s.Generation = p.Generation
		s.Base = p.Target
		s.Stamp = r.Stamp
		must(atomicFile(stateFile, encode(s)))
		os.Remove(pendingFile)
		os.Remove(candidate)
		_ = os.RemoveAll(filepath.Join(r.Dir, "incoming-blocks"))
		if previous != "" && previous != s.Base {
			os.Remove(cached(previous))
		}
		return Result{Status: "synced"}
	}
	check(r.Token != "", "Sign in required")
	retryFile := filepath.Join(r.Dir, "retry-after.json")
	var until time.Time
	if load(retryFile, &until) && until.After(time.Now()) {
		panic(retryAfter{until})
	}
	defer func() {
		if failure := recover(); failure != nil {
			if pause, ok := failure.(retryAfter); ok {
				must(atomicFile(retryFile, encode(pause.until)))
			}
			panic(failure)
		}
	}()
	g := openDrive(r.Token)
	check(!bound || s.Folder == g.folder, "هذا الجهاز مرتبط بحساب OneDrive آخر. استخدم الحساب المرتبط.")
	readOnly := r.Action == "native-download" || r.Action == "native-received" || r.Action == "backup-download" || r.Action == "preview" || r.Action == "history"
	h := g.marker(!bound && !readOnly)
	if !bound && readOnly && h.ID == "" {
		if r.Action == "history" {
			return Result{Status: "history"}
		}
		panic("لا توجد نسخة مكتملة على OneDrive. ارفع نسخة أولاً.")
	}
	check(!bound || s.Marker == h.ID, "تغير مجلد المزامنة. تحقق من حساب OneDrive.")
	check(s.Base == "" || h.Hash != "", "Missing cloud history")
	if !bound {
		s.Folder = g.folder
		s.Marker = h.ID
		must(atomicFile(stateFile, encode(s)))
	}
	g.cacheDir = filepath.Join(r.Dir, "incoming-blocks")
	g.receiptFile = filepath.Join(r.Dir, "verified-blocks.json")
	if s.Base != "" {
		g.sources = append(g.sources, cached(s.Base))
	}
	if r.Local != "" {
		g.sources = append(g.sources, r.Local)
	}
	if !readOnly {
		g.flushNotes(r.Dir)
	}
	switch r.Action {
	case "native-upload", "native-download", "native-finish", "native-received":
		return nativeBackup(r, g, h, &s, stateFile)
	}
	if r.Action == "backup-upload" {
		check(r.Local != "", "اختر نسخة كاملة للرفع.")
		idx := g.uploadBackup(r.Local, h.Hash)
		revision := g.put(indexPrefix, encode(idx))
		generation := sum([]byte(revision))
		if !g.claimIfCurrent(h, revision, generation) {
			// رفض OneDrive نشر المؤشر قطعياً؛ نحذف ملف هذه المحاولة وحده.
			g.request("DELETE", "items/"+url.PathEscape(idx.FileID), nil, nil, 1<<20)
			panic(errRace)
		}
		s.BaseSHA = idx.SHA
		s.Base, s.Stamp, s.Generation = revision, r.Stamp, generation
		must(atomicFile(stateFile, encode(s)))
		return Result{Status: "uploaded", Warning: g.pruneBackups(revision)}
	}
	if r.Action == "backup-download" {
		return receiveBackup(r, g, h)
	}
	if r.Action == "history" {
		return g.history(h, r)
	}
	if r.Action == "preview" {
		return g.preview(h, r)
	}
	if r.Action == "restore" {
		check(s.Base == h.Hash && s.Base != "" && s.Stamp == r.Stamp, "زامن بيانات هذا الجهاز أولاً، ثم حدّث سجل المزامنة.")
		check(h.Hash == r.Head && r.Revision != h.Hash, "تغيّر سجل المزامنة أو تم اختيار النقطة الحالية. حدّث السجل.")
		point := g.findRevision(h.Hash, r.Revision)
		id := make([]byte, 16)
		_, e := rand.Read(id)
		must(e)
		transaction := hex.EncodeToString(id)
		candidate := fileFor(transaction)
		g.download(point.ID, candidate)
		p = prepared{Transaction: transaction, ETag: h.ETag, Seen: h.Hash, Stamp: r.Stamp, Generation: sum(id), Restore: point.ID, Apply: true, Publish: true}
		p.SHA = g.indexFor(point.ID).SHA
		must(atomicFile(pendingFile, encode(p)))
		return Result{Status: "ready", Transaction: transaction, File: candidate, Apply: true}
	}
	if r.Action == "publish" {
		check(load(pendingFile, &p) && r.Transaction == p.Transaction && r.Stamp == p.Stamp, "Expired sync transaction")
		candidate := fileFor(p.Transaction)
		actual, e := archiveSHA(candidate)
		must(e)
		check(validHash(p.SHA) && actual == p.SHA, "تغيّر ملف المزامنة المؤقت. أعد تجهيز المزامنة.")
		if p.Target == "" || p.Target != h.Hash {
			check(h.ETag == p.ETag && h.Hash == p.Seen, errRace.Error())
			if p.Publish {
				if p.Restore != "" {
					previous := g.indexFor(p.Seen)
					previous.Previous = p.Seen
					previous.Kind = "beforeRestore"
					previous.At = time.Now().UnixMilli()
					safety := g.put(indexPrefix, encode(previous))
					selected := g.indexFor(p.Restore)
					selected.Previous = safety
					selected.Kind = "restore"
					selected.At = time.Now().UnixMilli()
					p.Target = g.put(indexPrefix, encode(selected))
				} else {
					p.Target = g.upload(candidate, p.Seen)
				}
				check(g.indexFor(p.Target).SHA == p.SHA, "تغيّر محتوى النسخة أثناء النشر.")
				must(atomicFile(pendingFile, encode(p)))
				g.claim(h, p.Target, p.Generation)
			} else {
				check(g.indexFor(h.Hash).SHA == p.SHA, "لا يطابق الملف المحلي إصدار OneDrive.")
				p.Target = h.Hash
			}
		}
		p.Confirmed = true
		must(atomicFile(pendingFile, encode(p)))
		return Result{Status: "committed", File: candidate, Transaction: p.Transaction, Apply: p.Apply}
	}
	check(r.Action == "prepare", "Unknown action")
	choicesDigest := sum(encode(r.Choices))
	if load(pendingFile, &p) && r.Stamp == p.Stamp {
		committed := p.Target != "" && p.Target == h.Hash
		// عند تأجيل تطبيق نسخة أثناء التصفح نعيد استخدامها ما دامت البيانات والاختيارات مطابقة.
		deferred := r.ResumeDeferred && p.Apply && p.Target == "" && p.Restore == "" && p.Seen == h.Hash &&
			p.ETag == h.ETag && p.Generation == h.Generation && p.ChoicesDigest == choicesDigest
		if committed || deferred {
			candidate := fileFor(p.Transaction)
			expected := p.SHA
			if committed {
				expected = g.indexFor(p.Target).SHA
			}
			actual, err := archiveSHA(candidate)
			if committed && (err != nil || actual != expected) {
				scratch, e := os.MkdirTemp(r.Dir, "working-")
				must(e)
				defer os.RemoveAll(scratch)
				tmp := filepath.Join(scratch, "verified.zip")
				g.download(p.Target, tmp)
				must(os.Rename(tmp, candidate))
				actual, err = expected, nil
			}
			if err == nil && validHash(expected) && actual == expected {
				if p.SHA != expected {
					p.SHA = expected
					must(atomicFile(pendingFile, encode(p)))
				}
				return Result{Status: "ready", Transaction: p.Transaction, File: candidate, Apply: p.Apply}
			}
		}
	}
	// A local checkpoint and the current cloud revision suffice for the next three-way merge.
	for _, pattern := range []string{"revision-*.zip", "working-*", "copy-*", "candidate-*.zip"} {
		matches, _ := filepath.Glob(filepath.Join(r.Dir, pattern))
		for _, file := range matches {
			if s.Base != "" && file == cached(s.Base) || h.Hash != "" && file == cached(h.Hash) || p.Transaction != "" && file == fileFor(p.Transaction) {
				continue
			}
			_ = os.RemoveAll(file)
		}
	}
	if s.Base != "" && h.Hash == s.Base && s.Stamp == r.Stamp {
		return Result{Status: "synced"}
	}
	if r.Local == "" && !r.Empty && !(s.Base != "" && s.Stamp == r.Stamp) {
		return Result{Status: "export"}
	}
	if r.Empty && h.Hash == "" {
		return Result{Status: "waiting"}
	}
	scratch, e := os.MkdirTemp(r.Dir, "working-")
	must(e)
	defer os.RemoveAll(scratch)
	verifyRevision := func(revision, expected string) string {
		if expected == "" {
			expected = g.indexFor(revision).SHA
		}
		path := cached(revision)
		actual, err := archiveSHA(path)
		if err != nil && !os.IsNotExist(err) {
			must(err)
		}
		if actual != expected {
			tmp := filepath.Join(scratch, "download.zip")
			g.download(revision, tmp)
			must(os.Rename(tmp, path))
		}
		return path
	}
	remote := ""
	if h.Hash != "" {
		remote = verifyRevision(h.Hash, "")
	}
	id := make([]byte, 16)
	_, e = rand.Read(id)
	must(e)
	p = prepared{Transaction: hex.EncodeToString(id), ETag: h.ETag, Seen: h.Hash, Stamp: r.Stamp, Generation: h.Generation, ChoicesDigest: choicesDigest}
	candidate := fileFor(p.Transaction)
	localUnchanged := s.Base != "" && s.Stamp == r.Stamp
	local := r.Local
	base := ""
	if s.Base != "" {
		if s.Base == h.Hash {
			base = remote
		} else {
			base = verifyRevision(s.Base, s.BaseSHA)
		}
	}
	reconcileHistory := false
	if s.Base != "" && !r.Empty && h.Generation == s.Generation {
		if localUnchanged {
			local = base
			reconcileHistory = needsContractMerge(local, remote)
		} else if h.Hash == s.Base {
			reconcileHistory = needsContractMerge(remote, local)
		}
	}
	switch {
	case r.Empty || (localUnchanged && !reconcileHistory):
		copyFile(remote, candidate)
		p.Apply = true
	case h.Hash == s.Base && !reconcileHistory:
		copyWorkspaceExport(local, candidate)
		p.Publish = true
	default:
		idx := []*index{}
		for n, src := range []string{base, local, remote, ""} {
			db, e := openIndex(filepath.Join(scratch, fmt.Sprintf("%d.db", n)))
			must(e)
			defer db.close()
			archiveIndex(db, src)
			idx = append(idx, db)
		}
		conflicts, _, e := merge(idx[0], idx[1], idx[2], idx[3], r.Choices, s.Generation != h.Generation)
		must(e)
		if len(conflicts) > 0 {
			return Result{Status: "conflict", Conflicts: conflicts}
		}
		keepReferencedRecords(idx[3], idx[1], idx[2], idx[0])
		p.Apply = !sameIndex(idx[3], idx[1])
		p.Publish = !sameIndex(idx[3], idx[2])
		if !p.Publish {
			copyFile(remote, candidate)
		} else if !p.Apply {
			copyWorkspaceExport(local, candidate)
		} else {
			tmp := filepath.Join(scratch, "merged.zip")
			render(idx[3], tmp)
			must(os.Rename(tmp, candidate))
		}
	}
	p.SHA, e = archiveSHA(candidate)
	must(e)
	must(atomicFile(pendingFile, encode(p)))
	return Result{Status: "ready", Transaction: p.Transaction, File: candidate, Apply: p.Apply}
}
func Call(raw []byte) []byte { return CallWithTransfer(raw, nil) }
func CallWithTransfer(raw []byte, onTransfer func(bool)) []byte {
	return CallWithProgress(raw, onTransfer, nil)
}
func CallWithProgress(raw []byte, onTransfer func(bool), onProgress func(int, int64, int64)) (reply []byte) {
	defer func() {
		if e := recover(); e != nil {
			reply = encode(Result{Status: "error", Error: fmt.Sprint(e)})
		}
	}()
	var r Request
	must(decode(raw, &r))
	return encode(runWith(r, func(token string) *drive {
		g := connect(token)
		g.onProgress = onProgress
		g.onTransfer = onTransfer
		return g
	}))
}
