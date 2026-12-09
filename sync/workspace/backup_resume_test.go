package workspace

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

type localGraphTransport struct {
	base http.RoundTripper
	host string
}

func (tr localGraphTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.URL.Host == "graph.microsoft.com" {
		r = r.Clone(r.Context())
		r.URL.Host = tr.host
	}
	return tr.base.RoundTrip(r)
}

// Exercise an actual truncated TLS response. The large mode streams an uncompressed ZIP.
func TestResumeFullBackup(t *testing.T) {
	size := 4 << 20
	if os.Getenv("PAYROLL_TEST_LARGE_RESUME") == "1" {
		size = 470 << 20
	}
	dir := t.TempDir()
	src, err := os.Create(filepath.Join(dir, "synthetic.zip"))
	must(err)
	defer src.Close()
	hash := sha256.New()
	z := zip.NewWriter(io.MultiWriter(src, hash))
	entry, err := z.CreateHeader(&zip.FileHeader{Name: "synthetic.bin", Method: zip.Store})
	must(err)
	block := make([]byte, 1<<20)
	for i := 0; i < size/len(block); i++ {
		copy(block, fmt.Sprintf("synthetic block %06d", i))
		_, err = entry.Write(block)
		must(err)
	}
	must(z.Close())
	length, err := src.Seek(0, io.SeekEnd)
	must(err)
	idx := fileIndex{FileID: "backup-test", SHA: hex.EncodeToString(hash.Sum(nil)), Size: length}
	cut := length * 57 / 100
	for _, mode := range []string{"automatic", "next import", "ignored range", "wrong range", "corrupt suffix"} {
		t.Run(mode, func(t *testing.T) {
			target := filepath.Join(t.TempDir(), "restore.zip")
			var requests atomic.Int32
			var server *httptest.Server
			server = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch r.URL.Path {
				case "/v1.0/me/drive/items/backup-test":
					if r.Header.Get("Authorization") != "Bearer test" {
						t.Error("missing Graph authorization")
					}
					fmt.Fprintf(w, `{"id":"backup-test","size":%d,"@microsoft.graph.downloadUrl":"%s/file"}`, length, server.URL)
					return
				case "/v1.0/me/drive/items/backup-test/content":
					if r.Header.Get("Authorization") != "Bearer test" {
						t.Error("missing content authorization")
					}
				case "/file":
					if r.Header.Get("Authorization") != "" {
						t.Error("Graph token sent to signed endpoint")
					}
				default:
					http.NotFound(w, r)
					return
				}
				attempt := requests.Add(1)
				if attempt == 1 {
					w.Header().Set("Content-Length", fmt.Sprint(length))
					_, err := io.Copy(w, io.NewSectionReader(src, 0, cut))
					if err != nil {
						t.Error(err)
					}
					return
				}
				if r.Header.Get("Range") != fmt.Sprintf("bytes=%d-", cut) {
					t.Error("wrong resume offset", r.Header.Get("Range"))
				}
				if mode == "next import" && attempt == 2 {
					w.WriteHeader(http.StatusServiceUnavailable)
					return
				}
				start := cut
				if mode == "ignored range" {
					start = 0
				} else {
					offset := start
					if mode == "wrong range" {
						offset++
					}
					w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", offset, length-1, length))
					w.WriteHeader(http.StatusPartialContent)
				}
				if mode == "corrupt suffix" {
					w.Write([]byte{0xff})
					start++
				}
				_, _ = io.Copy(w, io.NewSectionReader(src, start, length-start))
			}))
			defer server.Close()
			client := *server.Client()
			client.Transport = localGraphTransport{client.Transport, strings.TrimPrefix(server.URL, "https://")}
			g := drive{token: "test", client: &client}
			download := func() (failure any) {
				defer func() { failure = recover() }()
				g.downloadBackup(idx, target)
				return
			}
			failure := download()
			if mode == "next import" {
				if _, ok := failure.(retryAfter); !ok {
					t.Fatalf("expected rate limit: %v", failure)
				}
				if _, err := os.Stat(target); !os.IsNotExist(err) {
					t.Fatal("exposed partial backup")
				}
				target = filepath.Join(filepath.Dir(target), "next-transaction.zip")
				failure = download()
			}
			if mode == "wrong range" || mode == "corrupt suffix" {
				if failure == nil {
					t.Fatal("accepted invalid response")
				}
				if _, err := os.Stat(target); !os.IsNotExist(err) {
					t.Fatal("invalid backup published")
				}
				return
			}
			if failure != nil {
				t.Fatal(failure)
			}
			if requests.Load() < 2 {
				t.Fatal("interrupt was not exercised")
			}
			out, err := os.Open(target)
			must(err)
			defer out.Close()
			actual := sha256.New()
			n, err := io.Copy(actual, out)
			if err != nil || n != length || !bytes.Equal(actual.Sum(nil), hash.Sum(nil)) {
				t.Fatal("restored bytes differ")
			}
			reopened, err := zip.NewReader(out, n)
			if err != nil || len(reopened.File) != 1 || reopened.File[0].UncompressedSize64 != uint64(size) {
				t.Fatal("invalid ZIP")
			}
		})
	}
}
