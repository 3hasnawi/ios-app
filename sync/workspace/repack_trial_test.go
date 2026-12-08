package workspace

import (
	"archive/zip"
	"crypto/sha256"
	"fmt"
	"io"
	"math/rand"
	"os"
	"path/filepath"
	"sort"
	"testing"
)

// Repeat the same logical edit with two different ZIP writers. This measurement
// compares transport representations only; the clients do not canonicalize live backups.
func TestVerifiedTrialRepackedArchive(t *testing.T) {
	if os.Getenv("PAYROLL_BACKUP_TRIAL") == "" {
		t.Skip("large fictional scan payload")
	}
	dir := t.TempDir()
	write := func(filename, account string, method uint16) {
		f, err := os.Create(filename)
		must(err)
		z := zip.NewWriter(f)
		items := []string{"accounts.jsonl", "synthetic-scan.bin"}
		if method == zip.Deflate {
			items[0], items[1] = items[1], items[0]
		}
		for _, name := range items {
			out, e := z.CreateHeader(&zip.FileHeader{Name: name, Method: method})
			must(e)
			if name == "accounts.jsonl" {
				_, e = fmt.Fprintf(out, "{\"id\":%q}\n", account)
			} else {
				_, e = io.CopyN(out, rand.New(rand.NewSource(10)), 128<<20)
			}
			must(e)
		}
		must(z.Close())
		must(f.Close())
	}
	normalize := func(src, dst string) {
		r, e := zip.OpenReader(src)
		must(e)
		defer r.Close()
		sort.Slice(r.File, func(i, j int) bool { return r.File[i].Name < r.File[j].Name })
		f, e := os.Create(dst)
		must(e)
		z := zip.NewWriter(f)
		for _, m := range r.File {
			in, e := m.Open()
			must(e)
			out, e := z.CreateHeader(&zip.FileHeader{Name: m.Name, Method: zip.Deflate})
			must(e)
			_, e = io.Copy(out, in)
			must(e)
			must(in.Close())
		}
		must(z.Close())
		must(f.Close())
	}
	fingerprints := func(path string) map[string]string {
		r, e := zip.OpenReader(path)
		must(e)
		defer r.Close()
		digests := map[string]string{}
		for _, m := range r.File {
			in, e := m.Open()
			must(e)
			h := sha256.New()
			_, e = io.Copy(h, in)
			must(e)
			must(in.Close())
			digests[m.Name] = fmt.Sprintf("%x", h.Sum(nil))
		}
		return digests
	}
	diff := func(a, b string) int64 {
		seen := map[string]bool{}
		f, e := os.Open(a)
		must(e)
		scanBlocks(f, func(id string, _ blockRef) { seen[id] = true }, nil)
		must(f.Close())
		f, e = os.Open(b)
		must(e)
		defer f.Close()
		var n int64
		scanBlocks(f, func(id string, r blockRef) {
			if !seen[id] {
				n += int64(r.size)
				seen[id] = true
			}
		}, nil)
		return n
	}
	a, b := filepath.Join(dir, "old.zip"), filepath.Join(dir, "new.zip")
	write(a, "fictional-A", zip.Store)
	write(b, "fictional-B", zip.Deflate)
	ac, bc := a+".canonical", b+".canonical"
	normalize(a, ac)
	normalize(b, bc)
	for original, regenerated := range map[string]string{a: ac, b: bc} {
		before, after := fingerprints(original), fingerprints(regenerated)
		if len(before) != len(after) {
			t.Fatal("member count changed")
		}
		for name, h := range before {
			if after[name] != h {
				t.Fatal("member changed", name)
			}
		}
	}
	info, e := os.Stat(b)
	must(e)
	raw, canonical := diff(a, b), diff(ac, bc)
	t.Logf("same 128MiB scan + one account edit, different ZIP writers: archive=%d raw_new_blocks=%d normalized_new_blocks=%d member_hashes=match", info.Size(), raw, canonical)
	if raw < info.Size()/2 || canonical >= info.Size()/8 {
		t.Fatal("unexpected re-encoding result")
	}
}
