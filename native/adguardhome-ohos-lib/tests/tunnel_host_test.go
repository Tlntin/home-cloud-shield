//go:build ohos_c_shared

package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/AdguardTeam/AdGuardHome/internal/filtering"
)

func useTunnelDNS(t *testing.T, user, subscription string, full bool) *filtering.DNSFilter {
	t.Helper()
	f, err := filtering.NewLiteFilter([]byte(user), [][]byte{[]byte(subscription)})
	if err != nil {
		t.Fatal(err)
	}
	f.SetEnabled(true)
	f.SetProtectionEnabled(true)
	f.AttachTunnel(full)
	t.Cleanup(func() { f.DetachTunnel(); f.Close() })
	return f
}

func TestTunnelHostRules(t *testing.T) {
	for _, full := range []bool{false, true} {
		f := useTunnelDNS(t, "! hcs:custom\n@@||safe.example^\n||forced.example^",
			"||safe.example^$important\n@@||forced.example^\n0.0.0.0 ggic01.miguvideo.com\n192.0.2.1 local.example\n||g.cn.miaozhen.com^\n||v6.example^$dnstype=AAAA\n||pic.example^$image\n||rewrite.example^$dnsrewrite=192.0.2.2", full)
		if got := filtering.TunnelSubscriptions(); got != 1 {
			t.Fatalf("opened %d subscriptions", got)
		}
		for _, tc := range []struct {
			host        string
			ipv6, block bool
		}{
			{"GGIC01.MIGUVIDEO.COM.:80", false, true},
			{"g.cn.miaozhen.com:443", true, true},
			{"forced.example", false, true}, {"safe.example", true, false},
			{"v6.example", true, true}, {"v6.example", false, false},
			{"pic.example", false, false}, {"local.example", false, false},
			{"rewrite.example", false, false}, {"ggc.miguvideo.com", false, false},
			{"[::1]:80", true, false}, {"bad@forced.example", false, false},
		} {
			block, rule := checkTunnelHost(tc.host, tc.ipv6)
			if block != tc.block || block && rule == "" || tc.host == "safe.example" && rule != "@@||safe.example^" {
				t.Errorf("full=%t host=%s got block=%t rule=%q", full, tc.host, block, rule)
			}
		}
		if full {
			f.SetProtectionEnabled(false)
			if block, _ := checkTunnelHost("forced.example", false); block {
				t.Fatal("ignored paused protection")
			}
		}
		f.DetachTunnel()
		if block, _ := checkTunnelHost("forced.example", false); block {
			t.Fatal("retained detached rules")
		}
	}
}

func TestTunnelHostHTTP(t *testing.T) {
	useTunnelDNS(t, "", "0.0.0.0 ggic01.miguvideo.com", false)
	const first = "GET /feed HTTP/1.1\r\nHost: app.example\r\n\r\n"
	const next = "POST /ad/impress HTTP/1.1\r\nHost: ggic01.miguvideo.com:80\r\nContent-Length: 99\r\nExpect: 100-continue\r\n\r\n"
	const reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok"
	client, remote := &fakeImageConn{}, &fakeImageConn{}
	var hits int
	done := relayPlainHTTP(client, remote, bufio.NewReader(strings.NewReader(first+next)), bufio.NewReader(strings.NewReader(reply)), false,
		func(req *http.Request, block bool, _ time.Time, size int64, rule string) {
			if block && size == 0 && req.Method == "POST" && strings.Contains(rule, "ggic01.miguvideo.com") {
				hits++
			}
		})
	if !done || hits != 1 || remote.String() != first || client.String() != reply+imageBlocked {
		t.Fatalf("hits=%d upstream=%q downstream=%q", hits, remote.String(), client.String())
	}
}

func TestTunnelHostSNI(t *testing.T) {
	useTunnelDNS(t, "||blocked.example^", "", false)
	for _, host := range []string{"blocked.example", "safe.example", ""} {
		for _, scoped := range []bool{false, true} {
			path := filepath.Join(t.TempDir(), "tunnel.log")
			tun := &appTunnel{ctx: context.Background(), logPath: path}
			if scoped {
				tun.https = &httpsPolicy{rules: map[string]map[string]bool{"other.example": {}}}
			}
			client, server := net.Pipe()
			client.SetDeadline(time.Now().Add(2 * time.Second))
			defer client.Close()
			secure := tls.Client(client, &tls.Config{ServerName: host, InsecureSkipVerify: true})
			done := make(chan struct{})
			go func() { defer close(done); _ = secure.Handshake() }()
			reader, stopped := tun.relayHTTPS(server, nil, netip.MustParseAddrPort("192.0.2.1:443"))
			if stopped != (host == "blocked.example") {
				t.Fatalf("SNI %q stopped=%t", host, stopped)
			}
			if stopped {
				line, _ := os.ReadFile(path)
				if !strings.Contains(string(line), "\tTLS\tblocked\t192.0.2.1:443\tSNI blocked.example ||blocked.example^") {
					t.Fatalf("missing SNI rule in %q", line)
				}
			} else {
				buf := make([]byte, 5)
				if _, err := io.ReadFull(reader, buf); err != nil || buf[0] != 22 {
					t.Fatalf("lost ClientHello for %q", host)
				}
			}
			server.Close()
			<-done
		}
	}
}

func TestTunnelHostSwap(t *testing.T) {
	old := useTunnelDNS(t, "||old.example^", "", false)
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < 200; j++ {
				checkTunnelHost("old.example", false)
				filtering.TunnelSubscriptions()
			}
		}()
	}
	useTunnelDNS(t, "||new.example^", "", false)
	old.DetachTunnel()
	wg.Wait()
	if block, _ := checkTunnelHost("new.example", false); !block {
		t.Fatal("old release detached the current engine")
	}
	if block, _ := checkTunnelHost("old.example", false); block {
		t.Fatal("stale rule after reload")
	}
}
