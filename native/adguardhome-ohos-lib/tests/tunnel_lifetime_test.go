//go:build ohos_c_shared

package main

import (
	"context"
	"encoding/binary"
	"io"
	"log/slog"
	"net"
	"net/netip"
	"path/filepath"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/AdguardTeam/AdGuardHome/internal/stats"
)

// Reproduce network changes followed by an hourly stats rollover without
// changing the host clock. The old worker retried a nil DB with zero delay.
func TestClosedStatsStopBeforeRollover(t *testing.T) {
	var calls, hour atomic.Uint32
	hour.Store(1000)
	path := filepath.Join(t.TempDir(), "stats.db")
	for _, enabled := range []bool{false, true, false} {
		s, err := stats.New(stats.Config{
			Filename: path, Limit: 24 * time.Hour, Enabled: enabled,
			Logger: slog.Default(), ShouldCountClient: func([]string) bool { return true },
			UnitID: func() uint32 { calls.Add(1); return hour.Load() },
		})
		if err != nil {
			t.Fatal(err)
		}
		s.Start()
		if err = s.Close(); err != nil {
			t.Fatal(err)
		}
	}
	before := calls.Load()
	hour.Add(1)
	time.Sleep(1200 * time.Millisecond)
	if n := calls.Load() - before; n != 0 {
		t.Fatalf("closed stats workers still running: %d calls", n)
	}
}

func TestTunnelDisconnectWithSilentUpstream(t *testing.T) {
	listener, err := listenTunnel()
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	pair := func() (*net.TCPConn, *net.TCPConn) {
		a, err := net.DialTCP("tcp4", nil, listener.Addr().(*net.TCPAddr))
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { a.Close() })
		a.SetDeadline(time.Now().Add(3 * time.Second))
		b, err := listener.AcceptTCP()
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { b.Close() })
		return a, b
	}
	hev, client := pair()
	origin, remote := pair()
	raw, err := client.SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var keepAlive int
	if controlErr := raw.Control(func(fd uintptr) {
		keepAlive, err = syscall.GetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_KEEPALIVE)
	}); controlErr != nil || err != nil || keepAlive != 0 {
		t.Fatalf("local keepalive=%d, errors: %v, %v", keepAlive, controlErr, err)
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		(&appTunnel{}).relayTCP(client, remote, origin.LocalAddr().(*net.TCPAddr).AddrPort())
	}()
	for _, direction := range [][2]*net.TCPConn{{hev, origin}, {origin, hev}} {
		if _, err := direction[0].Write([]byte("ok")); err != nil {
			t.Fatal(err)
		}
		var data [2]byte
		if _, err := io.ReadFull(direction[1], data[:]); err != nil || string(data[:]) != "ok" {
			t.Fatalf("transfer %q: %v", data, err)
		}
	}
	hev.Close()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("silent upstream retained a relay slot after HEV disconnected")
	}
}

func TestTunnelUDPAssociationLifetime(t *testing.T) {
	local := net.IPv4(127, 0, 0, 1)
	for _, kind := range []string{"dns", "rejected", "mixed"} {
		t.Run(kind, func(t *testing.T) {
			listener, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: local})
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			control, err := net.DialTCP("tcp4", nil, listener.Addr().(*net.TCPAddr))
			if err != nil {
				t.Fatal(err)
			}
			defer control.Close()
			server, err := listener.AcceptTCP()
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			open := func(ip net.IP) *net.UDPConn {
				c, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { c.Close() })
				c.SetDeadline(time.Now().Add(3 * time.Second))
				return c
			}
			dns, src := open(local), open(local)
			var other *net.UDPConn
			if kind == "mixed" {
				// Non-DNS loopback is intentionally rejected. Deliver to a
				// second socket on this host without contacting a remote server.
				addrs, err := net.InterfaceAddrs()
				if err != nil {
					t.Fatal(err)
				}
				for _, addr := range addrs {
					if ip, ok := addr.(*net.IPNet); ok && ip.IP.To4() != nil && ip.IP.IsGlobalUnicast() {
						other = open(ip.IP.To4())
						break
					}
				}
				if other == nil {
					t.Skip("no non-loopback local IPv4 address")
				}
			}
			tun := &appTunnel{ctx: context.Background(), dns: dns.LocalAddr().(*net.UDPAddr).AddrPort(),
				logPath: filepath.Join(t.TempDir(), "tunnel.log")}
			defer tun.flushLog()
			const idle = 250 * time.Millisecond
			done := make(chan struct{})
			go func() {
				defer close(done)
				tun.handleUDP(server, 0, idle)
			}()
			control.SetReadDeadline(time.Now().Add(time.Second))
			var reply [10]byte
			if _, err = io.ReadFull(control, reply[:]); err != nil || reply[1] != 0 {
				t.Fatalf("association failed: %v", err)
			}
			addr := netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), binary.BigEndian.Uint16(reply[8:]))
			packet := []byte{0, 0, 0, 1, 127, 0, 0, 1, 0, 53, 1}
			send := func(ip net.IP, port int) {
				copy(packet[4:8], ip.To4())
				binary.BigEndian.PutUint16(packet[8:10], uint16(port))
				if _, err := src.WriteToUDPAddrPort(packet, addr); err != nil {
					t.Fatal(err)
				}
			}
			send(local, 53)
			if _, err := dns.Read(reply[:]); err != nil {
				t.Fatal(err)
			}
			if kind == "rejected" {
				send(local, 80)
			}
			if other != nil {
				dst := other.LocalAddr().(*net.UDPAddr)
				send(dst.IP, dst.Port)
				if _, err := other.Read(reply[:]); err != nil {
					t.Fatal(err)
				}
				send(local, 53)
				if _, err := dns.Read(reply[:]); err != nil {
					t.Fatal(err)
				}
				select {
				case <-done:
					t.Fatal("DNS idle timeout killed a mixed association")
				case <-time.After(2 * idle):
				}
				control.Close()
			}
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Fatal("stale UDP association retained a client slot")
			}
		})
	}
}
