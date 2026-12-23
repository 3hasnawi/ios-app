package lan

import (
	"bytes"
	"context"
	"encoding/binary"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestWiFiBackupRoundTrip(t *testing.T) {
	addresses, e := net.InterfaceAddrs()
	if e != nil {
		t.Fatal(e)
	}
	var ip string
	for _, a := range addresses {
		if p, e := netip.ParsePrefix(a.String()); e == nil && localIP(p.Addr()) {
			// قد يعلن ويندوز عنوان محوّل غير متاح للاستماع.
			probe, err := net.Listen("tcp4", net.JoinHostPort(p.Addr().String(), "0"))
			if err != nil {
				continue
			}
			probe.Close()
			ip = p.Addr().String()
			break
		}
	}
	if ip == "" {
		t.Skip("no private IPv4 interface in test environment")
	}
	data := bytes.Repeat([]byte("fictional records only\n"), 160000)
	if path := os.Getenv("PAYROLL_SOURCE_ARCHIVE"); path != "" {
		data, e = os.ReadFile(path)
		if e != nil {
			t.Fatal(e)
		}
	}
	for _, send := range []bool{true, false} {
		source := filepath.Join(t.TempDir(), "original.zip")
		dest := filepath.Join(t.TempDir(), "received.zip")
		if e = os.WriteFile(source, data, 0600); e != nil {
			t.Fatal(e)
		}
		pc, phone := source, dest
		if !send {
			pc, phone = dest, source
		}
		ready := make(chan string, 1)
		result := make(chan error, 1)
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		var sent, received int64
		go func() {
			result <- Serve(ctx, ip, send, pc, func(s string) error { ready <- s; return nil }, func(d, n int64) { sent = d })
		}()
		var qr string
		select {
		case qr = <-ready:
		case e := <-result:
			cancel()
			t.Fatal(e)
		}
		pass := func(code string, upload bool) error {
			return Client(ctx, code, upload, phone, func(d, n int64) { received = d })
		}
		if pass(qr, send) == nil {
			t.Fatal("wrong direction accepted")
		}
		for _, i := range []int{3, 4} {
			parts := strings.Split(qr, "|")
			parts[i] = strings.Repeat("00", 32)
			if pass(strings.Join(parts, "|"), !send) == nil {
				t.Fatal("incorrect proof accepted", i)
			}
		}
		phoneSends, err := PhoneSends(qr)
		if err != nil || phoneSends == send {
			cancel()
			t.Fatalf("incorrect phone direction: %t, %v", phoneSends, err)
		}
		if e = pass(qr, phoneSends); e != nil {
			cancel()
			t.Fatal(e)
		}
		if e = <-result; e != nil {
			cancel()
			t.Fatal(e)
		}
		actual, e := os.ReadFile(dest)
		if e != nil || !bytes.Equal(actual, data) || received != int64(len(data)) || sent != received {
			t.Fatal("transfer mismatch", e, sent, received)
		}
		if pass(qr, !send) == nil {
			t.Fatal("used QR accepted")
		}
		cancel()
	}
}

func TestWiFiIncompleteFileNeverKept(t *testing.T) {
	for _, problem := range []string{"interrupted", "digest", "exists"} {
		t.Run(problem, func(t *testing.T) {
			src, dst := net.Pipe()
			defer dst.Close()
			dest := filepath.Join(t.TempDir(), "received.zip")
			if problem == "exists" {
				if e := os.WriteFile(dest, []byte("old"), 0600); e != nil {
					t.Fatal(e)
				}
			}
			go func() {
				defer src.Close()
				if binary.Write(src, binary.BigEndian, int64(2000)) != nil {
					return
				}
				if problem == "digest" {
					src.Write(make([]byte, 2032))
				} else {
					src.Write([]byte("partial"))
				}
			}()
			err := exchange(dst, false, dest, func(int64, int64) {})
			if err == nil {
				t.Fatal("invalid transfer accepted")
			}
			actual, e := os.ReadFile(dest)
			if problem == "exists" {
				if e != nil || string(actual) != "old" {
					t.Fatal("original overwritten")
				}
			} else if !os.IsNotExist(e) {
				t.Fatal("partial file remained")
			}
		})
	}
}

func TestWiFiCancelWhileWaiting(t *testing.T) {
	l, e := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if e != nil {
		t.Fatal(e)
	}
	defer l.Close()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ready := make(chan struct{})
	result := make(chan error, 1)
	go func() {
		result <- serve(ctx, l, false, "", func(string) error { close(ready); return nil }, func(int64, int64) {})
	}()
	<-ready
	cancel()
	select {
	case e := <-result:
		if e == nil {
			t.Fatal("cancelled session succeeded")
		}
	case <-time.After(3 * time.Second):
		t.Fatal("listener still running")
	}
}

func TestWiFiRejectExternalAddress(t *testing.T) {
	for _, host := range []string{"8.8.8.8:443", "example.com:443", "127.0.0.1:8000", "0.0.0.0:1234", "192.168.1.10:0"} {
		if _, e := PhoneSends(strings.Join([]string{prefix, host, "send", strings.Repeat("aa", 32), strings.Repeat("bb", 32)}, "|")); e == nil {
			t.Fatal(host)
		}
	}
}
