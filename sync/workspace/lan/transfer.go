// Package lan exchanges one portable backup between a paired phone and desktop.
package lan

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/netip"
	"os"
	"strings"
	"time"
)

const pairingLifetime = 5 * time.Minute
const prefix = "payroll-wifi-v1"

type Progress func(done, total int64)

func localIP(ip netip.Addr) bool {
	return ip.Is4() && (ip.IsPrivate() || ip.IsLinkLocalUnicast())
}

type invitation struct {
	address     netip.AddrPort
	pin, secret []byte
	phoneSends  bool
}

func parse(code string) (invitation, error) {
	var p invitation
	parts := strings.Split(code, "|")
	if len(parts) != 5 || parts[0] != prefix {
		return p, errors.New("qr")
	}
	addr, e := netip.ParseAddrPort(parts[1])
	pin, e2 := hex.DecodeString(parts[3])
	secret, e3 := hex.DecodeString(parts[4])
	if e != nil || !localIP(addr.Addr()) || addr.Port() == 0 || e2 != nil || e3 != nil || len(pin) != 32 || len(secret) != 32 || (parts[2] != "send" && parts[2] != "receive") {
		return p, errors.New("qr")
	}
	return invitation{address: addr, pin: pin, secret: secret, phoneSends: parts[2] == "receive"}, nil
}

// PhoneSends reads the phone's role from a validated desktop invitation.
func PhoneSends(code string) (bool, error) {
	p, err := parse(code)
	return p.phoneSends, err
}

func certificate() (tls.Certificate, []byte, error) {
	key, e := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if e != nil {
		return tls.Certificate{}, nil, e
	}
	serial, e := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if e != nil {
		return tls.Certificate{}, nil, e
	}
	now := time.Now()
	cert := &x509.Certificate{SerialNumber: serial, NotBefore: now.Add(-time.Minute), NotAfter: now.Add(pairingLifetime), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, e := x509.CreateCertificate(rand.Reader, cert, cert, &key.PublicKey, key)
	if e != nil {
		return tls.Certificate{}, nil, e
	}
	pin := sha256.Sum256(der)
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, pin[:], nil
}

// تُستهلك الجلسة بعد مصادقة أول جهاز، ويستمر عدّاد انتظار الاقتران عند فشل المصادقة.
func Serve(ctx context.Context, ip string, send bool, path string, ready func(string) error, progress Progress) error {
	addr, e := netip.ParseAddr(ip)
	if e != nil || !localIP(addr) {
		return errors.New("network")
	}
	l, e := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IP(addr.AsSlice())})
	if e != nil {
		return e
	}
	defer l.Close()
	return serve(ctx, l, send, path, ready, progress)
}
func serve(ctx context.Context, l *net.TCPListener, send bool, path string, ready func(string) error, progress Progress) error {
	pair := time.Now().Add(pairingLifetime)
	cert, pin, e := certificate()
	if e != nil {
		return e
	}
	secret := make([]byte, 32)
	if _, e = rand.Read(secret); e != nil {
		return e
	}
	mode := "receive"
	if send {
		mode = "send"
	}
	if e = ready(fmt.Sprintf("%s|%s|%s|%x|%x", prefix, l.Addr(), mode, pin, secret)); e != nil {
		return e
	}
	stop := context.AfterFunc(ctx, func() { l.Close() })
	defer stop()
	if e = l.SetDeadline(pair); e != nil {
		return e
	}
	for {
		raw, e := l.AcceptTCP()
		if e != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			return errors.New("expired")
		}
		conn := tls.Server(raw, &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{cert}})
		cancel := context.AfterFunc(ctx, func() { raw.Close() })
		d := time.Now().Add(5 * time.Second)
		if pair.Before(d) {
			d = pair
		}
		conn.SetDeadline(d)
		var proof [32]byte
		_, e = io.ReadFull(conn, proof[:])
		if e != nil || subtle.ConstantTimeCompare(secret, proof[:]) != 1 {
			cancel()
			raw.Close()
			continue
		}
		l.Close()
		defer cancel()
		defer conn.Close()
		if _, e = conn.Write([]byte{1}); e != nil {
			return e
		}
		return exchange(conn, send, path, progress)
	}
}

func Client(ctx context.Context, code string, send bool, path string, progress Progress) error {
	p, e := parse(code)
	if e != nil {
		return e
	}
	if p.phoneSends != send {
		return errors.New("direction")
	}
	// عنوان رقمي محلي واتصال مباشر، من دون محلّل أسماء أو وكيل أو خدمة إنترنت.
	dial := net.Dialer{Timeout: 15 * time.Second}
	raw, e := dial.DialContext(ctx, "tcp4", p.address.String())
	if e != nil {
		return errors.New("connect")
	}
	defer raw.Close()
	cancel := context.AfterFunc(ctx, func() { raw.Close() })
	defer cancel()
	raw.SetDeadline(time.Now().Add(12 * time.Second))
	conn := tls.Client(raw, &tls.Config{MinVersion: tls.VersionTLS13, InsecureSkipVerify: true, // الهوية هي بصمة شهادة الجلسة الموجودة في الرمز الممسوح.
		VerifyConnection: func(s tls.ConnectionState) error {
			if len(s.PeerCertificates) == 1 {
				pin := sha256.Sum256(s.PeerCertificates[0].Raw)
				if subtle.ConstantTimeCompare(pin[:], p.pin) == 1 {
					return nil
				}
			}
			return errors.New("identity")
		}})
	defer conn.Close()
	if e = conn.HandshakeContext(ctx); e != nil {
		return errors.New("identity")
	}
	if _, e = conn.Write(p.secret); e != nil {
		return e
	}
	if e = ack(conn); e != nil {
		return errors.New("pairing")
	}
	return exchange(conn, send, path, progress)
}

func ack(r io.Reader) error {
	var b [1]byte
	if _, e := io.ReadFull(r, b[:]); e != nil {
		return e
	}
	if b[0] != 1 {
		return errors.New("receipt")
	}
	return nil
}
func exchange(c net.Conn, send bool, path string, progress Progress) error {
	c.SetDeadline(time.Now().Add(90 * time.Second))
	var size int64
	var f *os.File
	var e error
	if send {
		f, e = os.Open(path)
		if e != nil {
			return e
		}
		defer f.Close()
		info, e := f.Stat()
		if e != nil {
			return e
		}
		size = info.Size()
		if !info.Mode().IsRegular() || size <= 0 {
			return errors.New("size")
		}
		if e = binary.Write(c, binary.BigEndian, size); e != nil {
			return e
		}
	} else {
		if e = binary.Read(c, binary.BigEndian, &size); e != nil {
			return e
		}
		if size <= 0 || size >= 1<<48 {
			return errors.New("size")
		}
		f, e = os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if e != nil {
			return e
		}
	}
	complete := false
	if !send {
		defer func() {
			f.Close()
			if !complete {
				os.Remove(path)
			}
		}()
	}
	var src io.Reader = c
	var dst io.Writer = f
	if send {
		src = f
		dst = c
	}
	h := sha256.New()
	out := io.MultiWriter(dst, h)
	buf := make([]byte, 128<<10)
	var last time.Time
	progress(0, size)
	for done := int64(0); done < size; {
		c.SetDeadline(time.Now().Add(90 * time.Second))
		chunk := buf[:min(int64(len(buf)), size-done)]
		if _, e = io.ReadFull(src, chunk); e != nil {
			return e
		}
		if _, e = out.Write(chunk); e != nil {
			return e
		}
		done += int64(len(chunk))
		if done == size || time.Since(last) >= 160*time.Millisecond {
			progress(done, size)
			last = time.Now()
		}
	}
	if send {
		if _, e = c.Write(h.Sum(nil)); e != nil {
			return e
		}
		return ack(c)
	}
	var expected [32]byte
	if _, e = io.ReadFull(c, expected[:]); e != nil {
		return e
	}
	if subtle.ConstantTimeCompare(expected[:], h.Sum(nil)) != 1 {
		return errors.New("checksum")
	}
	if e = f.Sync(); e != nil {
		return e
	}
	if e = f.Close(); e != nil {
		return e
	}
	if _, e = c.Write([]byte{1}); e != nil {
		return e
	}
	complete = true
	return nil
}
