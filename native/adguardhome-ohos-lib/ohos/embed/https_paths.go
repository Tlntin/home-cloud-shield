//go:build ohos_c_shared

package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httputil"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"golang.org/x/net/http2"
)

const httpsCAFile = "https-paths-ca.pem"
const httpsAllHosts = "*"

var httpsLabel = regexp.MustCompile(`^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$`)
var httpsPassthrough = errors.New("HTTPS inspection not selected")
var activeHTTPSURLRules atomic.Pointer[httpsURLRules]

type httpsURLRules struct {
	custom   map[string]bool
	imported map[string]bool
}

// The profiles use exact URL rules. A custom decision overrides imported
// entries, and an exception wins if both actions exist in the same tier.
func compileHTTPSURLRules(text string) *httpsURLRules {
	compiled := &httpsURLRules{custom: make(map[string]bool), imported: make(map[string]bool)}
	target := compiled.imported
	for raw := range strings.SplitSeq(text, "\n") {
		line := strings.TrimSpace(raw)
		if line == "! hcs:custom" {
			target = compiled.custom
		}
		line, allow := strings.CutPrefix(line, "@@")
		probe, isURL := strings.CutPrefix(line, "|https://")
		probe, anchored := strings.CutSuffix(probe, "|")
		if !isURL || !anchored {
			continue
		}
		host, suffix, ok := strings.Cut(probe, "/")
		host, path := strings.ToLower(host), "/"+suffix
		if !ok || !validHTTPSHost(host) || !validHTTPSPath(path) {
			continue
		}
		key := host + path
		target[key] = target[key] || allow
	}
	return compiled
}

func (r *httpsURLRules) decision(key string, scopeBlocked bool) (blocked bool, rule string) {
	if r != nil {
		allow, matched := r.custom[key]
		if !matched {
			allow, matched = r.imported[key]
		}
		if matched {
			if allow {
				return false, "@@|https://" + key + "|"
			}
			return true, "|https://" + key + "|"
		}
	}
	if scopeBlocked {
		return true, key
	}
	return false, ""
}

func validHTTPSHost(host string) bool {
	if len(host) > 253 || !strings.Contains(host, ".") || net.ParseIP(host) != nil {
		return false
	}
	for _, label := range strings.Split(host, ".") {
		if !httpsLabel.MatchString(label) {
			return false
		}
	}
	return true
}

func validHTTPSPath(path string) bool {
	if len(path) > 2048 {
		return false
	}
	u, err := url.ParseRequestURI(path)
	return err == nil && u.EscapedPath() == path
}

const maxHTTPSLeaves = 128

type httpsPolicy struct {
	allHosts bool
	rules    map[string]map[string]bool
	ca       tls.Certificate
	roots    *x509.CertPool
	slots    chan struct{}
	// Private keys live only for this tunnel and its CA.
	leafMu sync.Mutex
	leaves map[string]tls.Certificate
}

func parseHTTPSRules(text string) (map[string]map[string]bool, error) {
	if len(text) > 16384 {
		return nil, errors.New("HTTPS rules are too long")
	}
	rules := make(map[string]map[string]bool)
	for i, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		host, suffix, block := strings.Cut(line, "/")
		host = strings.ToLower(host)
		if !validHTTPSHost(host) {
			return nil, fmt.Errorf("invalid HTTPS rule on line %d", i+1)
		}
		if rules[host] == nil {
			rules[host] = make(map[string]bool)
		}
		if block {
			path := "/" + suffix
			if !validHTTPSPath(path) {
				return nil, fmt.Errorf("invalid HTTPS rule on line %d", i+1)
			}
			rules[host][path] = true
		}
	}
	return rules, nil
}

func httpsSerial() (*big.Int, error) {
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return nil, err
	}
	return serial.Add(serial, big.NewInt(1)), nil
}

func writeHTTPSCA(path string) error {
	lock, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	if _, err = os.Stat(path); err == nil {
		return nil
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	serial, err := httpsSerial()
	if err != nil {
		return err
	}
	now := time.Now()
	template := &x509.Certificate{
		SerialNumber: serial, Subject: pkix.Name{CommonName: "Home Cloud Shield HTTPS"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.AddDate(3, 0, 0),
		IsCA: true, BasicConstraintsValid: true, MaxPathLenZero: true,
		KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageCRLSign,
	}
	cert, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return err
	}
	private, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		return err
	}
	staged, err := os.CreateTemp(filepath.Dir(path), ".https-ca-*")
	if err != nil {
		return err
	}
	defer os.Remove(staged.Name())
	defer staged.Close()
	if err = pem.Encode(staged, &pem.Block{Type: "CERTIFICATE", Bytes: cert}); err != nil {
		return err
	}
	if err = pem.Encode(staged, &pem.Block{Type: "EC PRIVATE KEY", Bytes: private}); err != nil {
		return err
	}
	if err = staged.Sync(); err != nil {
		return err
	}
	if err = staged.Close(); err != nil {
		return err
	}
	// Publish atomically inside the app sandbox. Reads can run during export.
	return os.Rename(staged.Name(), path)
}

func readHTTPSCA(directory string, create bool) (tls.Certificate, []byte, error) {
	path := filepath.Join(directory, httpsCAFile)
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) && create {
		if err = writeHTTPSCA(path); err == nil {
			data, err = os.ReadFile(path)
		}
	}
	if err != nil {
		return tls.Certificate{}, nil, err
	}
	ca, err := tls.X509KeyPair(data, data)
	if err != nil {
		return tls.Certificate{}, nil, err
	}
	return ca, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: ca.Certificate[0]}), nil
}

func parseHTTPSPolicy(paths string) (*httpsPolicy, error) {
	if paths == httpsAllHosts {
		return &httpsPolicy{allHosts: true}, nil
	}
	rules, err := parseHTTPSRules(paths)
	if err != nil || len(rules) == 0 {
		return nil, err
	}
	return &httpsPolicy{rules: rules}, nil
}

func loadHTTPSPolicy(logPath, paths, systemRoots string) (*httpsPolicy, error) {
	policy, err := parseHTTPSPolicy(paths)
	if err != nil || policy == nil {
		return nil, err
	}
	ca, _, err := readHTTPSCA(filepath.Dir(logPath), false)
	if err != nil {
		return nil, errors.New("HTTPS root certificate is unavailable")
	}
	now := time.Now()
	if !ca.Leaf.IsCA || now.Before(ca.Leaf.NotBefore) || !now.Before(ca.Leaf.NotAfter) {
		return nil, errors.New("HTTPS root certificate is invalid or expired")
	}
	roots, err := httpsOriginRoots(systemRoots)
	if err != nil {
		return nil, err
	}
	policy.ca = ca
	policy.roots = roots
	policy.slots = make(chan struct{}, 32)
	return policy, nil
}

func httpsOriginRoots(directory string) (*x509.CertPool, error) {
	if runtime.GOOS != "openharmony" {
		return x509.SystemCertPool()
	}
	if directory == "" {
		directory = "/etc/security/certificates"
	}
	entries, err := os.ReadDir(directory)
	if err != nil {
		return nil, errors.New("could not read HarmonyOS system CA certificates")
	}
	roots := x509.NewCertPool()
	count := 0
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		data, err := os.ReadFile(filepath.Join(directory, entry.Name()))
		if err != nil {
			continue
		}
		if roots.AppendCertsFromPEM(data) {
			count++
		} else if cert, err := x509.ParseCertificate(data); err == nil {
			roots.AddCert(cert)
			count++
		}
	}
	if count == 0 {
		return nil, errors.New("HarmonyOS system CA certificate store is empty")
	}
	return roots, nil
}

func (p *httpsPolicy) leaf(host string) (tls.Certificate, error) {
	// Serialize misses so parallel connections to one host sign only once.
	p.leafMu.Lock()
	defer p.leafMu.Unlock()
	now := time.Now()
	if now.Before(p.ca.Leaf.NotBefore) || !now.Before(p.ca.Leaf.NotAfter) {
		return tls.Certificate{}, errors.New("HTTPS root certificate is invalid or expired")
	}
	if cached, ok := p.leaves[host]; ok && !now.Before(cached.Leaf.NotBefore) &&
		now.Add(time.Minute).Before(cached.Leaf.NotAfter) {
		return cached, nil
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serial, err := httpsSerial()
	if err != nil {
		return tls.Certificate{}, err
	}
	template := &x509.Certificate{
		SerialNumber: serial, DNSNames: []string{host},
		NotBefore: now.Add(-time.Minute), NotAfter: now.Add(24 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	if template.NotAfter.After(p.ca.Leaf.NotAfter) {
		template.NotAfter = p.ca.Leaf.NotAfter
	}
	der, err := x509.CreateCertificate(rand.Reader, template, p.ca.Leaf, &key.PublicKey, p.ca.PrivateKey)
	if err != nil {
		return tls.Certificate{}, err
	}
	leaf, err := x509.ParseCertificate(der)
	if err != nil {
		return tls.Certificate{}, err
	}
	cert := tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key, Leaf: leaf}
	if p.leaves == nil {
		p.leaves = make(map[string]tls.Certificate)
	}
	if len(p.leaves) >= maxHTTPSLeaves {
		for name := range p.leaves {
			delete(p.leaves, name)
			break
		}
	}
	p.leaves[host] = cert
	return cert, nil
}

// Go's TLS parser reads ClientHello while writes are held back. If we leave
// the connection alone, every byte it consumed is replayed to the origin.
type httpsHelloConn struct {
	net.Conn
	pending bool
	seen    bytes.Buffer
}

func (c *httpsHelloConn) Read(buf []byte) (int, error) {
	if !c.pending {
		return c.Conn.Read(buf)
	}
	remaining := 64*1024 - c.seen.Len()
	if remaining == 0 {
		return 0, httpsPassthrough
	}
	n, err := c.Conn.Read(buf[:min(len(buf), remaining)])
	c.seen.Write(buf[:n])
	if c.seen.Len() > 0 && c.seen.Bytes()[0] != 22 { // Not a TLS handshake record.
		return 0, httpsPassthrough
	}
	return n, err
}

func (c *httpsHelloConn) Write(buf []byte) (int, error) {
	if c.pending {
		return len(buf), nil
	}
	return c.Conn.Write(buf)
}

func (t *appTunnel) relayHTTPS(client, remote net.Conn, dst netip.AddrPort) (io.Reader, bool) {
	hello := &httpsHelloConn{Conn: client, pending: true}
	var host string
	var paths map[string]bool
	config := &tls.Config{MinVersion: tls.VersionTLS12, NextProtos: []string{"h2", "http/1.1"}}
	config.GetConfigForClient = func(info *tls.ClientHelloInfo) (*tls.Config, error) {
		host = strings.ToLower(info.ServerName)
		if t.https == nil {
			return nil, httpsPassthrough
		}
		paths = t.https.rules[host]
		if paths == nil && (!t.https.allHosts || !validHTTPSHost(host)) {
			return nil, httpsPassthrough
		}
		if len(info.SupportedProtos) != 0 && !slices.Contains(info.SupportedProtos, "h2") &&
			!slices.Contains(info.SupportedProtos, "http/1.1") {
			return nil, httpsPassthrough
		}
		select {
		case t.https.slots <- struct{}{}:
		default:
			return nil, httpsPassthrough
		}
		cert, err := t.https.leaf(host)
		if err != nil {
			<-t.https.slots
			return nil, httpsPassthrough
		}
		selected := config.Clone()
		selected.GetConfigForClient = nil
		selected.Certificates = []tls.Certificate{cert}
		hello.pending = false
		hello.seen = bytes.Buffer{}
		return selected, nil
	}
	secure := tls.Server(hello, config)
	client.SetReadDeadline(time.Now().Add(4 * time.Second))
	if t.https != nil {
		client.SetWriteDeadline(time.Now().Add(4 * time.Second))
	}
	err := secure.HandshakeContext(t.ctx)
	client.SetDeadline(time.Time{})
	if hello.pending {
		// No decryption. Only the visible TLS server name is available.
		if validHTTPSHost(host) {
			if blocked, rule := checkTunnelHost(host, dst.Addr().Is6()); blocked {
				t.record("TLS", "blocked", dst, "SNI "+host+" "+strings.Join(strings.Fields(rule), " "))
				return client, true
			}
		}
		return io.MultiReader(&hello.seen, client), false
	}
	defer func() { <-t.https.slots }()
	if err != nil {
		t.record("HTTPS", "failed", dst, "tls_handshake "+host)
		return client, true
	}
	t.serveHTTPS(secure, remote, dst, host, paths)
	return client, true
}

// Count only entity bytes. Transport can read the request concurrently with
// response writes. Unwrap keeps ResponseController streaming support intact.
type uploadBody struct {
	io.ReadCloser
	bytes atomic.Int64
}

func (b *uploadBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.bytes.Add(int64(n))
	return n, err
}

type downloadWriter struct {
	http.ResponseWriter
	bytes   int64
	failure string
}

func (w *downloadWriter) Write(p []byte) (int, error) {
	n, err := w.ResponseWriter.Write(p)
	w.bytes += int64(n)
	return n, err
}

func (w *downloadWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (t *appTunnel) serveHTTPS(client *tls.Conn, origin net.Conn, dst netip.AddrPort, host string, paths map[string]bool) {
	var used atomic.Bool
	transport := &http.Transport{
		ForceAttemptHTTP2: true, DisableCompression: true, TLSHandshakeTimeout: 8 * time.Second,
		ResponseHeaderTimeout: 20 * time.Second, IdleConnTimeout: 30 * time.Second, MaxConnsPerHost: 8,
		TLSClientConfig: &tls.Config{ServerName: host, MinVersion: tls.VersionTLS12, RootCAs: t.https.roots},
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			if used.CompareAndSwap(false, true) {
				return origin, nil
			}
			return t.dial(ctx, "tcp", dst)
		},
	}
	defer transport.CloseIdleConnections()
	proxy := &httputil.ReverseProxy{
		Transport: transport,
		Rewrite: func(req *httputil.ProxyRequest) {
			req.Out.URL.Scheme = "https"
			req.Out.URL.Host = host
		},
		ErrorHandler: func(w http.ResponseWriter, _ *http.Request, err error) {
			if down, ok := w.(*downloadWriter); ok {
				// Never log the raw error: it may include the URL or credentials.
				var timeout net.Error
				var certificate *tls.CertificateVerificationError
				switch {
				case errors.Is(err, context.Canceled):
					down.failure = "canceled"
				case errors.As(err, &timeout) && timeout.Timeout():
					down.failure = "upstream_timeout"
				case errors.As(err, &certificate):
					down.failure = "upstream_certificate"
				default:
					down.failure = "upstream_error"
				}
			}
			http.Error(w, "Upstream HTTPS unavailable", http.StatusBadGateway)
		},
	}
	handler := http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if !strings.EqualFold(req.Host, host) && !strings.EqualFold(req.Host, host+":443") {
			http.Error(w, "Request authority differs from TLS server name", http.StatusMisdirectedRequest)
			return
		}
		path := req.URL.EscapedPath()
		if req.Method == "CONNECT" || req.Header.Get("Upgrade") != "" || !strings.HasPrefix(path, "/") {
			http.Error(w, "Unsupported HTTPS request", http.StatusNotImplemented)
			return
		}
		blocked, rule := checkTunnelHost(host, dst.Addr().Is6())
		if !blocked {
			if pathBlocked, pathRule := activeHTTPSURLRules.Load().decision(host+path, paths[path]); pathRule != "" {
				blocked, rule = pathBlocked, pathRule
			}
		}
		if blocked {
			if len(path) <= 2048 {
				t.record("HTTPS", "blocked", dst, req.Method+" "+host+path+activityFields(0, rule))
			}
			http.Error(w, "Blocked by filtering rule", http.StatusForbidden)
			return
		}
		if len(path) > 2048 {
			proxy.ServeHTTP(w, req)
			return
		}
		start := time.Now()
		up := &uploadBody{ReadCloser: req.Body}
		if req.Body != nil && req.Body != http.NoBody {
			req.Body = up
		}
		down := &downloadWriter{ResponseWriter: w}
		completed := false
		defer func() {
			// ReverseProxy aborts a partially written response with ErrAbortHandler.
			if !completed && down.failure == "" {
				down.failure = "stream_aborted"
			}
			if down.failure != "" {
				t.recordAt(start, "HTTPS", "failed", dst, down.failure+" "+req.Method+" "+host+path)
				return
			}
			t.recordAt(start, "HTTPS", "allowed", dst,
				req.Method+" "+host+path+activityFields(up.bytes.Load()+down.bytes, rule))
		}()
		proxy.ServeHTTP(down, req)
		completed = true
	})
	server := &http.Server{Handler: handler, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 30 * time.Second,
		MaxHeaderBytes: 64 * 1024, BaseContext: func(net.Listener) context.Context { return t.ctx }}
	if client.ConnectionState().NegotiatedProtocol == "h2" {
		h2 := &http2.Server{IdleTimeout: 30 * time.Second, MaxConcurrentStreams: 32}
		h2.ServeConn(client, &http2.ServeConnOpts{Context: t.ctx, BaseConfig: server})
		return
	}
	listener := &httpsListener{Conn: client, done: make(chan struct{})}
	_ = server.Serve(listener)
}

type httpsListener struct {
	net.Conn
	accepted bool
	done     chan struct{}
	closed   sync.Once
}

func (l *httpsListener) Accept() (net.Conn, error) {
	if l.accepted {
		<-l.done
		return nil, net.ErrClosed
	}
	l.accepted = true
	return l, nil
}

func (l *httpsListener) Addr() net.Addr { return l.LocalAddr() }

func (l *httpsListener) Close() error {
	l.closed.Do(func() {
		l.Conn.Close()
		close(l.done)
	})
	return nil
}
