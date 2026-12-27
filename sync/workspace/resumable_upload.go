package workspace

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// The upload URL is a temporary credential. Only a client with its local
// key can reopen this plan. No access tokens or ZIP data are persisted here.
func resumableBackup(r Request, g *drive, h head, s *checkpoint, stateFile string) Result {
	// Windows supplies the verified ZIP hash separately from its revision stamp.
	if r.SHA == "" {
		r.SHA = r.Stamp
	}
	check(validHash(r.SHA) && len(r.UploadKey) == 32, "تعذّر التحقق من بيانات الرفع.")
	f, e := os.Open(r.Local)
	must(e)
	defer f.Close()
	info, e := f.Stat()
	must(e)
	check(info.Mode().IsRegular() && info.Size() > 0, "ملف النسخة غير صالح.")
	// PayrollStore verified the immutable export against this SHA before launch.
	r.Size = info.Size()
	path := filepath.Join(r.Dir, "upload-session.bin")
	block, e := aes.NewCipher(r.UploadKey)
	must(e)
	box, e := cipher.NewGCMWithRandomNonce(block)
	must(e)
	var p nativePlan
	raw, e := os.ReadFile(path)
	if e == nil {
		if plain, err := box.Open(nil, nil, raw, nil); err == nil && decode(plain, &p) == nil &&
			p.Folder == g.folder && p.Marker == h.ID && p.Size == r.Size && p.SHA == r.SHA {
			// A live session can expose an incomplete placeholder. Probe the
			// upload URL before checking for a completed destination.
			if h.Hash != p.Previous || h.ETag != p.ETag {
				must(os.Remove(path))
				panic(errRace)
			}
			if transferUpload(g, f, &p, true) {
				return commitUpload(r, g, h, s, stateFile, path, &p)
			}
			// Expired capability: check the destination once more before recreating.
			result := finishUpload(r, g, h, s, stateFile, &p)
			if result.Status == "uploaded" {
				must(os.Remove(path))
				return result
			}
		}
		must(os.Remove(path))
	} else if !os.IsNotExist(e) {
		must(e)
	}
	r.Action = "native-upload"
	plan := nativeBackup(r, g, h, s, stateFile).Plan
	must(atomicFile(path, box.Seal(nil, nil, encode(plan), nil)))
	// A lost final PUT response also invalidates the session. Query the
	// named file before reporting failure so a complete upload is published once.
	transferUpload(g, f, plan, false)
	return commitUpload(r, g, h, s, stateFile, path, plan)
}

func finishUpload(r Request, g *drive, h head, s *checkpoint, stateFile string, p *nativePlan) Result {
	r.Action = "native-finish"
	r.NativePlan = p
	return nativeBackup(r, g, h, s, stateFile)
}

func commitUpload(r Request, g *drive, h head, s *checkpoint, stateFile, path string, p *nativePlan) Result {
	result := finishUpload(r, g, h, s, stateFile, p)
	check(result.Status == "uploaded", "لم يؤكد OneDrive اكتمال الملف. أعد المحاولة.")
	must(os.Remove(path))
	return result
}

func nextUploadOffset(body []byte, size int64) int64 {
	var reply struct{ NextExpectedRanges []string }
	must(decode(body, &reply))
	const invalid = "تعذّر تأكيد موضع استئناف الرفع."
	check(len(reply.NextExpectedRanges) == 1, invalid)
	v, end, ok := strings.Cut(reply.NextExpectedRanges[0], "-")
	check(end == "" || end == strconv.FormatInt(size-1, 10), invalid)
	n, err := strconv.ParseInt(v, 10, 64)
	check(ok && err == nil && n >= 0 && n < size && n%(320<<10) == 0, invalid)
	return n
}

// A failed PUT may have reached Graph. Query its acknowledged range before
// sending any more bytes, even if the local request appeared to fail.
func transferUpload(g *drive, f *os.File, p *nativePlan, probe bool) bool {
	client := *g.client
	client.Timeout = 30 * time.Minute
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	g.setTransferring(true)
	defer g.setTransferring(false)
	const interrupted = "انقطع رفع النسخة. أعد المحاولة لاستئناف الرفع."
	const chunk int64 = 10 << 20
	buf := make([]byte, min(chunk, p.Size))
	var offset int64
	failures := 0
	for offset < p.Size {
		var req *http.Request
		var err error
		end := min(offset+chunk, p.Size)
		if probe {
			req, err = http.NewRequest("GET", p.URL, nil)
		} else {
			g.progress(Upload, offset, p.Size)
			b := buf[:end-offset]
			_, err = f.ReadAt(b, offset)
			must(err)
			req, err = http.NewRequest("PUT", p.URL, bytes.NewReader(b))
			check(err == nil, "تعذّر فتح جلسة الرفع.")
			req.Header.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", offset, end-1, p.Size))
		}
		check(err == nil, "تعذّر فتح جلسة الرفع.")
		resp, err := client.Do(req)
		var body []byte
		if err == nil {
			body, err = io.ReadAll(io.LimitReader(resp.Body, 1<<20))
			resp.Body.Close()
			if resp.StatusCode == 429 || resp.StatusCode == 503 {
				panic(retryAfter{retryDeadline(resp.Header.Get("Retry-After"), time.Now())})
			}
		}
		if err != nil || resp.StatusCode >= 500 || resp.StatusCode == 408 || resp.StatusCode == 416 {
			failures++
			check(failures <= 3, interrupted)
			time.Sleep(time.Second << (failures - 1))
			probe = true
			continue
		}
		if resp.StatusCode == 404 || resp.StatusCode == 410 {
			return false
		}
		if probe {
			check(resp.StatusCode == 200, interrupted)
			offset = nextUploadOffset(body, p.Size)
			probe = false
		} else if end < p.Size {
			check(resp.StatusCode == 202 && nextUploadOffset(body, p.Size) == end, interrupted)
			offset = end
			failures = 0
		} else {
			var saved item
			check((resp.StatusCode == 200 || resp.StatusCode == 201) && decode(body, &saved) == nil && saved.Name == p.Name && saved.Size == p.Size && saved.ID != "", interrupted)
			offset = end
		}
		g.progress(Upload, offset, p.Size)
	}
	return true
}
