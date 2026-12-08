package workspace

import (
	"archive/zip"
	"bufio"
	"fmt"
	"io"
	"math/rand"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const trialPeople = 25000
const trialMonths = 24

// A transport fixture, not an app import: monthly records plus 128 synthetic 8 MiB scan payloads.
func largeTrialArchive(t *testing.T, path string, edit bool) int64 {
	t.Helper()
	f, err := os.Create(path)
	must(err)
	z := zip.NewWriter(f)
	account, err := z.Create("accounts.jsonl")
	must(err)
	accountValue := "TEST-0001"
	if edit {
		accountValue = "TEST-0002"
	}
	_, err = fmt.Fprintf(account, "{\"entity\":\"fixture\",\"iban\":%q}\n", accountValue)
	must(err)
	var total int64
	for _, kind := range []string{"payroll", "deductions"} {
		for month := 1; month <= trialMonths; month++ {
			out, err := z.Create(fmt.Sprintf("%s/month-%02d.jsonl", kind, month))
			must(err)
			buf := bufio.NewWriter(out)
			for id := 1; id <= trialPeople; id++ {
				amount := int64(500000 + id*3 + month)
				if kind == "deductions" {
					amount = int64(6000 + (id%13)*100)
					total += amount
				}
				_, err = fmt.Fprintf(buf, "{\"employee\":%d,\"month\":%d,\"amount\":%d}\n", id, month, amount)
				must(err)
			}
			must(buf.Flush())
		}
	}
	rng := rand.New(rand.NewSource(2936))
	for i := 0; i < 128; i++ {
		w, err := z.CreateHeader(&zip.FileHeader{Name: fmt.Sprintf("synthetic-scans/%03d.bin", i), Method: zip.Store})
		must(err)
		_, err = io.CopyN(w, rng, 8<<20)
		must(err)
	}
	must(z.Close())
	must(f.Close())
	return total
}

func TestVerifiedTrialGigabyte(t *testing.T) {
	if os.Getenv("PAYROLL_GIGABYTE_TRIAL") == "" {
		t.Skip("large isolated qualification")
	}
	dir := t.TempDir()
	local := filepath.Join(dir, "desktop.zip")
	phone := filepath.Join(dir, "phone.zip")
	total := largeTrialArchive(t, local, false)
	s := &trialVersionGraph{&mockDrive{blobs: map[string][]byte{}}, map[string]string{}}
	sender, up := trialClient(s)
	receiver, down := trialClient(s)
	sender.receiptFile = filepath.Join(dir, "desktop-receipts.json")
	original := trialHash(local)
	first := publishVerified(sender, sender.marker(true), local)
	receiver.download(first, phone)
	if trialHash(phone) != original {
		t.Fatal("first restore")
	}
	// Restart the publisher and preserve only its durable receipts.
	sender, up = trialClient(s)
	sender.receiptFile = filepath.Join(dir, "desktop-receipts.json")
	down.received.Store(0)
	if largeTrialArchive(t, local, true) != total {
		t.Fatal("unexpected fixture total")
	}
	second := publishVerified(sender, sender.marker(false), local)
	receiver.sources = []string{phone}
	want := trialHash(local)
	info, err := os.Stat(local)
	must(err)
	must(os.Remove(local)) // free the sender's temporary export after confirmation
	receiver.download(second, local)
	if trialHash(local) != want {
		t.Fatal("incremental restore")
	}
	b, err := zip.OpenReader(local)
	must(err)
	var n, sumRows int64
	for _, entry := range b.File {
		if !strings.HasPrefix(entry.Name, "deductions/") {
			continue
		}
		f, err := entry.Open()
		must(err)
		rows := bufio.NewScanner(f)
		for rows.Scan() {
			var id, month int
			var amount int64
			_, err = fmt.Sscanf(rows.Text(), "{\"employee\":%d,\"month\":%d,\"amount\":%d}", &id, &month, &amount)
			must(err)
			if amount != int64(6000+(id%13)*100) {
				t.Fatal("unexpected restored deduction")
			}
			n++
			sumRows += amount
		}
		must(rows.Err())
		must(f.Close())
	}
	must(b.Close())
	if sumRows != total || n != trialPeople*trialMonths {
		t.Fatal("deduction totals changed")
	}
	if trialHash(phone) != original {
		t.Fatal("prior device state changed during restore")
	}
	for _, bytes := range []int64{up.sent.Load(), up.received.Load(), down.received.Load()} {
		if bytes <= 0 || bytes >= info.Size()/10 {
			t.Fatal("expected incremental transfer after restart", bytes)
		}
	}
	t.Logf("archive=%d payroll=%d deductions=%d scans=128 deduction_total=%d sender_upload=%d sender_verification_download=%d receiver_download=%d hashes=match",
		info.Size(), trialPeople*trialMonths, n, total, up.sent.Load(), up.received.Load(), down.received.Load())
}
