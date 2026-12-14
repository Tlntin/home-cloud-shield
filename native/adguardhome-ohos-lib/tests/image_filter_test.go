//go:build ohos_c_shared

package main

import (
	"bufio"
	"bytes"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestImagePolicy(t *testing.T) {
	p, err := compileImages(`! hcs:disabled ||off.test^$image
||*.bytegecko.com^$image
||*-novel.byteimg.com^$image
||*.fqnovelpic.com^$image
||*.byteimg.com^$image
||*.dbankcdn.cn^$image
||sub.test^$image
@@||free.sub.test^$image
||override.test^$image,important
||mix.test^$image,dnstype=A
|exact.test|$image
||simple.test^
||cancel.test^$image
||cancel.test^$image,badfilter
! hcs:custom
@@||override.test^
@@|allowed.sub.test|`)
	if err != nil {
		t.Fatal(err)
	}
	for host, want := range map[string]bool{
		"off.test": false, "a.bytegecko.com": true, "p-novel.byteimg.com": true,
		"img.fqnovelpic.com": true, "x.byteimg.com": true, "img.dbankcdn.cn": true,
		"bytegecko.com": false, "bytegecko.com.invalid": false, "sub.test": true,
		"free.sub.test": false, "allowed.sub.test": false, "override.test": false,
		"simple.test": false, "mix.test": false, "exact.test": true, "a.exact.test": false,
		"cancel.test": false,
	} {
		r := &http.Request{Host: host, RequestURI: "/asset"}
		rule := p.match(r)
		if got := rule != nil && !rule.Whitelist; got != want {
			t.Errorf("%s got %v want %v", host, got, want)
		}
	}
}

func TestImageRelay(t *testing.T) {
	const get = "GET /asset.jpg HTTP/1.1\r\nHost: a.test\r\n"
	const end = "\r\n"
	const img = "HTTP/1.1 200 OK\r\nContent-Type: image/webp\r\nContent-Length: 3\r\n\r\npic"
	const json = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"
	const fetch = get + "Sec-Fetch-Dest: image\r\n" + end
	const plain = get + end
	const other = "GET /asset.jpg HTTP/1.1\r\nHost: b.test\r\n\r\n"
	const ad = "GET /v1/iflyad/deliverysystem/direct/1796803919616.jpg HTTP/1.1\r\nHost: ggc.miguvideo.com\r\n\r\n"
	const cover = "GET /cover.jpg HTTP/1.1\r\nHost: ggc.miguvideo.com\r\n\r\n"
	p, err := compileImages("||a.test^$image\n@@||b.test^$image\n||ggc.miguvideo.com/v1/iflyad/$image")
	if err != nil {
		t.Fatal(err)
	}
	activeImages.Store(p)
	defer activeImages.Store(nil)
	for _, tt := range []struct{ name, request, response, want, forwarded string }{
		{"explicit", fetch, "", imageBlocked, ""},
		{"migu ad", ad, img, imageBlocked, ad},
		{"migu cover", cover, img, img, cover},
		{"mime", plain, img, imageBlocked, plain},
		{"interface", plain, json, json, plain},
		{"other host", other, img, img, other},
		{"keep alive", plain + fetch, json, json + imageBlocked, plain},
		{"mixed", plain + plain, json + img, json + imageBlocked, plain + plain},
		{"upgrade", get + "Upgrade: websocket\r\n\r\n", "", "", get + "Upgrade: websocket\r\n\r\n"},
		{"binary", "\x16\x03\x03\x00\x01", "", "", "\x16\x03\x03\x00\x01"},
		{"oversized", get + strings.Repeat("a", 40000) + end + end, "", "", get + strings.Repeat("a", 40000) + end + end},
	} {
		t.Run(tt.name, func(t *testing.T) {
			client, remote := &fakeImageConn{}, &fakeImageConn{}
			in := bufio.NewReaderSize(strings.NewReader(tt.request), 32768)
			out := bufio.NewReaderSize(strings.NewReader(tt.response), 32768)
			var decision string
			if !relayPlainHTTP(client, remote, in, out, false, func(_ *http.Request, _ bool, _ time.Time, _ int64, rule string) {
				decision = rule
			}) {
				io.Copy(remote, in)
				io.Copy(client, out)
			}
			if client.String() != tt.want || remote.String() != tt.forwarded {
				t.Fatalf("unexpected response %.100q or request %.100q", client.String(), remote.String())
			}
			want := ""
			if tt.request == ad {
				want = "||ggc.miguvideo.com/v1/iflyad/$image"
			} else if strings.HasSuffix(tt.want, imageBlocked) {
				want = "||a.test^$image"
			} else if tt.request == other {
				want = "@@||b.test^$image"
			}
			if decision != want {
				t.Fatalf("recorded rule %q, want %q", decision, want)
			}
		})
	}
}

func TestImageFragmentsAndReload(t *testing.T) {
	block, err := compileImages("||a.test^$image")
	if err != nil {
		t.Fatal(err)
	}
	allow, err := compileImages("||a.test^$image\n! hcs:custom\n@@||a.test^")
	if err != nil {
		t.Fatal(err)
	}
	activeImages.Store(allow)
	defer activeImages.Store(nil)
	app, client := net.Pipe()
	remote, server := net.Pipe()
	for _, c := range []net.Conn{app, client, remote, server} {
		c.SetDeadline(time.Now().Add(3 * time.Second))
		defer c.Close()
	}
	done := make(chan bool, 1)
	go func() {
		done <- relayPlainHTTP(client, remote, bufio.NewReader(client), bufio.NewReader(remote), false, func(*http.Request, bool, time.Time, int64, string) {})
	}()
	const get = "GET /asset HTTP/1.1\r\nHost: a.test\r\n\r\n"
	const reply = "HTTP/1.1 200 OK\r\nContent-Type: image/jpeg\r\nContent-Length: 3\r\n\r\npic"
	read := func(c net.Conn, want string) {
		t.Helper()
		b := make([]byte, len(want))
		if _, err := io.ReadFull(c, b); err != nil || string(b) != want {
			t.Fatalf("read %q, want %q, err %v", b, want, err)
		}
	}
	for i := range 2 {
		for _, part := range []string{get[:2], get[2 : len(get)-1], get[len(get)-1:]} {
			if _, err := io.WriteString(app, part); err != nil {
				t.Fatal(err)
			}
		}
		read(server, get)
		io.WriteString(server, reply[:len(reply)-5])
		io.WriteString(server, reply[len(reply)-5:])
		if i == 0 {
			read(app, reply)
			activeImages.Store(block)
		} else {
			read(app, imageBlocked)
		}
	}
	if !<-done {
		t.Fatal("unexpected relay fallback")
	}
}

func TestPlainHTTPActivity(t *testing.T) {
	const fetch = "GET /feed?token=secret HTTP/1.1\r\nHost: Example.test:80\r\nCookie: session=secret\r\n\r\n"
	const send = "POST /submit?token=secret HTTP/1.1\r\nHost: Example.test:80\r\nContent-Length: 6\r\n\r\nsecret"
	const reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK"
	const binary = "\x16\x03\x03\x00\x01"
	activeImages.Store(nil)
	for _, tc := range []struct {
		name, request, response string
		activity                []string
	}{
		{"keep_alive", fetch + fetch, reply + reply, []string{"GET example.test:80/feed\t2", "GET example.test:80/feed\t2"}},
		{"request_body", send, reply, []string{"POST example.test:80/submit\t8"}},
		{"chunked", fetch, "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nOK\r\n0\r\n\r\n",
			[]string{"GET example.test:80/feed\t2"}},
		{"close_delimited", fetch, "HTTP/1.0 200 OK\r\n\r\nHello", []string{"GET example.test:80/feed\t5"}},
		{"head_then_get", "HEAD" + fetch[3:] + fetch, reply[:len(reply)-2] + reply,
			[]string{"HEAD example.test:80/feed\t0", "GET example.test:80/feed\t2"}},
		{"partial_upload", send[:len(send)-2], reply, []string{"POST example.test:80/submit"}},
		{"truncated", fetch, reply[:len(reply)-1], []string{"GET example.test:80/feed\t1"}},
		{"binary", binary, "", nil},
	} {
		t.Run(tc.name, func(t *testing.T) {
			logPath := filepath.Join(t.TempDir(), "tunnel.log")
			if err := os.WriteFile(logPath, nil, 0600); err != nil {
				t.Fatal(err)
			}
			tunnel := &appTunnel{logPath: logPath}
			client, remote := &fakeImageConn{}, &fakeImageConn{}
			in := bufio.NewReader(strings.NewReader(tc.request))
			out := bufio.NewReader(strings.NewReader(tc.response))
			dst := netip.MustParseAddrPort("192.0.2.1:80")
			if !relayPlainHTTP(client, remote, in, out, false, func(req *http.Request, blocked bool, start time.Time, size int64, rule string) {
				tunnel.recordPlainHTTP(req, dst, blocked, start, size, rule)
			}) {
				io.Copy(remote, in)
				io.Copy(client, out)
			}
			if client.String() != tc.response || remote.String() != tc.request {
				t.Fatal("observing HTTP changed the request or response bytes")
			}
			tunnel.flushLog()
			logged, err := os.ReadFile(logPath)
			if err != nil || strings.Contains(string(logged), "secret") {
				t.Fatalf("unexpected activity log: %q (%v)", logged, err)
			}
			lines := strings.Split(strings.TrimSuffix(string(logged), "\n"), "\n")
			if len(tc.activity) == 0 && len(logged) == 0 {
				return
			}
			if len(lines) != len(tc.activity) {
				t.Fatalf("unexpected request count in activity log: %q", logged)
			}
			for i, message := range tc.activity {
				if !strings.Contains(message, "\t") {
					message += "\t-"
				}
				if !strings.HasSuffix(lines[i], "\tHTTP\tallowed\t192.0.2.1:80\t"+message+"\t-") {
					t.Fatalf("unexpected activity row: %q", lines[i])
				}
			}
		})
	}
}

type fakeImageConn struct {
	net.Conn
	output bytes.Buffer
}

func (c *fakeImageConn) SetReadDeadline(time.Time) error { return nil }
func (c *fakeImageConn) Write(b []byte) (int, error)     { return c.output.Write(b) }
func (c *fakeImageConn) String() string                  { return c.output.String() }
