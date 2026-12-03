package workspace

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

// These probes use the existing block transport with a private in-memory Graph.
// No production account, payroll record, native client setting or timer is used.
type trialMeter struct {
	transport http.RoundTripper
	sent      atomic.Int64
	received  atomic.Int64
}

func (m *trialMeter) RoundTrip(r *http.Request) (*http.Response, error) {
	res, err := m.transport.RoundTrip(r)
	if err != nil || res.StatusCode/100 != 2 || !strings.Contains(r.URL.Path, chunkPrefix) ||
		!strings.HasSuffix(r.URL.Path, ":/content") {
		return res, err
	}
	if r.Method == "PUT" {
		m.sent.Add(r.ContentLength)
	}
	if r.Method == "GET" {
		res.Body = trialBody{res.Body, &m.received}
	}
	return res, nil
}

type trialBody struct {
	io.ReadCloser
	count *atomic.Int64
}

func (b trialBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.count.Add(int64(n))
	return n, err
}

func trialArchive(t *testing.T, account, note string) string {
	t.Helper()
	file, err := os.Create(filepath.Join(t.TempDir(), "fictional.zip"))
	must(err)
	z := zip.NewWriter(file)
	base, err := zip.OpenReader(fixture(t, map[string]string{"fictional office": account}))
	must(err)
	// Keep ZIP member order deterministic to isolate one accounting edit.
	for _, name := range []string{"manifest.json", "settings.json", "months.jsonl", "employees.jsonl", "staff.jsonl", "deductions.jsonl", "accounts.jsonl"} {
		for _, member := range base.File {
			if member.Name == name {
				must(z.Copy(member))
			}
		}
	}
	must(base.Close())
	w, err := z.CreateHeader(&zip.FileHeader{Name: "fictional-unchanged-data.bin", Method: zip.Store})
	must(err)
	_, err = io.CopyN(w, rand.New(rand.NewSource(18)), 275_000_000)
	must(err)
	w, err = z.Create("fictional-note.txt")
	must(err)
	_, err = io.WriteString(w, note)
	must(err)
	must(z.Close())
	must(file.Close())
	return file.Name()
}

func trialHash(path string) [32]byte {
	file, err := os.Open(path)
	must(err)
	defer file.Close()
	h := sha256.New()
	_, err = io.Copy(h, file)
	must(err)
	return [32]byte(h.Sum(nil))
}

func TestTrialTwoDeviceBackupTraffic(t *testing.T) {
	if os.Getenv("PAYROLL_BACKUP_TRIAL") == "" {
		t.Skip("large fictional backup qualification")
	}
	server := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
	client := func() (*drive, *trialMeter) {
		d := server.open("test")
		m := &trialMeter{transport: d.client.Transport}
		d.client.Transport = m
		return d, m
	}
	desktop, sent := client()
	phone, received := client()
	publish := func(d *drive, path string) string {
		h := d.marker(true)
		id := d.upload(path, h.Hash)
		d.claim(h, id, "")
		if warning := d.pruneBackups(id); warning != "" {
			t.Fatal(warning)
		}
		return id
	}
	restore := func(d *drive, id, expected string) string {
		dest := filepath.Join(t.TempDir(), "restored.zip")
		d.download(id, dest)
		if trialHash(expected) != trialHash(dest) {
			t.Fatal("different bytes after restoring", id)
		}
		return dest
	}
	first := trialArchive(t, "TEST-0001", "original")
	id1 := publish(desktop, first)
	localPhone := restore(phone, id1, first)
	info, err := os.Stat(first)
	must(err)
	t.Logf("initial archive=%d sent=%d received=%d bytes", info.Size(), sent.sent.Load(), received.received.Load())

	second := trialArchive(t, "TEST-0002", "original")
	sent.sent.Store(0)
	received.received.Store(0)
	id2 := publish(desktop, second)
	phone.sources = []string{localPhone}
	restore(phone, id2, second)
	up, down := sent.sent.Load(), received.received.Load()
	t.Logf("one account edit: sent=%d received=%d bytes", up, down)
	if up <= 0 || down <= 0 || up >= info.Size() || down >= info.Size() {
		t.Fatal("small change did not travel incrementally")
	}
	// The earlier cloud revision must be independently restorable on a fresh device.
	fresh, _ := client()
	restore(fresh, id1, first)

	third := trialArchive(t, "TEST-0002", "edited on second device")
	id3 := publish(phone, third)
	desktop.sources = []string{second}
	sent.received.Store(0)
	restore(desktop, id3, third)
	t.Logf("return note edit: sent=%d received=%d bytes", received.sent.Load(), sent.received.Load())
	if received.sent.Load() <= 0 || sent.received.Load() <= 0 ||
		received.sent.Load() >= info.Size() || sent.received.Load() >= info.Size() {
		t.Fatal("return change did not travel incrementally")
	}
	history := fresh.history(fresh.marker(false), Request{RecentBackups: true})
	if len(history.Points) != 2 || history.Points[0].ID != id3 || history.Points[1].ID != id2 || server.blobs[indexPrefix+id1] != nil {
		t.Fatal("incorrect two-version history")
	}
	restore(fresh, id2, second)
	restore(fresh, id3, third)
}

func publicationError(f func()) (failure any) {
	defer func() { failure = recover() }()
	f()
	return nil
}

// Run these release gates explicitly while evaluating automatic incremental backups.
func TestTrialIncrementalPublicationGuards(t *testing.T) {
	if os.Getenv("PAYROLL_BACKUP_TRIAL") == "" {
		t.Skip("incremental publication qualification")
	}
	newCloud := func() (*backupGraph, *drive) {
		server := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
		return server, server.open("test")
	}
	publish := func(d *drive, path string) string {
		h := d.marker(true)
		id := d.upload(path, h.Hash)
		d.claim(h, id, "")
		return id
	}
	part := func(data string) string {
		path := filepath.Join(t.TempDir(), "fictional")
		must(os.WriteFile(path, []byte(data), 0600))
		return path
	}
	t.Run("same-size damage before publication", func(t *testing.T) {
		s, d := newCloud()
		input := part("original")
		id := publish(d, input)
		key := chunkPrefix + d.indexFor(id).Blocks[0]
		s.blobs[key] = bytes.Repeat([]byte{'?'}, len(s.blobs[key]))
		if err := publicationError(func() { publish(d, input) }); err != nil {
			if d.marker(false).Hash != id {
				t.Fatal("publication failed after advancing the cloud head")
			}
			return
		}
		if err := publicationError(func() { d.download(d.marker(false).Hash, filepath.Join(t.TempDir(), "restored")) }); err != nil {
			t.Fatalf("publication acknowledged an unreadable revision after same-size damage: %v", err)
		}
	})
	t.Run("delayed cleanup after a newer publication reuses a block", func(t *testing.T) {
		_, d := newCloud()
		a := part("fictional A")
		publish(d, a)
		publish(d, part("fictional B"))
		c := publish(d, part("fictional C"))
		latest := publish(d, a)
		// CPU/network suspension can delay C's cleanup until after the next device publishes.
		d.pruneBackups(c)
		for _, id := range []string{latest, c} {
			if err := publicationError(func() { d.download(id, filepath.Join(t.TempDir(), fmt.Sprintf("restore-%s", id))) }); err != nil {
				t.Fatalf("delayed cleanup made a retained revision unreadable: %v", err)
			}
		}
	})
}
