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
		s.rejectRepair = true
		if publicationError(func() { publishVerified(d, h, a) }) == nil || d.marker(false).Hash != h.Hash {
			t.Fatal("advanced after an unverified repair")
		}
		s.rejectRepair = false
		repaired := publishVerified(d, h, a)
		restored := filepath.Join(t.TempDir(), "repaired")
		d.download(repaired, restored)
		if trialHash(restored) != trialHash(a) {
			t.Fatal("repair mismatch")
		}
		h = d.marker(false)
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

// Inject failures at the HTTP boundary, including a lost response AFTER Graph
// accepted a conditional publish. The only stores touched are synthetic.
type trialFault struct {
	base            http.RoundTripper
	code            int
	loseCommitReply bool
}

func (f *trialFault) RoundTrip(r *http.Request) (*http.Response, error) {
	if f.code != 0 && r.Method == "PUT" && strings.Contains(r.URL.Path, chunkPrefix) {
		return response(f.code, nil), nil
	}
	res, err := f.base.RoundTrip(r)
	if err == nil && f.loseCommitReply && r.Method == "PATCH" && strings.HasSuffix(r.URL.Path, "/items/marker") && res.StatusCode/100 == 2 {
		_ = res.Body.Close()
		return nil, fmt.Errorf("disconnected after server commit")
	}
	return res, err
}
func TestVerifiedTrialQuotaAuthAndLostResponse(t *testing.T) {
	s := &mockDrive{blobs: map[string][]byte{}}
	r := Request{Dir: t.TempDir(), Token: "test", Stamp: "one", Local: fixture(t, map[string]string{"test": "1"})}
	syncTest(t, s, r, "")
	first := s.hash
	r.Action = "prepare"
	r.Stamp = "two"
	r.Local = fixture(t, map[string]string{"test": "2"})
	localHash := trialHash(r.Local)
	ready := runWith(r, s.open)
	if ready.Status != "ready" {
		t.Fatal(ready)
	}
	r.Action = "publish"
	r.Transaction = ready.Transaction
	state := filepath.Join(r.Dir, "checkpoint.json")
	checkpoint, err := os.ReadFile(state)
	must(err)
	failure := &trialFault{base: s}
	open := func(token string) *drive { d := s.open(token); d.client.Transport = failure; return d }
	for _, code := range []int{401, 403, 507} {
		failure.code = code
		err := publicationError(func() { runWith(r, open) })
		if err == nil || !strings.Contains(fmt.Sprint(err), fmt.Sprint(code)) {
			t.Fatal("unexpected failure", code, err)
		}
		now, e := os.ReadFile(state)
		must(e)
		if !bytes.Equal(now, checkpoint) || s.hash != first || trialHash(r.Local) != localHash {
			t.Fatal("changed state after failed upload", code)
		}
	}
	failure.code = 0
	failure.loseCommitReply = true
	if publicationError(func() { runWith(r, open) }) == nil || s.hash == first {
		t.Fatal("did not simulate ambiguous commit")
	}
	accepted, puts := s.hash, s.payloadPuts
	now, err := os.ReadFile(state)
	must(err)
	if !bytes.Equal(now, checkpoint) {
		t.Fatal("acknowledged lost commit response")
	}
	r.Action = "prepare"
	resumed := runWith(r, s.open)
	if resumed.Status != "ready" || resumed.Transaction != ready.Transaction {
		t.Fatal(resumed)
	}
	r.Action = "publish"
	if runWith(r, s.open).Status != "committed" {
		t.Fatal("resume failed")
	}
	r.Action = "ack"
	if runWith(r, s.open).Status != "synced" || s.hash != accepted || s.payloadPuts != puts {
		t.Fatal("duplicate publish after restart")
	}
}

// A separate full snapshot must remain readable even if every incremental copy
// using a shared block has been damaged. It uses a different drive and full-ZIP format.
func TestVerifiedTrialIndependentRecovery(t *testing.T) {
	local := fixture(t, map[string]string{"synthetic-account": "TEST-002"})
	delta := &mockDrive{blobs: map[string][]byte{}}
	d := delta.open("test")
	first := publishVerified(d, d.marker(true), local)
	recovery := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
	r := Request{Action: "backup-upload", Dir: t.TempDir(), Local: local, Token: "test", Stamp: "known-good"}
	if runWith(r, recovery.open).Status != "uploaded" {
		t.Fatal("missing independent full snapshot")
	}
	key := chunkPrefix + d.indexFor(first).Blocks[0]
	delta.blobs[key][0] ^= 1
	if publicationError(func() { d.download(first, filepath.Join(t.TempDir(), "corrupt.zip")) }) == nil {
		t.Fatal("accepted corrupt restore")
	}
	restored := runWith(Request{Action: "backup-download", Token: "test", Dir: t.TempDir()}, recovery.open)
	if restored.File == "" || trialHash(restored.File) != trialHash(local) {
		t.Fatal("independent recovery mismatch")
	}
}

// While a full-archive publisher is cleaning up, another publisher already
// verified a block needed for its next revision. The old head cannot see its reference.
func TestVerifiedTrialStagedBlockDuringFullCleanup(t *testing.T) {
	s := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
	d := s.open("test")
	a := fixture(t, map[string]string{"demo": "staged"})
	first := publishVerified(d, d.marker(true), a)
	save := func(value string) string {
		r := Request{Action: "backup-upload", Dir: t.TempDir(), Token: "test", Local: fixture(t, map[string]string{"demo": value})}
		if result := runWith(r, s.open); result.Status != "uploaded" || result.Warning != "" {
			t.Fatal(result)
		}
		return d.marker(false).Hash
	}
	prev := save("full")
	candidate := d.upload(a, prev)
	h := d.marker(false)
	// This full backup retires the first incremental revision before the staged writer can claim it.
	save("newer full")
	if d.claimIfCurrent(h, candidate, h.Generation) {
		t.Fatal("stale staged writer won")
	}
	if _, found := d.readIndex(first); found {
		t.Fatal("old index should be retired")
	}
	dst := filepath.Join(t.TempDir(), "staged.zip")
	d.download(candidate, dst)
	if trialHash(dst) != trialHash(a) {
		t.Fatal("staged block lost during cleanup")
	}
}
