//go:build ohos_c_shared

package main

import "C"

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/AdguardTeam/AdGuardHome/internal/filtering"
)

const (
	tunnelMaxRules   = 256
	tunnelMaxClients = 512
	tunnelDNSIdle    = 15 * time.Second
)

var tunnel *appTunnel

type appTunnel struct {
	ctx       context.Context
	cancel    context.CancelFunc
	listener  *net.TCPListener
	done      chan struct{}
	clients   sync.WaitGroup
	password  string
	dns       netip.AddrPort
	blockIPv6 bool
	rules     map[netip.AddrPort]struct{}
	logPath   string
	logMu     sync.Mutex
	logBuffer []byte
	logTimer  *time.Timer
	lastEvent time.Time
	https     *httpsPolicy
}

func parseTunnelRules(text string) (map[netip.AddrPort]struct{}, error) {
	rules := make(map[netip.AddrPort]struct{})
	for i, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		var dst netip.AddrPort
		if ip, err := netip.ParseAddr(line); err == nil && ip.Zone() == "" {
			dst = netip.AddrPortFrom(ip.Unmap(), 0)
		} else if ap, err := netip.ParseAddrPort(line); err == nil && ap.Port() != 0 && ap.Addr().Zone() == "" {
			dst = netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port())
		} else {
			return nil, fmt.Errorf("invalid IP or port on line %d", i+1)
		}
		rules[dst] = struct{}{}
		if len(rules) > tunnelMaxRules {
			return nil, fmt.Errorf("at most %d IP rules are supported", tunnelMaxRules)
		}
	}
	return rules, nil
}

// An empty path disables HTTP filtering, including in DNS allowlist mode.
//
//export ShieldTunnelSetImageRules
func ShieldTunnelSetImageRules(path *C.char) *C.char {
	name := C.GoString(path)
	if name == "" {
		activeImages.Store(nil)
		return nil
	}
	data, err := os.ReadFile(name)
	if err != nil {
		return C.CString(err.Error())
	}
	policy, err := compileImages(string(data))
	if err != nil {
		return C.CString(err.Error())
	}
	activeImages.Store(policy)
	return nil
}

//export ShieldTunnelValidateRules
func ShieldTunnelValidateRules(rules *C.char) *C.char {
	if _, err := parseTunnelRules(C.GoString(rules)); err != nil {
		return C.CString(err.Error())
	}
	return nil
}

// ShieldTunnelStart returns the listener port and password, separated by a
// newline. A failed start returns an error message with no newline.
//
//export ShieldTunnelStart
func ShieldTunnelStart(rules, logPath *C.char, dnsPort, blockIPv6 C.int) *C.char {
	return startTunnel(rules, logPath, dnsPort, blockIPv6, nil)
}

//export ShieldTunnelStartHTTPS
func ShieldTunnelStartHTTPS(rules, logPath *C.char, dnsPort, blockIPv6 C.int, paths, systemRoots *C.char) *C.char {
	logFile := C.GoString(logPath)
	policy, err := loadHTTPSPolicy(logFile, C.GoString(paths), C.GoString(systemRoots))
	if err != nil {
		return C.CString(err.Error())
	}
	return startTunnel(rules, logPath, dnsPort, blockIPv6, policy)
}

//export ShieldTunnelValidateHTTPS
func ShieldTunnelValidateHTTPS(paths, logPath, systemRoots *C.char) *C.char {
	rules, log := C.GoString(paths), C.GoString(logPath)
	var err error
	if log == "" {
		_, err = parseHTTPSPolicy(rules)
	} else {
		_, err = loadHTTPSPolicy(log, rules, C.GoString(systemRoots))
	}
	if err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export ShieldTunnelHTTPSCertificate
func ShieldTunnelHTTPSCertificate(directory *C.char) *C.char {
	_, certificate, err := readHTTPSCA(C.GoString(directory), true)
	if err != nil {
		var pathErr *os.PathError
		if errors.As(err, &pathErr) {
			return C.CString(fmt.Sprintf("%s: %s", pathErr.Op, pathErr.Err))
		}
		return C.CString(err.Error())
	}
	return C.CString(string(certificate))
}

//export ShieldTunnelSetHTTPSURLRules
func ShieldTunnelSetHTTPSURLRules(path *C.char) *C.char {
	name := C.GoString(path)
	if name == "" {
		activeHTTPSURLRules.Store(nil)
		return nil
	}
	data, err := os.ReadFile(name)
	if err != nil {
		return C.CString(err.Error())
	}
	activeHTTPSURLRules.Store(compileHTTPSURLRules(string(data)))
	return nil
}

func listenTunnel() (*net.TCPListener, error) {
	// The only peer is the in-process TUN engine. Kernel teardown already
	// signals its exit, so periodic TCP probes on every local flow are redundant.
	lc := net.ListenConfig{KeepAlive: -1}
	l, err := lc.Listen(context.Background(), "tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	return l.(*net.TCPListener), nil
}

func startTunnel(rules, logPath *C.char, dnsPort, blockIPv6 C.int, https *httpsPolicy) *C.char {
	if tunnel != nil {
		return C.CString("tunnel relay already running")
	}
	policy, err := parseTunnelRules(C.GoString(rules))
	if err != nil {
		return C.CString(err.Error())
	}
	var secret [24]byte
	if _, err = rand.Read(secret[:]); err != nil {
		return C.CString("could not generate tunnel credentials")
	}
	listener, err := listenTunnel()
	if err != nil {
		return C.CString(err.Error())
	}
	path := C.GoString(logPath)
	logFile, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		listener.Close()
		return C.CString(err.Error())
	}
	logFile.Close()
	ctx, cancel := context.WithCancel(context.Background())
	tunnel = &appTunnel{
		ctx: ctx, cancel: cancel, listener: listener, done: make(chan struct{}),
		password: hex.EncodeToString(secret[:]), rules: policy, logPath: path,
		dns:       netip.AddrPortFrom(netip.AddrFrom4([4]byte{127, 0, 0, 1}), uint16(dnsPort)),
		blockIPv6: blockIPv6 != 0, https: https,
	}
	go tunnel.serve()
	return C.CString(fmt.Sprintf("%d\n%s", listener.Addr().(*net.TCPAddr).Port, tunnel.password))
}

//export ShieldTunnelStop
func ShieldTunnelStop() {
	if tunnel == nil {
		return
	}
	tunnel.cancel()
	tunnel.listener.Close()
	<-tunnel.done
	tunnel.clients.Wait()
	tunnel.flushLog()
	tunnel = nil
	activeImages.Store(nil)
	activeHTTPSURLRules.Store(nil)
}

func (t *appTunnel) record(network, action string, dst netip.AddrPort, reason string) {
	t.recordAt(time.Now(), network, action, dst, reason)
}

// HTTP records are completed after forwarding but ordered by request start.
func (t *appTunnel) recordAt(start time.Time, network, action string, dst netip.AddrPort, reason string) {
	t.logMu.Lock()
	defer t.logMu.Unlock()
	if reason != "" {
		reason = "\t" + reason
	}
	t.logBuffer = fmt.Appendf(t.logBuffer, "%s\t%s\t%s\t%s%s\n", start.UTC().Format("2006-01-02T15:04:05.000Z"), network, action, dst, reason)
	// Isolated requests need no timer. During bursts the first queued event
	// sets a fixed deadline, so continuous traffic cannot starve the UI.
	const window = 100 * time.Millisecond
	now := time.Now()
	isolated := now.Sub(t.lastEvent) >= window
	t.lastEvent = now
	if isolated || len(t.logBuffer) >= 16*1024 {
		t.flushLogLocked()
	} else if t.logTimer == nil {
		t.logTimer = time.AfterFunc(window, t.flushLog)
	}
}

func (t *appTunnel) flushLog() {
	t.logMu.Lock()
	defer t.logMu.Unlock()
	if t.logTimer != nil {
		t.logTimer.Stop()
		t.logTimer = nil
	}
	t.flushLogLocked()
}

func (t *appTunnel) flushLogLocked() {
	if len(t.logBuffer) == 0 {
		return
	}
	// Reopen per batch to follow retention rotation and file replacement.
	f, err := os.OpenFile(t.logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if err == nil {
		_, _ = f.Write(t.logBuffer)
		f.Close()
	}
	t.logBuffer = t.logBuffer[:0]
}

func (t *appTunnel) dial(ctx context.Context, network string, dst netip.AddrPort) (net.Conn, error) {
	ip := dst.Addr()
	_, blockIP := t.rules[netip.AddrPortFrom(ip, 0)]
	_, blockEndpoint := t.rules[dst]
	if blockIP || blockEndpoint || (t.blockIPv6 && ip.Is6()) {
		t.record(network, "blocked", dst, "")
		return nil, os.ErrPermission
	}
	remote, action := dst, "allowed"
	if dst.Port() == 53 {
		remote, action = t.dns, "dns"
	} else if ip.IsLoopback() || ip.IsUnspecified() || ip.IsMulticast() {
		t.record(network, "blocked", dst, "")
		return nil, os.ErrPermission
	}
	dialer := net.Dialer{Timeout: 5 * time.Second}
	conn, err := dialer.DialContext(ctx, network, remote.String())
	if err != nil {
		var errno syscall.Errno
		reason := "dial_error"
		switch {
		case errors.Is(err, context.Canceled):
			return nil, err
		case errors.Is(err, context.DeadlineExceeded):
			reason = "timeout"
		case errors.As(err, &errno):
			reason = errno.Error()
		}
		t.record(network, "failed", dst, reason)
	} else if action != "dns" {
		t.record(network, action, dst, "")
	}
	return conn, err
}

func (t *appTunnel) serve() {
	defer close(t.done)
	slots := make(chan struct{}, tunnelMaxClients)
	var lastOverload time.Time
	for {
		client, err := t.listener.AcceptTCP()
		if err != nil {
			if t.ctx.Err() != nil {
				return
			}
			if time.Since(lastOverload) >= time.Minute {
				lastOverload = time.Now()
				t.record("tcp", "failed", t.listener.Addr().(*net.TCPAddr).AddrPort(), "relay_accept")
			}
			// A temporary descriptor shortage must not kill the listener.
			select {
			case <-t.ctx.Done():
				return
			case <-time.After(250 * time.Millisecond):
				continue
			}
		}
		select {
		case slots <- struct{}{}:
		default:
			client.Close()
			if time.Since(lastOverload) >= time.Minute {
				lastOverload = time.Now()
				t.record("tcp", "failed", t.listener.Addr().(*net.TCPAddr).AddrPort(), "relay_capacity")
			}
			continue
		}
		t.clients.Add(1)
		go func() {
			defer t.clients.Done()
			defer func() { <-slots }()
			defer client.Close()
			stop := context.AfterFunc(t.ctx, func() { client.Close() })
			defer stop()
			t.handle(client)
		}()
	}
}

// The local relay accepts only authenticated SOCKS5 IP requests from the TUN.
// All reads are exact so a request followed by payload stays on the socket.
func (t *appTunnel) handle(client *net.TCPConn) {
	client.SetDeadline(time.Now().Add(5 * time.Second))
	var header [4]byte
	if _, err := io.ReadFull(client, header[:2]); err != nil || header[0] != 5 {
		return
	}
	methods := make([]byte, int(header[1]))
	if _, err := io.ReadFull(client, methods); err != nil || !strings.ContainsRune(string(methods), 2) {
		client.Write([]byte{5, 255})
		return
	}
	if _, err := client.Write([]byte{5, 2}); err != nil {
		return
	}
	if _, err := io.ReadFull(client, header[:2]); err != nil || header[0] != 1 {
		return
	}
	user := make([]byte, int(header[1])+1)
	if _, err := io.ReadFull(client, user); err != nil {
		return
	}
	pass := make([]byte, int(user[len(user)-1]))
	if _, err := io.ReadFull(client, pass); err != nil {
		return
	}
	if string(user[:len(user)-1]) != "shield" || subtle.ConstantTimeCompare(pass, []byte(t.password)) != 1 {
		client.Write([]byte{1, 1})
		return
	}
	if _, err := client.Write([]byte{1, 0}); err != nil {
		return
	}
	if _, err := io.ReadFull(client, header[:]); err != nil || header[0] != 5 || header[2] != 0 {
		return
	}
	addrLen := tunnelAddressLength(header[3])
	if addrLen == 0 {
		tunnelReply(client, 8, 0)
		return
	}
	var address [18]byte
	if _, err := io.ReadFull(client, address[:addrLen]); err != nil {
		return
	}
	client.SetDeadline(time.Time{})
	switch header[1] {
	case 1:
		dst := tunnelEndpoint(address[:addrLen])
		if dst.Port() != 0 {
			t.handleTCP(client, dst)
		}
	case 3:
		t.handleUDP(client, tunnelEndpoint(address[:addrLen]).Port(), tunnelDNSIdle)
	default:
		tunnelReply(client, 7, 0)
	}
}

func tunnelAddressLength(typ byte) int {
	switch typ {
	case 1:
		return 6
	case 4:
		return 18
	}
	return 0
}

func tunnelEndpoint(address []byte) netip.AddrPort {
	ip, _ := netip.AddrFromSlice(address[:len(address)-2])
	return netip.AddrPortFrom(ip.Unmap(), binary.BigEndian.Uint16(address[len(address)-2:]))
}

func tunnelReply(conn net.Conn, status byte, port uint16) error {
	_, err := conn.Write([]byte{5, status, 0, 1, 127, 0, 0, 1, byte(port >> 8), byte(port)})
	return err
}

func (t *appTunnel) handleTCP(client *net.TCPConn, dst netip.AddrPort) {
	upstream, err := t.dial(t.ctx, "tcp", dst)
	if err != nil {
		tunnelReply(client, 5, 0)
		return
	}
	remote := upstream.(*net.TCPConn)
	defer remote.Close()
	stop := context.AfterFunc(t.ctx, func() { remote.Close() })
	defer stop()
	if tunnelReply(client, 0, 0) != nil {
		return
	}
	t.relayTCP(client, remote, dst)
}

func (t *appTunnel) relayTCP(client, remote *net.TCPConn, dst netip.AddrPort) {
	var fromClient, fromRemote io.Reader = client, remote
	if dst.Port() == 443 && t.https != nil {
		var handled bool
		fromClient, handled = t.relayHTTPS(client, remote, dst)
		if handled {
			return
		}
	}
	if dst.Port() == 80 {
		in, out := bufio.NewReaderSize(client, 32768), bufio.NewReaderSize(remote, 32768)
		if relayPlainHTTP(client, remote, in, out, dst.Addr().Is6(), func(req *http.Request, blocked bool, start time.Time, size int64, rule string) {
			t.recordPlainHTTP(req, dst, blocked, start, size, rule)
		}) {
			return
		}
		fromClient, fromRemote = in, out
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		// With inspection off, keep the reverse stream live even for
		// server-first protocols using port 443.
		if dst.Port() == 443 && t.https == nil {
			reader, blocked := t.relayHTTPS(client, remote, dst)
			if blocked {
				remote.Close()
				return
			}
			fromClient = reader
		}
		io.Copy(remote, fromClient)
		// HEV terminates its SOCKS session on FIN and never half-closes
		// the local socket. No reader remains for a late response. Wake the
		// reverse copy even when the upstream never sends its own FIN.
		remote.Close()
	}()
	if _, err := io.Copy(client, fromRemote); err != nil {
		client.Close()
	} else {
		client.CloseWrite()
	}
	<-done
}

func checkTunnelHost(authority string, ipv6 bool) (bool, string) {
	if strings.Contains(authority, ":") {
		host, port, err := net.SplitHostPort(authority)
		if err != nil || port == "" || strings.Trim(port, "0123456789") != "" {
			return false, ""
		}
		authority = host
	}
	host := strings.ToLower(strings.TrimSuffix(authority, "."))
	if !validHTTPSHost(host) {
		return false, ""
	}
	return filtering.TunnelHost(host, ipv6)
}

// A dash in the rule column denotes a default decision. Older logs have no such column.
func activityFields(size int64, rule string) string {
	if rule == "" {
		rule = "-"
	} else if strings.ContainsAny(rule, "\t\r\n") {
		rule = strings.Join(strings.Fields(rule), " ")
	}
	if size < 0 {
		return "\t-\t" + rule
	}
	return fmt.Sprintf("\t%d\t%s", size, rule)
}

func (t *appTunnel) recordPlainHTTP(req *http.Request, dst netip.AddrPort, blocked bool, start time.Time, size int64, rule string) {
	authority, err := url.Parse("http://" + req.Host)
	if err != nil || authority.Host != req.Host || authority.Hostname() == "" || len(req.Host) > 260 {
		return
	}
	path := req.URL.EscapedPath()
	if !strings.HasPrefix(path, "/") || len(path) > 2048 {
		return
	}
	action := "allowed"
	if blocked {
		action = "blocked"
	}
	message := req.Method + " " + strings.ToLower(authority.Host) + path
	t.recordAt(start, "HTTP", action, dst, message+activityFields(size, rule))
}

func (t *appTunnel) handleUDP(client *net.TCPConn, sourcePort uint16, dnsIdle time.Duration) {
	peer := client.RemoteAddr().(*net.TCPAddr).AddrPort().Addr().Unmap()
	relay, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		tunnelReply(client, 1, 0)
		return
	}
	defer relay.Close()
	if tunnelReply(client, 0, relay.LocalAddr().(*net.UDPAddr).AddrPort().Port()) != nil {
		return
	}
	ctx, cancel := context.WithCancel(t.ctx)
	done := make(chan struct{})
	go func() {
		defer close(done)
		// Expiring an association must release the control connection too.
		defer client.CloseRead()
		t.relayDatagrams(ctx, relay, peer, sourcePort, dnsIdle)
	}()
	io.Copy(io.Discard, client)
	cancel()
	relay.Close()
	<-done
}

func (t *appTunnel) relayDatagrams(ctx context.Context, relay *net.UDPConn, peer netip.Addr, sourcePort uint16, dnsIdle time.Duration) {
	ctx, cancel := context.WithCancel(ctx)
	var mu sync.Mutex
	var workers sync.WaitGroup
	flows := make(map[netip.AddrPort]net.Conn)
	// Keep failures separate from live sockets. A transient error should
	// neither consume a flow slot nor disable this peer for the whole session.
	retryAfter := make(map[netip.AddrPort]time.Time)
	defer workers.Wait()
	defer cancel()
	buf := make([]byte, 65535)
	// Each short-lived DNS source port otherwise occupies a SOCKS slot for
	// the full ten-minute tunnel timeout. Keep mixed/QUIC associations intact.
	dnsOnly := true
	relay.SetReadDeadline(time.Now().Add(dnsIdle))
	for {
		n, src, err := relay.ReadFromUDPAddrPort(buf)
		if err != nil {
			return
		}
		if src.Addr().Unmap() != peer || (sourcePort != 0 && src.Port() != sourcePort) ||
			n < 4 || buf[0] != 0 || buf[1] != 0 || buf[2] != 0 {
			continue
		}
		length := tunnelAddressLength(buf[3])
		if length == 0 || n < 4+length {
			continue
		}
		sourcePort = src.Port()
		dst := tunnelEndpoint(buf[4 : 4+length])
		if dst.Port() == 0 {
			continue
		}
		if until, ok := retryAfter[dst]; ok {
			if time.Now().Before(until) {
				continue
			}
			delete(retryAfter, dst)
		}
		mu.Lock()
		conn, exists := flows[dst]
		canDial := !exists && len(flows) < 32
		mu.Unlock()
		if canDial {
			conn, err = t.dial(ctx, "udp", dst)
			if err != nil {
				if len(retryAfter) >= 32 {
					clear(retryAfter)
				}
				retryAfter[dst] = time.Now().Add(time.Second)
				continue
			}
			mu.Lock()
			flows[dst] = conn
			mu.Unlock()
			header := append([]byte(nil), buf[:4+length]...)
			workers.Add(1)
			go func() {
				defer workers.Done()
				stop := context.AfterFunc(ctx, func() { conn.Close() })
				defer stop()
				defer conn.Close()
				defer func() {
					mu.Lock()
					delete(flows, dst)
					mu.Unlock()
				}()
				reply := make([]byte, 65535)
				copy(reply, header)
				for {
					conn.SetReadDeadline(time.Now().Add(time.Minute))
					size, err := conn.Read(reply[len(header):])
					if err != nil {
						return
					}
					if _, err := relay.WriteToUDPAddrPort(reply[:len(header)+size], src); err != nil {
						return
					}
				}
			}()
		}
		if conn != nil {
			if _, err := conn.Write(buf[4+length : n]); err != nil {
				// Wake the reader so its deferred cleanup retires this socket.
				conn.Close()
				continue
			}
			// Rejected or unreachable peers must not keep a slot alive.
			if dnsOnly {
				if dst.Port() == 53 {
					relay.SetReadDeadline(time.Now().Add(dnsIdle))
				} else {
					dnsOnly = false
					relay.SetReadDeadline(time.Time{})
				}
			}
		}
	}
}
