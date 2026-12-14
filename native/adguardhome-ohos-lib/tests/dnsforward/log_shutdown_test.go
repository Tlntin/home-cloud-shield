//go:build ohos_c_shared

// Run in internal/dnsforward of the isolated, patched AdGuard Home test tree.
package dnsforward

import (
	"net/netip"
	"testing"

	"github.com/AdguardTeam/AdGuardHome/internal/aghnet"
	"github.com/AdguardTeam/AdGuardHome/internal/querylog"
	"github.com/AdguardTeam/dnsproxy/proxy"
	"github.com/miekg/dns"
)

type shutdownLog struct {
	querylog.QueryLog
	check func()
}

func (l shutdownLog) ShouldLog(string, uint16, uint16, []string) bool {
	l.check()
	return false
}

func TestStopDuringClientLookup(t *testing.T) {
	access, err := newAccessCtx(nil, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	addr := netip.MustParseAddrPort("127.0.0.1:1234")
	s := &Server{anonymizer: aghnet.NewIPMut(nil), access: access}
	checks := 0
	s.queryLog = shutdownLog{check: func() {
		checks++
		// Stop takes this write lock. If it queues behind an outer read
		// lock, IsBlockedClient can never acquire its own read lock.
		if !s.serverLock.TryLock() {
			t.Fatal("query logging held serverLock across client lookup")
		}
		s.serverLock.Unlock()
		if err := s.Stop(); err != nil {
			t.Fatal(err)
		}
		s.IsBlockedClient(addr.Addr(), "")
	}}
	run := func(qtype uint16) {
		req := new(dns.Msg).SetQuestion("delayed.test.", qtype)
		s.processQueryLogsAndStats(&dnsContext{proxyCtx: &proxy.DNSContext{Req: req, Addr: addr}})
	}
	run(dns.TypeA)
	run(dns.TypeANY)
	s.conf.RefuseAny = true
	run(dns.TypeANY)
	s.Close()
	run(dns.TypeA)
	if checks != 2 {
		t.Fatalf("client lookups = %d, want 2", checks)
	}
}
