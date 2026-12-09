package workspace

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// جلسة Graph ترفع ملف ZIP واحداً. يحفظ المؤشر آخر ملف مكتمل فقط.
func backupID() string {
	var id [16]byte
	_, err := rand.Read(id[:])
	must(err)
	return hex.EncodeToString(id[:])
}

func (g *drive) uploadBackup(path, previous string) fileIndex {
	f, err := os.Open(path)
	must(err)
	defer f.Close()
	info, err := f.Stat()
	must(err)
	size := info.Size()
	check(size > 0 && info.Mode().IsRegular(), "ملف النسخة الاحتياطية فارغ.")
	name := "payroll-backup-" + time.Now().UTC().Format("20060102-150405") + "-" + backupID() + ".zip"
	code, b := g.request("POST", g.root+name+":/createUploadSession", encode(Object{"item": Object{"@microsoft.graph.conflictBehavior": "fail", "name": name}}), map[string]string{"Content-Type": "application/json"}, 1<<20)
	ok(code)
	var session struct{ UploadURL string }
	must(decode(b, &session))
	u, err := url.Parse(session.UploadURL)
	check(err == nil && u.Scheme == "https" && u.Host != "" && u.User == nil, "تعذّر فتح جلسة رفع الملف.")
	const fragment int64 = 10 << 20 // مضاعف 320 كيبيبايت كما تتطلب جلسات Graph.
	digest := sha256.New()
	client := *g.client
	client.Timeout = 30 * time.Minute
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	g.setTransferring(true)
	defer g.setTransferring(false)
	g.progress(Upload, 0, size)
	var saved item
	buffer := make([]byte, min(fragment, size))
	for start := int64(0); start < size; {
		n := min(fragment, size-start)
		end := start + n
		payload := buffer[:n]
		_, err := io.ReadFull(f, payload)
		must(err)
		digest.Write(payload)
		req, err := http.NewRequest("PUT", u.String(), bytes.NewReader(payload))
		must(err)
		req.ContentLength = n
		req.Header.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end-1, size))
		resp, err := client.Do(req)
		check(err == nil, "انقطع رفع النسخة. أعد الرفع عند توفر الاتصال.")
		body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		resp.Body.Close()
		must(err)
		if resp.StatusCode == 429 || resp.StatusCode == 503 {
			panic(retryAfter{retryDeadline(resp.Header.Get("Retry-After"), time.Now())})
		}
		if end < size {
			check(resp.StatusCode == 202, "لم يؤكّد OneDrive استلام جزء الرفع.")
			var pending struct{ NextExpectedRanges []string }
			must(decode(body, &pending))
			check(len(pending.NextExpectedRanges) > 0 && strings.HasPrefix(pending.NextExpectedRanges[0], fmt.Sprintf("%d-", end)), "تعذّر تأكيد موضع استئناف رفع النسخة.")
		} else {
			check(resp.StatusCode == 201 || resp.StatusCode == 200, "لم يؤكّد OneDrive اكتمال رفع الملف.")
			must(decode(body, &saved))
			check(saved.ID != "" && saved.Name == name && saved.Size == size, "حجم النسخة المرفوعة أو اسمها غير مطابق.")
		}
		start = end
		g.progress(Upload, start, size)
	}
	return fileIndex{Format: 2, FileID: saved.ID, FileName: saved.Name, At: time.Now().UnixMilli(), Kind: "backup", Previous: previous, Size: size, SHA: hex.EncodeToString(digest.Sum(nil))}
}

func (g *drive) downloadBackup(idx fileIndex, dest string) {
	check(idx.Size > 0 && idx.Size < 1<<48 && idx.FileID != "" && validHash(idx.SHA), "فهرس النسخة غير صالح.")
	dir := filepath.Dir(dest)
	partial := filepath.Join(dir, ".onedrive-"+idx.SHA+".part")
	// The workspace session lock excludes concurrent receivers. Keep only the selected backup.
	entries, err := os.ReadDir(dir)
	must(err)
	for _, entry := range entries {
		name := entry.Name()
		hash, prefixed := strings.CutPrefix(name, ".onedrive-")
		hash, suffixed := strings.CutSuffix(hash, ".part")
		if prefixed && suffixed && validHash(hash) && name != filepath.Base(partial) {
			must(os.Remove(filepath.Join(dir, name)))
		}
	}
	_, err = os.Lstat(dest)
	check(os.IsNotExist(err), "مسار استلام النسخة مستخدم.")
	f, err := os.OpenFile(partial, os.O_RDWR|os.O_CREATE, 0600)
	must(err)
	defer f.Close()
	done, err := f.Seek(0, io.SeekEnd)
	must(err)
	if done > idx.Size {
		must(f.Truncate(0))
		done, err = f.Seek(0, io.SeekStart)
		must(err)
	}
	g.setTransferring(true)
	defer g.setTransferring(false)
	g.progress(Download, done, idx.Size)
	for attempt := 0; done < idx.Size; attempt++ {
		if attempt > 0 {
			check(attempt < 4, "انقطع تنزيل النسخة من OneDrive. اختر النسخة نفسها لإكمال التنزيل من الجزء المحفوظ.")
			time.Sleep(time.Second << (attempt - 1))
		}
		done = g.receiveBackupBytes(idx, f, done)
	}
	must(f.Sync())
	_, err = f.Seek(0, io.SeekStart)
	must(err)
	digest := sha256.New()
	length, err := io.Copy(digest, f)
	must(err)
	must(f.Close())
	if length != idx.Size || hex.EncodeToString(digest.Sum(nil)) != idx.SHA {
		must(os.Remove(partial))
		panic("لم تتطابق بصمة النسخة المستلمة. أعد تنزيلها؛ بقيت بيانات الجهاز محفوظة.")
	}
	must(os.Rename(partial, dest))
	g.progress(Download, done, idx.Size)
}

// A range must be sent to the signed download URL, not the Graph /content endpoint.
func (g *drive) receiveBackupBytes(idx fileIndex, f *os.File, start int64) int64 {
	endpoint := graph + "items/" + url.PathEscape(idx.FileID) + "/content"
	if start != 0 {
		endpoint = g.backupDownloadURL(idx)
	}
	client := *g.client
	client.Timeout = 0
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	idle := time.AfterFunc(2*time.Minute, cancel)
	defer idle.Stop()
	req, err := http.NewRequestWithContext(ctx, "GET", endpoint, nil)
	must(err)
	if start == 0 {
		req.Header.Set("Authorization", "Bearer "+g.token)
	} else {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", start))
	}
	req.Header.Set("Accept-Encoding", "identity")
	resp, err := client.Do(req)
	if err != nil {
		return start
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case 429, 503:
		panic(retryAfter{retryDeadline(resp.Header.Get("Retry-After"), time.Now())})
	case 408, 500, 502, 504:
		return start
	case 401, 403:
		// Refresh an expired signed URL on the next attempt.
		if start != 0 {
			return start
		}
		ok(resp.StatusCode)
	case http.StatusPartialContent:
		expected := fmt.Sprintf("bytes %d-%d/%d", start, idx.Size-1, idx.Size)
		check(resp.Header.Get("Content-Range") == expected, "موضع استئناف النسخة الذي أعاده OneDrive غير مطابق.")
	case http.StatusOK:
		if start != 0 {
			// Some servers ignore Range. A full response must never be appended to a prefix.
			must(f.Truncate(0))
			_, err = f.Seek(0, io.SeekStart)
			must(err)
			start = 0
			g.progress(Download, 0, idx.Size)
		}
	default:
		panic(fmt.Sprintf("تعذّر تنزيل النسخة من OneDrive (HTTP %d).", resp.StatusCode))
	}
	done := start
	buf := make([]byte, 256<<10)
	last := time.Now()
	for {
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			idle.Reset(2 * time.Minute)
			check(int64(n) <= idx.Size-done, "تجاوز الملف حجم النسخة المتوقع.")
			_, err = f.Write(buf[:n])
			must(err)
			done += int64(n)
			if time.Since(last) >= 150*time.Millisecond {
				g.progress(Download, done, idx.Size)
				last = time.Now()
			}
		}
		if readErr != nil {
			return done
		}
	}
}

type backupReceipt struct{ Transaction, Revision, Generation string }

func receiveBackup(r Request, g *drive, h head) Result {
	revision := h.Hash
	check(revision != "", "لا توجد نسخة مكتملة على OneDrive. ارفع نسخة من الجهاز الذي يحتوي بياناتك.")
	if r.Revision != "" {
		check(r.Head == h.Hash, "تغيّر سجل النسخ. حدّث القائمة.")
		g.requireRetainedBackup(h, r.Revision)
		revision = r.Revision
	}
	transaction := backupID()
	file := filepath.Join(r.Dir, "received-"+transaction+".zip")
	complete := false
	defer func() {
		if !complete {
			os.Remove(file)
		}
	}()
	g.download(revision, file)
	must(atomicFile(filepath.Join(r.Dir, "received.json"), encode(backupReceipt{transaction, revision, h.Generation})))
	complete = true
	return Result{Status: "downloaded", File: file, Transaction: transaction}
}
