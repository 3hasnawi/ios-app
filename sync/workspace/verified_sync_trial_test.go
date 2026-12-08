package workspace

// Private, synthetic qualification. The mobile and desktop applications do not link this file.
import (
	"bytes"
	"fmt"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Simulate opaque Graph version tags independently of the bytes. Each injected edit
// rotates its item's tag; the fallback test also models a provider omitting the tag.
type trialVersionGraph struct {
	*mockDrive
	tags map[string]string
}

func (s *trialVersionGraph) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Method == "GET" && r.URL.RawQuery == "$select=id,eTag,name" {
		key := strings.TrimPrefix(r.URL.Path, "/v1.0/me/drive/items/folder:/")
		s.mu.Lock()
		defer s.mu.Unlock()
		if _, ok := s.blobs[key]; !ok {
			return response(404, nil), nil
		}
		tag, ok := s.tags[key]
		if !ok {
			tag = "first-version"
		}
		return response(200, encode(Object{"id": key, "name": key, "eTag": tag})), nil
	}
	return s.mockDrive.RoundTrip(r)
}
func trialClient(s *trialVersionGraph) (*drive, *trialMeter) {
	d := s.open("test")
	m := &trialMeter{transport: s}
	d.client.Transport = m
	return d, m
}
func publishVerified(d *drive, expected head, path string) string {
	id := d.upload(path, expected.Hash)
	d.claim(expected, id, expected.Generation)
	return id
}

func TestVerifiedTrialFailureAndRecovery(t *testing.T) {
	s := &trialVersionGraph{&mockDrive{blobs: map[string][]byte{}}, map[string]string{}}
	d, _ := trialClient(s)

	file := func(value string) string {
		p := filepath.Join(t.TempDir(), "payload")
		must(os.WriteFile(p, []byte(value), 0600))
		return p
	}
	a, b := file("salary 1"), file("salary 2")
	first := publishVerified(d, d.marker(true), a)
	h := d.marker(false)
	key := chunkPrefix + d.indexFor(first).Blocks[0]
	for _, tag := range []string{"edited-version", ""} {
		s.tags[key] = tag
		s.blobs[key] = []byte("damaged!")
		if publicationError(func() { publishVerified(d, h, a) }) == nil || d.marker(false).Hash != first {
			t.Fatal("acknowledged corrupted existing block")
		}
	}
	s.blobs[key] = []byte("salary 1")
	second := publishVerified(d, h, b)
	if publicationError(func() { publishVerified(d, h, a) }) == nil || d.marker(false).Hash != second {
		t.Fatal("stale publisher replaced the newer head")
	}
	s.failPutAt = s.payloadPuts + 1
	if publicationError(func() { publishVerified(d, d.marker(false), file("uncommitted")) }) == nil || d.marker(false).Hash != second {
		t.Fatal("interrupted upload advanced history")
	}
	fresh, _ := trialClient(s)
	for id, path := range map[string]string{first: a, second: b} {
		dst := filepath.Join(t.TempDir(), "restored")
		fresh.download(id, dst)
		if trialHash(path) != trialHash(dst) {
			t.Fatal("unexpected restored contents")
		}
	}
}

func TestVerifiedTrialRepeatedOfflineWriters(t *testing.T) {
	s := &trialVersionGraph{&mockDrive{blobs: map[string][]byte{}}, map[string]string{}}
	d, _ := trialClient(s)
	devices := []*drive{d, s.open("test"), s.open("test")}
	rng := rand.New(rand.NewSource(8))
	h := d.marker(true)
	history := map[string][]byte{}
	dir := t.TempDir()
	for i := 0; i < 100; i++ {
		// Reusing previous contents also reuses their blocks.
		content := []byte(fmt.Sprintf("fictional payroll %d", rng.Intn(20)))
		path := filepath.Join(dir, "out")
		must(os.WriteFile(path, content, 0600))
		id := publishVerified(devices[i%3], h, path)
		history[id] = content
		if i%3 == 0 && publicationError(func() { publishVerified(devices[(i+1)%3], h, path) }) == nil {
			t.Fatal("accepted stale head")
		}
		h = d.marker(false)
	}
	for id, content := range history {
		dst := filepath.Join(dir, id)
		d.download(id, dst)
		b, err := os.ReadFile(dst)
		must(err)
		if !bytes.Equal(b, content) {
			t.Fatal("retained revision changed")
		}
	}
}

func TestVerifiedTrialTraffic(t *testing.T) {
	if os.Getenv("PAYROLL_BACKUP_TRIAL") == "" {
		t.Skip("large fictional archive")
	}
	s := &trialVersionGraph{&mockDrive{blobs: map[string][]byte{}}, map[string]string{}}
	sender, up := trialClient(s)
	receiver, down := trialClient(s)

	first := trialArchive(t, "TEST-0001", "original")
	id := publishVerified(sender, sender.marker(true), first)
	local := filepath.Join(t.TempDir(), "base")
	receiver.download(id, local)
	if trialHash(local) != trialHash(first) {
		t.Fatal("initial archive mismatch")
	}
	up.sent.Store(0)
	up.received.Store(0)
	down.received.Store(0)
	second := trialArchive(t, "TEST-0002", "original")
	id = publishVerified(sender, sender.marker(false), second)
	receiver.sources = []string{local}
	restore := filepath.Join(t.TempDir(), "new")
	receiver.download(id, restore)
	if trialHash(second) != trialHash(restore) {
		t.Fatal("restored archive mismatch")
	}
	size, err := os.Stat(second)
	must(err)
	t.Logf("archive=%d sender upload=%d sender verification download=%d receiver download=%d bytes (block bodies)", size.Size(), up.sent.Load(), up.received.Load(), down.received.Load())
	for _, n := range []int64{up.sent.Load(), up.received.Load(), down.received.Load()} {
		if n <= 0 || n >= size.Size() {
			t.Fatal("expected incremental payload", n)
		}
	}
}
