package workspace

import (
	"bytes"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type uploadTestTransport func(*http.Request) (*http.Response, error)

func (tr uploadTestTransport) RoundTrip(r *http.Request) (*http.Response, error) { return tr(r) }

func TestUploadLostResponse(t *testing.T) {
	const chunk = 10 << 20
	payload := append(make([]byte, chunk), []byte("last fragment")...)
	file, err := os.CreateTemp(t.TempDir(), "test")
	must(err)
	defer file.Close()
	_, err = file.Write(payload)
	must(err)
	var got []byte
	var requests []string
	tr := uploadTestTransport(func(r *http.Request) (*http.Response, error) {
		requests = append(requests, r.Method)
		if r.Header.Get("Authorization") != "" {
			t.Fatal("token leaked to upload endpoint")
		}
		if r.Method == "GET" {
			return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"nextExpectedRanges":["10485760-10485772"]}`))}, nil
		}
		data, err := io.ReadAll(r.Body)
		must(err)
		want := fmt.Sprintf("bytes %d-%d/%d", len(got), len(got)+len(data)-1, len(payload))
		if r.Header.Get("Content-Range") != want {
			t.Fatal("incorrect range", want)
		}
		got = append(got, data...)
		if len(got) == chunk {
			return nil, io.ErrUnexpectedEOF
		}
		return &http.Response{StatusCode: 201, Body: io.NopCloser(bytes.NewReader(encode(item{ID: "x", Name: "file", Size: int64(len(got))})))}, nil
	})
	g := &drive{client: &http.Client{Transport: tr}}
	if !transferUpload(g, file, &nativePlan{URL: "https://upload.invalid/session", Name: "file", Size: int64(len(payload))}, false) || !bytes.Equal(payload, got) || strings.Join(requests, ",") != "PUT,GET,PUT" {
		t.Fatal(requests)
	}
}

func TestUploadOpenRange(t *testing.T) {
	if offset := nextUploadOffset([]byte(`{"nextExpectedRanges":["10485760-"]}`), 11542888); offset != 10<<20 {
		t.Fatal("unexpected open range offset", offset)
	}
}

func TestUploadRejectsInvalidRange(t *testing.T) {
	for _, v := range []string{"-1-", "1-", "327680-500000", "655360-", "oops", "327680-\",\"0-"} {
		t.Run(v, func(t *testing.T) {
			defer func() {
				if recover() == nil {
					t.Fatal("accepted unsafe range")
				}
			}()
			nextUploadOffset([]byte(`{"nextExpectedRanges":["`+v+`"]}`), 655360)
		})
	}
}

func TestUploadCheckpointIsolation(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "input.zip")
	must(os.WriteFile(path, []byte("abc"), 0600))
	r := Request{Dir: dir, Local: path, Stamp: sum([]byte("abc")), UploadKey: bytes.Repeat([]byte{4}, 32)}
	h := head{item: item{ID: "marker", ETag: "v1"}}
	var created int
	var methods []string
	g := &drive{folder: "account", root: "items/root:/", client: &http.Client{Transport: uploadTestTransport(func(req *http.Request) (*http.Response, error) {
		methods = append(methods, req.Method)
		code, body := 404, ""
		if req.Method == "POST" {
			created++
			code, body = 200, `{"uploadUrl":"https://upload.invalid/secret"}`
		}
		if req.URL.Host == "upload.invalid" {
			code = 429
		}
		return &http.Response{StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
	})}}
	run := func() {
		methods = nil
		defer func() {
			if _, ok := recover().(retryAfter); !ok {
				t.Fatal("expected rate limit", methods)
			}
		}()
		resumableBackup(r, g, h, &checkpoint{}, filepath.Join(dir, "state"))
	}
	run()
	raw, err := os.ReadFile(filepath.Join(dir, "upload-session.bin"))
	must(err)
	if bytes.Contains(raw, []byte("secret")) {
		t.Fatal("session URL persisted in plaintext")
	}
	run()
	if created != 1 || strings.Join(methods, ",") != "GET" {
		t.Fatal("not resumed", methods)
	}
	for i, change := range []func(){
		func() { r.Stamp = sum([]byte("def")); must(os.WriteFile(path, []byte("def"), 0600)) },
		func() { g.folder = "other" },
		func() { h.ID = "new-marker" },
		func() { r.UploadKey[0]++ },
	} {
		change()
		run()
		if created != 2+i || strings.Join(methods, ",") != "POST,PUT" {
			t.Fatal("wrong session reused", i, methods)
		}
	}
}

func TestUploadLostFinalConfirmation(t *testing.T) {
	server := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
	open := func(token string) *drive {
		g := server.open(token)
		g.client.Transport = uploadTestTransport(func(req *http.Request) (*http.Response, error) {
			if req.URL.Host == "upload.test" {
				if req.Method == "GET" {
					return response(410, nil), nil
				}
				resp, err := server.RoundTrip(req)
				must(err)
				resp.Body.Close()
				return nil, io.ErrUnexpectedEOF
			}
			return server.RoundTrip(req)
		})
		return g
	}
	data := []byte("sample data")
	dir := t.TempDir()
	path := filepath.Join(dir, "file")
	must(os.WriteFile(path, data, 0600))
	r := Request{Action: "backup-upload", Token: "test", Dir: dir, Local: path, Stamp: sum(data), UploadKey: make([]byte, 32)}
	result := runWith(r, open)
	if result.Status != "uploaded" || server.uploads != 1 || server.hash == "" {
		t.Fatal("missing or duplicate publication")
	}
	if _, err := os.Stat(filepath.Join(dir, "upload-session.bin")); !os.IsNotExist(err) {
		t.Fatal("session was not removed")
	}
}

// Simulate an interrupted process by unwinding the request after the first
// server acknowledgement. Reopen with a different local file path and client.
func TestUploadAcrossInvocations(t *testing.T) {
	server := &backupGraph{mockDrive: &mockDrive{blobs: map[string][]byte{}}}
	const chunk = 10 << 20
	data := append(bytes.Repeat([]byte{'a'}, chunk), []byte("tail")...)
	dir := t.TempDir()
	r := Request{Action: "backup-upload", Token: "test", Dir: dir, Local: filepath.Join(dir, "a"), Stamp: "windows-revision", SHA: sum(data), UploadKey: bytes.Repeat([]byte{2}, 32)}
	must(os.WriteFile(r.Local, data, 0600))
	var sent []string
	open := func(token string) *drive {
		g := server.open(token)
		g.client.Transport = uploadTestTransport(func(req *http.Request) (*http.Response, error) {
			if req.URL.Host == "upload.test" {
				if req.Method == "GET" {
					return response(200, []byte(`{"nextExpectedRanges":["10485760-10485763"]}`)), nil
				}
				sent = append(sent, req.Header.Get("Content-Range"))
				reply, err := server.RoundTrip(req)
				if len(sent) == 1 {
					reply.Body.Close()
					panic("interruption")
				}
				return reply, err
			}
			return server.RoundTrip(req)
		})
		return g
	}
	func() {
		defer func() {
			if recover() != "interruption" {
				t.Fatal("missing interruption")
			}
		}()
		runWith(r, open)
	}()
	if server.hash != "" || len(server.staged) != chunk {
		t.Fatal("partial file published or not received")
	}
	r.Local = filepath.Join(dir, "b")
	must(os.WriteFile(r.Local, data, 0600))
	result := runWith(r, open)
	if result.Status != "uploaded" || len(sent) != 2 || sent[1] != "bytes 10485760-10485763/10485764" || !bytes.Equal(server.staged, data) {
		t.Fatalf("wrong resume: %v", sent)
	}
}
