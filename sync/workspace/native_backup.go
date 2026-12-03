package workspace

import (
	"net/url"
	"path/filepath"
	"time"
)

// يتولى iOS نقل الملف، ويبقى نشر الفهرس والتحقق من الحساب موحداً مع ويندوز.
type nativePlan struct {
	URL        string `json:"url"`
	Name       string `json:"name"`
	SHA        string `json:"sha"`
	Size       int64  `json:"size"`
	At         int64  `json:"at"`
	Folder     string `json:"folder"`
	Marker     string `json:"marker"`
	ETag       string `json:"etag"`
	Previous   string `json:"previous"`
	Revision   string `json:"revision"`
	Generation string `json:"generation"`
}

func nativeBackup(r Request, g *drive, h head, s *checkpoint, stateFile string) Result {
	switch r.Action {
	case "native-poll":
		// تبدأ المتابعة بعد أول تبادل مؤكد بين الجهازين فقط.
		status := "idle"
		if s.Base != "" {
			local, remote := s.Stamp != r.Stamp, s.Base != h.Hash
			switch {
			case local && remote:
				status = "review"
			case remote:
				status = "pull"
			case local:
				status = "push"
			}
		}
		return Result{Status: status, Head: h.Hash}
	case "native-upload", "native-download":
		p := &nativePlan{Folder: g.folder, Marker: h.ID, ETag: h.ETag, Previous: h.Hash, Generation: h.Generation, At: time.Now().UnixMilli()}
		if r.Action == "native-upload" {
			check(!r.Automatic || (s.Base != "" && s.Base == h.Hash && h.Hash == r.Head), errRace.Error())
			check(validHash(r.SHA) && r.Size > 0, "Invalid backup digest")
			p.Name = "payroll-backup-" + backupID() + ".zip"
			p.SHA, p.Size = r.SHA, r.Size
			c, b := g.request("POST", g.root+p.Name+":/createUploadSession", encode(Object{"item": Object{"@microsoft.graph.conflictBehavior": "fail", "name": p.Name}}), map[string]string{"Content-Type": "application/json"}, 1<<20)
			ok(c)
			var session struct{ UploadURL string }
			must(decode(b, &session))
			p.URL = session.UploadURL
		} else {
			check(h.Hash == r.Head && (!r.Automatic || r.Stamp == s.Stamp), errRace.Error())
			g.requireRetainedBackup(h, r.Revision)
			idx := g.indexFor(r.Revision)
			if idx.Format != 2 {
				return Result{Status: "legacy"}
			}
			check(validHash(idx.SHA) && idx.Size > 0 && idx.FileID != "", "Invalid backup index")
			p.SHA, p.Size, p.Revision = idx.SHA, idx.Size, r.Revision
			c, b := g.request("GET", "items/"+url.PathEscape(idx.FileID), nil, nil, 1<<20)
			ok(c)
			var metadata struct {
				URL  string `json:"@microsoft.graph.downloadUrl"`
				ID   string
				Size int64
			}
			must(decode(b, &metadata))
			check(metadata.ID == idx.FileID && metadata.Size == idx.Size, "تغيّر ملف النسخة المطلوبة.")
			p.URL = metadata.URL
		}
		u, e := url.Parse(p.URL)
		check(e == nil && u.Scheme == "https" && u.Host != "" && u.User == nil, "Invalid transfer endpoint")
		return Result{Status: "prepared", Plan: p}
	}
	p := r.NativePlan
	check(p != nil && p.Marker == h.ID && p.Folder == g.folder && validHash(p.SHA) && p.Size > 0, "تغيّر حساب النسخة.")
	if r.Action == "native-received" {
		check(r.SHA == p.SHA && r.Size == p.Size && validHash(p.Revision), "لم تتطابق بصمة النسخة.")
		transaction := backupID()
		must(atomicFile(filepath.Join(r.Dir, "received.json"), encode(backupReceipt{transaction, p.Revision, p.Generation})))
		return Result{Status: "downloaded", Transaction: transaction}
	}
	c, b := g.request("GET", g.root+url.PathEscape(p.Name)+"?$select=id,name,size", nil, nil, 1<<20)
	if c == 404 {
		return Result{Status: "incomplete"}
	}
	ok(c)
	var file item
	must(decode(b, &file))
	check(file.ID != "" && file.Name == p.Name && file.Size == p.Size, "لم يؤكد OneDrive ملف النسخة.")
	idx := fileIndex{Format: 2, FileID: file.ID, FileName: p.Name, Size: p.Size, SHA: p.SHA, At: p.At, Previous: p.Previous, Kind: "backup"}
	revision := sum(encode(idx))
	generation := sum([]byte(revision))
	if h.Hash != revision {
		check(h.ETag == p.ETag && h.Hash == p.Previous, errRace.Error())
		g.put(indexPrefix, encode(idx))
		g.claim(h, revision, generation)
	}
	s.Base, s.Generation, s.Stamp = revision, generation, r.Stamp
	must(atomicFile(stateFile, encode(s)))
	return Result{Status: "uploaded", Head: revision, Warning: g.pruneBackups(revision)}
}
