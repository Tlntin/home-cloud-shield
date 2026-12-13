//go:build ohos_c_shared

package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func testHTTPSCA(t *testing.T) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	dir := t.TempDir()
	ca, cert, err := readHTTPSCA(dir, true)
	if err != nil {
		t.Fatal(err)
	}
	_, repeated, err := readHTTPSCA(dir, true)
	if err != nil || string(repeated) != string(cert) || strings.Contains(string(cert), "PRIVATE KEY") {
		t.Fatal("CA export must use the same public certificate")
	}
	pool := x509.NewCertPool()
	if !pool.AppendCertsFromPEM(cert) {
		t.Fatal("CA export is not a certificate")
	}
	return ca, pool
}

func TestHTTPSPaths(t *testing.T) {
	const host = "test.example"
	const otherHost = "other.example"
	mitmCA, mitmRoots := testHTTPSCA(t)
	originCA, originRoots := testHTTPSCA(t)
	cert, err := (&httpsPolicy{ca: originCA}).leaf(host)
	if err != nil {
		t.Fatal(err)
	}
	otherCert, err := (&httpsPolicy{ca: originCA}).leaf(otherHost)
	if err != nil {
		t.Fatal(err)
	}
	origin := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost {
			_, _ = io.Copy(io.Discard, r.Body)
		}
		io.WriteString(w, r.URL.RequestURI())
	}))
	origin.TLS = &tls.Config{Certificates: []tls.Certificate{cert, otherCert}}
	origin.EnableHTTP2 = true
	origin.StartTLS()
	defer origin.Close()
	originAddress := origin.Listener.Addr().(*net.TCPAddr)
	dst := netip.MustParseAddrPort("192.0.2.1:443")

	for _, tc := range []struct {
		name, scope, path string
		h2                bool
		client, upstream  *x509.CertPool
		status            int
		protocol, log     string
		urlRules          string
		requestHost       string
	}{
		{"http1", host + "\n" + host + "/api/ads", "/api/feed?secret=123", false, mitmRoots, originRoots, 200, "HTTP/1.1", "GET test.example/api/feed", "", host},
		{"upload", host, "/upload", true, mitmRoots, originRoots, 200, "HTTP/2.0", "POST test.example/upload", "", host},
		{"http2", host, "/api/feed?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET test.example/api/feed", "", host},
		{"blocked", host + "/api/ads", "/api/ads?secret=123", true, mitmRoots, originRoots, 403, "HTTP/2.0", "GET test.example/api/ads", "", host},
		{"bypass", otherHost, "/api/ads?secret=123", true, originRoots, originRoots, 200, "HTTP/2.0", "", "! hcs:custom\n|https://test.example/api/ads|", host},
		{"untrusted_origin", host, "/api/feed?secret=123", true, mitmRoots, x509.NewCertPool(), 502, "HTTP/2.0", "GET test.example/api/feed", "", host},
		{"profile_block", httpsAllHosts, "/api/ads?secret=123", true, mitmRoots, originRoots, 403, "HTTP/2.0", "GET test.example/api/ads", "|https://test.example/api/ads|", host},
		{"profile_allow", host + "/api/ads", "/api/ads?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET test.example/api/ads", "|https://test.example/api/ads|\n! hcs:custom\n@@|https://test.example/api/ads|", host},
		{"profile_neighbor", host, "/api/ads/extra?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET test.example/api/ads/extra", "|https://test.example/api/ads|", host},
		{"profile_disabled", host, "/api/ads?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET test.example/api/ads", "! hcs:disabled |https://test.example/api/ads|", host},
		{"discover_first_host", httpsAllHosts, "/api/feed?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET test.example/api/feed", "", host},
		{"discover_second_host", httpsAllHosts, "/other?secret=123", true, mitmRoots, originRoots, 200, "HTTP/2.0", "GET other.example/other", "", otherHost},
	} {
		t.Run(tc.name, func(t *testing.T) {
			policy, err := parseHTTPSPolicy(tc.scope)
			if err != nil || policy == nil {
				t.Fatalf("invalid HTTPS test policy: %v", err)
			}
			ctx, cancel := context.WithCancel(context.Background())
			listener, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
			if err != nil {
				t.Fatal(err)
			}
			logPath := filepath.Join(t.TempDir(), "tunnel.log")
			if err = os.WriteFile(logPath, nil, 0600); err != nil {
				t.Fatal(err)
			}
			policy.ca, policy.roots, policy.slots = mitmCA, tc.upstream, make(chan struct{}, 1)
			tunnel := &appTunnel{ctx: ctx, logPath: logPath, https: policy}
			previousRules := activeHTTPSURLRules.Swap(compileHTTPSURLRules(tc.urlRules))
			defer activeHTTPSURLRules.Store(previousRules)
			done := make(chan struct{})
			go func() {
				defer close(done)
				client, err := listener.AcceptTCP()
				if err == nil {
					defer client.Close()
					stop := context.AfterFunc(ctx, func() { client.Close() })
					defer stop()
					remote, err := net.DialTCP("tcp4", nil, originAddress)
					if err == nil {
						defer remote.Close()
						tunnel.relayTCP(client, remote, dst)
					}
				}
			}()
			defer func() {
				cancel()
				listener.Close()
				<-done
			}()
			transport := &http.Transport{
				ForceAttemptHTTP2: tc.h2, TLSClientConfig: &tls.Config{RootCAs: tc.client},
				DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
					dialer := net.Dialer{}
					conn, err := dialer.DialContext(ctx, "tcp", listener.Addr().String())
					if err != nil {
						return nil, err
					}
					return conn, nil
				},
			}
			defer transport.CloseIdleConnections()
			client := &http.Client{Transport: transport, Timeout: 5 * time.Second}
			var resp *http.Response
			url := "https://" + tc.requestHost + tc.path
			uploaded := 0
			if tc.name == "upload" {
				data := "secret body"
				uploaded = len(data)
				resp, err = client.Post(url, "text/plain", strings.NewReader(data))
			} else {
				resp, err = client.Get(url)
			}
			if err != nil {
				t.Fatal(err)
			}
			body, err := io.ReadAll(resp.Body)
			resp.Body.Close()
			if err != nil || resp.StatusCode != tc.status || resp.Proto != tc.protocol ||
				(tc.status == 200 && string(body) != tc.path) {
				t.Fatalf("response %d %s %q, error %v", resp.StatusCode, resp.Proto, body, err)
			}
			if tc.log != "" && tc.status == 200 {
				tc.log += fmt.Sprintf("\t%d\n", uploaded+len(body))
			} else if tc.status == 403 {
				tc.log += "\t0\n"
			}
			logged, err := os.ReadFile(logPath)
			// The client can receive the final body before the handler returns.
			for i := 0; i < 100 && tc.log != "" && !strings.Contains(string(logged), tc.log); i++ {
				time.Sleep(time.Millisecond)
				logged, err = os.ReadFile(logPath)
			}
			if err != nil || strings.Contains(string(logged), "secret") ||
				(tc.log == "" && strings.Contains(string(logged), "\tHTTPS\t")) ||
				(tc.log != "" && !strings.Contains(string(logged), tc.log)) {
				t.Fatalf("unexpected log %q, error %v", logged, err)
			}
		})
	}
}

func TestHTTPSPolicyScope(t *testing.T) {
	if policy, err := parseHTTPSPolicy(""); err != nil || policy != nil {
		t.Fatalf("empty bridge scope must leave HTTPS proxying off: %v", err)
	}
	if policy, err := parseHTTPSPolicy(httpsAllHosts); err != nil || policy == nil || !policy.allHosts {
		t.Fatalf("the explicit all-hostnames scope must enable discovery: %v", err)
	}
	if _, err := parseHTTPSPolicy(httpsAllHosts + "\ntest.example"); err == nil {
		t.Fatal("mixed wildcard and explicit scopes must be rejected")
	}
}

func TestHTTPSRulesRejectNonExactInputs(t *testing.T) {
	for _, rule := range []string{"*.example.com", "127.0.0.1", "example.com:443", "example.com/path?query", "example.com/#fragment"} {
		if _, err := parseHTTPSRules(rule); err == nil {
			t.Errorf("accepted %q", rule)
		}
	}
	for _, rule := range []string{"", "EXAMPLE.COM", "example.com/", "example.com/api/%2F"} {
		if _, err := parseHTTPSRules(rule); err != nil {
			t.Errorf("%q: %v", rule, err)
		}
	}
}

func TestHTTPSConcurrentCertificateExport(t *testing.T) {
	dir := t.TempDir()
	type result struct {
		certificate string
		err         error
	}
	results := make(chan result, 8)
	for range cap(results) {
		go func() {
			_, cert, err := readHTTPSCA(dir, true)
			results <- result{certificate: string(cert), err: err}
		}()
	}
	var first string
	for range cap(results) {
		got := <-results
		if got.err != nil || got.certificate == "" {
			t.Fatalf("could not export certificate: %v", got.err)
		}
		if first == "" {
			first = got.certificate
		}
		if got.certificate != first {
			t.Fatal("concurrent exports returned different certificates")
		}
	}
	keyFile, err := os.Stat(filepath.Join(dir, httpsCAFile))
	if err != nil {
		t.Fatal(err)
	}
	if keyFile.Mode().Perm() != 0600 {
		t.Fatalf("private CA file mode: %s", keyFile.Mode())
	}
}
