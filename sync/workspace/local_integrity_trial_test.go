package workspace

import (
	"archive/zip"
	"bytes"
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

func TestTrialChangedCandidateAcrossRestart(t *testing.T) {
	for _, phase := range []string{"before-publish", "resume", "ack"} {
		t.Run(phase, func(t *testing.T) {
			cloud := &mockDrive{blobs: map[string][]byte{}}
			r := Request{Dir: t.TempDir(), Token: "test", Stamp: "1", Local: fixture(t, map[string]string{"original": "100"})}
			syncTest(t, cloud, r, "")
			r.Local, r.Stamp, r.Action = fixture(t, map[string]string{"original": "100", "added": "90"}), "2", "prepare"
			p := runWith(r, cloud.open)
			r.Transaction, r.Action = p.Transaction, "publish"
			if phase != "before-publish" {
				runWith(r, cloud.open)
			}
			head := cloud.hash
			state := filepath.Join(r.Dir, "checkpoint.json")
			oldState, err := os.ReadFile(state)
			must(err)
			// ملف ZIP صالح ينقصه الحساب المضاف.
			good := trialHash(p.File)
			wrong, err := os.ReadFile(fixture(t, map[string]string{"original": "100"}))
			must(err)
			must(os.WriteFile(p.File, wrong, 0600))
			if phase == "resume" {
				r.Action = "prepare"
				r.Local = ""
			}
			if phase == "ack" {
				r.Action = "ack"
			}
			failure := publicationError(func() {
				got := runWith(r, cloud.open)
				if phase == "resume" && got.Status == "ready" && got.File != "" && trialHash(got.File) == good {
					return
				}
				t.Errorf("accepted altered candidate: %s", got.Status)
			})
			after, err := os.ReadFile(state)
			must(err)
			if (phase == "resume") != (failure == nil) || !bytes.Equal(oldState, after) || cloud.hash != head {
				t.Fatal("local or published history was not protected")
			}
		})
	}
}

func TestTrialCorruptCachedHead(t *testing.T) {
	cloud := &mockDrive{blobs: map[string][]byte{}}
	remote := Request{Dir: t.TempDir(), Token: "test", Stamp: "a", Local: fixture(t, map[string]string{"account": "100", "second": "222"})}
	syncTest(t, cloud, remote, "")
	local := Request{Dir: t.TempDir(), Token: "test", Stamp: "b", Empty: true, Action: "prepare"}
	// يحاكي إغلاق الجهاز بعد تنزيل الإصدار، ثم تلف الملف المحلي قبل المحاولة التالية.
	p := runWith(local, cloud.open)
	reference := trialHash(p.File)
	wrong, err := os.ReadFile(fixture(t, map[string]string{"account": "100"}))
	must(err)
	must(os.WriteFile(filepath.Join(local.Dir, "revision-"+cloud.hash+".zip"), wrong, 0600))
	retry := runWith(local, cloud.open)
	if retry.Status != "ready" || trialHash(retry.File) != reference {
		t.Fatal("retry offered a valid ZIP with a missing account")
	}
}

type trialRejectClaim struct{ http.RoundTripper }

func (t trialRejectClaim) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.Method == "PATCH" && req.URL.Path == "/v1.0/me/drive/items/marker" {
		return response(412, nil), nil
	}
	return t.RoundTripper.RoundTrip(req)
}
func TestTrialFailedClaimCannotAck(t *testing.T) {
	cloud := &mockDrive{blobs: map[string][]byte{}}
	r := Request{Dir: t.TempDir(), Token: "test", Stamp: "a", Local: fixture(t, map[string]string{"item": "1"})}
	syncTest(t, cloud, r, "")
	file := filepath.Join(r.Dir, "checkpoint.json")
	initial, err := os.ReadFile(file)
	must(err)
	head := cloud.hash
	r.Action, r.Stamp, r.Local = "prepare", "b", fixture(t, map[string]string{"item": "2"})
	p := runWith(r, cloud.open)
	r.Transaction, r.Action = p.Transaction, "publish"
	open := func(token string) *drive {
		d := cloud.open(token)
		d.client.Transport = trialRejectClaim{d.client.Transport}
		return d
	}
	if publicationError(func() { runWith(r, open) }) == nil {
		t.Fatal("expected conditional write refusal")
	}
	r.Action = "ack"
	if publicationError(func() { runWith(r, open) }) == nil {
		t.Fatal("recorded a revision that OneDrive rejected")
	}
	after, err := os.ReadFile(file)
	must(err)
	if !bytes.Equal(initial, after) || head != cloud.hash {
		t.Fatal("checkpoint advanced despite refusal")
	}
	r.Action = "publish"
	runWith(r, cloud.open)
	r.Action = "ack"
	runWith(r, cloud.open)
	if head == cloud.hash {
		t.Fatal("retry failed to publish")
	}
}

func TestTrialDamagedAncestorPreservesBothEdits(t *testing.T) {
	cloud := &mockDrive{blobs: map[string][]byte{}}
	a := Request{Dir: t.TempDir(), Token: "test", Stamp: "a1", Local: fixture(t, map[string]string{"shared": "1"})}
	b := Request{Dir: t.TempDir(), Token: "test", Stamp: "b1", Empty: true}
	syncTest(t, cloud, a, "")
	syncTest(t, cloud, b, "")
	base := cloud.hash
	a.Local, a.Stamp = fixture(t, map[string]string{"shared": "1", "remote": "2"}), "a2"
	syncTest(t, cloud, a, "")
	b.Local, b.Stamp, b.Empty = fixture(t, map[string]string{"shared": "1", "local": "3"}), "b2", false
	copyFile(b.Local, filepath.Join(b.Dir, "revision-"+base+".zip"))
	result := syncTest(t, cloud, b, "")
	z, err := zip.OpenReader(result.File)
	must(err)
	defer z.Close()
	rows := map[string]string{}
	readLines(&z.Reader, "accounts.jsonl", func(row Object) { rows[str(row, "entity")] = str(row, "iban") })
	if len(rows) != 3 || rows["shared"] != "1" || rows["remote"] != "2" || rows["local"] != "3" {
		t.Fatal("lost an independent edit", rows)
	}
}

// ملف قديم سليم قد يخلو من حساب أضيف لاحقًا، رغم أن بصمة الملف نفسه صحيحة.
func TestTrialOlderValidExportOfferedByChangedDevice(t *testing.T) {
	cloud := &mockDrive{blobs: map[string][]byte{}}
	older := fixture(t, map[string]string{"first": "10"})
	full := fixture(t, map[string]string{"first": "10", "second": "20"})
	r := Request{Dir: t.TempDir(), Token: "test", Stamp: "current", Local: full}
	syncTest(t, cloud, r, "")
	state := filepath.Join(r.Dir, "checkpoint.json")
	before, err := os.ReadFile(state)
	must(err)
	head := cloud.hash
	r.Stamp, r.Action, r.Local = "modified", "prepare", older
	r.Automatic = true
	if publicationError(func() { runWith(r, cloud.open) }) == nil {
		t.Fatal("automatic publication unexpectedly enabled")
	}
	r.Automatic = false
	candidate := runWith(r, cloud.open)
	if candidate.Status != "ready" || len(candidate.Conflicts) != 0 {
		t.Fatal("unexpected manual deletion policy", candidate)
	}
	z, err := zip.OpenReader(candidate.File)
	must(err)
	defer z.Close()
	rows := 0
	readLines(&z.Reader, "accounts.jsonl", func(row Object) {
		if str(row, "entity") != "first" || str(row, "iban") != "10" {
			t.Fatal(row)
		}
		rows++
	})
	after, err := os.ReadFile(state)
	must(err)
	if rows != 1 || !bytes.Equal(before, after) || head != cloud.hash {
		t.Fatal("incorrect candidate or changes during preparation")
	}
	t.Log("manual preparation accepted a valid older export with 1 of 2 accounts; automated request refused; local checkpoint and remote head still intact")
}
