//go:build ohos_c_shared

package filtering

import (
	"context"
	"log/slog"
	"net/netip"
	"sync"

	"github.com/AdguardTeam/AdGuardHome/internal/filtering/rulelist"
	"github.com/miekg/dns"
)

// NewLiteFilter uses the same rule storage, custom tiers and matching logic as
// full mode. No updater, resolvers, service checks or background tasks.
func NewLiteFilter(user []byte, subscriptions [][]byte) (*DNSFilter, error) {
	lists := []Filter{{ID: rulelist.URLFilterIDCustom, Data: user}}
	for i, data := range subscriptions {
		lists = append(lists, Filter{ID: rulelist.URLFilterID(i + 1), Data: data})
	}
	d := &DNSFilter{logger: slog.New(slog.DiscardHandler), confMu: &sync.RWMutex{},
		conf: &Config{BlockingMode: BlockingModeDefault, BlockedResponseTTL: 60}}
	if err := d.initFiltering(context.Background(), nil, lists); err != nil {
		return nil, err
	}
	return d, nil
}

// The tunnel borrows the live DNS engine. Keep its storage open until the
// last concurrent host lookup returns, including during lite hot reloads.
var tunnelDNS struct {
	sync.RWMutex
	filter *DNSFilter
	full   bool
}

func (d *DNSFilter) AttachTunnel(full bool) {
	tunnelDNS.Lock()
	tunnelDNS.filter, tunnelDNS.full = d, full
	tunnelDNS.Unlock()
}

func (d *DNSFilter) DetachTunnel() {
	tunnelDNS.Lock()
	if tunnelDNS.filter == d {
		tunnelDNS.filter = nil
	}
	tunnelDNS.Unlock()
}

func TunnelSubscriptions() int {
	tunnelDNS.RLock()
	defer tunnelDNS.RUnlock()
	d := tunnelDNS.filter
	if d == nil {
		return 0
	}
	d.engineLock.RLock()
	defer d.engineLock.RUnlock()
	return d.loadedSubscriptions
}

// Check only local rules. Never issue a DNS query or run remote checks.
func TunnelHost(host string, ipv6 bool) (blocked bool, rule string) {
	tunnelDNS.RLock()
	defer tunnelDNS.RUnlock()
	d := tunnelDNS.filter
	if d == nil {
		return false, ""
	}
	qtype := uint16(dns.TypeA)
	if ipv6 {
		qtype = dns.TypeAAAA
	}
	settings := &Settings{ProtectionEnabled: true, FilteringEnabled: true, ClientIP: netip.AddrFrom4([4]byte{127, 0, 0, 1})}
	if tunnelDNS.full {
		enabled, _ := d.ProtectionStatus()
		if !enabled {
			return false, ""
		}
		settings.FilteringEnabled = d.Settings().FilteringEnabled
		if d.applyClientFiltering != nil {
			d.applyClientFiltering("", settings.ClientIP, settings)
		}
		if !settings.FilteringEnabled || d.processRewrites(host, qtype).Reason == Rewritten {
			return false, ""
		}
	}
	res, err := d.CheckHostRules(host, qtype, settings)
	if err != nil || len(res.Rules) == 0 {
		return false, ""
	}
	if res.Reason == NotFilteredAllowList {
		return false, res.Rules[0].Text
	}
	if res.Reason != FilteredBlockList {
		return false, ""
	}
	// Hosts entries pointing at a real address are local mappings.
	for _, r := range res.Rules {
		if r.IP.IsValid() && !r.IP.IsUnspecified() && !r.IP.IsLoopback() {
			return false, ""
		}
	}
	return true, res.Rules[0].Text
}
