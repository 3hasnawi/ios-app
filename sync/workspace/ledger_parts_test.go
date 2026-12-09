package workspace

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestGrowingBackupSettings(t *testing.T) {
	var bundle bytes.Buffer
	writer := zip.NewWriter(&bundle)
	write := func(name string, raw []byte) {
		out, err := writer.Create(name)
		must(err)
		_, err = out.Write(raw)
		must(err)
	}
	// Seven complete pieces and a short tail. Base64 in the old settings file exceeds 64 MB.
	opaque := bytes.Repeat([]byte("large-ledger"), 5_000_001)
	months := contractMonthMap{"تموز 2026": json.RawMessage(`{"amount":85000.25}`)}
	settings := map[string][]byte{"bank": opaque, settlementKey: wrapLedger(months), "title": []byte("small")}
	if len(encode(settings)) <= 64_000_000 {
		t.Fatal("Test fixture is too small")
	}
	manifest := Object{"version": 12}
	writeLedgerParts(settings, manifest, write)
	write("settings.json", encode(settings))
	must(writer.Close())
	if len(encode(settings)) > 1024 || manifest["version"] != ledgerVersion {
		t.Fatal("Large ledgers still share settings.json")
	}
	z, err := zip.NewReader(bytes.NewReader(bundle.Bytes()), int64(bundle.Len()))
	must(err)
	restored := readLedgerSettings(z, manifest)
	var got contractMonthMap
	unwrapLedger(restored[settlementKey], &got)
	if !bytes.Equal(restored["bank"], opaque) || !bytes.Equal(got["تموز 2026"], months["تموز 2026"]) {
		t.Fatal("Incomplete ledger restore")
	}
	for _, f := range z.File {
		if f.Name == "ledger-part-1-1.bin" {
			f.Name = "ledger-part-damaged"
			break
		}
	}
	defer func() {
		if recover() == nil {
			t.Fatal("Accepted a missing middle piece")
		}
	}()
	readLedgerSettings(z, manifest)
}

func TestRemoveDeviceSettingFromSplitExport(t *testing.T) {
	dir := t.TempDir()
	src, dest := filepath.Join(dir, "input.zip"), filepath.Join(dir, "out.zip")
	contents := map[string][]byte{
		ledgerIndex:      encode([]ledgerPart{{"setting", "appAppearance", 4}, {"setting", "bank", 6}}),
		ledgerName(0, 0): []byte("dark"), ledgerName(1, 0): []byte("ledger"), "settings.json": []byte("{}"),
	}
	hashes := map[string][]byte{}
	for name, data := range contents {
		sum := sha256.Sum256(data)
		hashes[name] = sum[:]
	}
	man := Object{"version": ledgerVersion, "supportingDigest": supportingHash(hashes)}
	contents["manifest.json"] = encode(man)
	f, err := os.Create(src)
	must(err)
	z := zip.NewWriter(f)
	for name, data := range contents {
		w, err := z.Create(name)
		must(err)
		_, err = w.Write(data)
		must(err)
	}
	must(z.Close())
	must(f.Close())
	copyWorkspaceExport(src, dest)
	r, err := zip.OpenReader(dest)
	must(err)
	defer r.Close()
	must(decode(readEntry(&r.Reader, "manifest.json", 1_000_000), &man))
	settings := readLedgerSettings(&r.Reader, man)
	if _, leaked := settings["appAppearance"]; leaked || string(settings["bank"]) != "ledger" {
		t.Fatal("Wrong portable settings")
	}
	delete(hashes, ledgerName(1, 0))
	for _, f := range r.File {
		if f.Name == "manifest.json" {
			continue
		}
		d := sha256.Sum256(readEntry(&r.Reader, f.Name, 1_000_000))
		hashes[f.Name] = d[:]
	}
	if !bytes.Equal(supportingHash(hashes), un64(str(man, "supportingDigest"))) {
		t.Fatal("Invalid portable digest")
	}
}

func TestGrowingOneDriveIndex(t *testing.T) {
	blocks := make([]string, 65536)
	digest := sum([]byte("block"))
	for i := range blocks {
		blocks[i] = digest
	}
	data := encode(fileIndex{Format: 1, Size: int64(len(blocks)) << 20, SHA: digest, Blocks: blocks})
	if len(data) <= 4<<20 {
		t.Fatal("Index fixture too small")
	}
	revision := sum(data)
	server := &mockDrive{blobs: map[string][]byte{indexPrefix + revision: data}}
	cloud := server.open("test")
	result := cloud.indexFor(revision)
	if len(result.Blocks) != len(blocks) || result.Blocks[len(blocks)-1] != digest {
		t.Fatal("Incomplete OneDrive index")
	}
}
