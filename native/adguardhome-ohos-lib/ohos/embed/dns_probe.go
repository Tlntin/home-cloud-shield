package main

import (
	"context"
	"log/slog"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/AdguardTeam/dnsproxy/upstream"
	"github.com/miekg/dns"
)

// A worker may still be waiting in the ArkTS task pool when its page closes.
// Only live batches can start queries. Never hold a lock during network I/O.
type dnsProbeBatch struct {
	ctx    context.Context
	cancel context.CancelFunc
}

var probeBatches sync.Map
var probeSequence atomic.Int32

func beginDNSProbe() int32 {
	id := probeSequence.Add(1)
	ctx, cancel := context.WithCancel(context.Background())
	probeBatches.Store(id, dnsProbeBatch{ctx, cancel})
	return id
}

func endDNSProbe(id int32) {
	if batch, ok := probeBatches.LoadAndDelete(id); ok {
		batch.(dnsProbeBatch).cancel()
	}
}

func probeInBatch(id int32, address, bootstrap string) int {
	batch, ok := probeBatches.Load(id)
	if !ok {
		return -1
	}
	return probeDNS(batch.(dnsProbeBatch).ctx, address, bootstrap)
}

// Some transports have longer handshake deadlines and internal retries. Let
// the caller return at the deadline, but keep client ownership in the worker
// until Exchange returns. Bound outstanding work even across repeated cancels.
var probeSlots = make(chan struct{}, 6)

func probeDNS(parent context.Context, address, bootstrap string) int {
	ctx, cancel := context.WithTimeout(parent, 6*time.Second)
	defer cancel()
	select {
	case probeSlots <- struct{}{}:
	case <-ctx.Done():
		return -1
	}
	samples := make(chan time.Duration, 3)
	go func() {
		defer func() { <-probeSlots }()
		defer close(samples)
		queryProbeServer(ctx, address, bootstrap, samples)
	}()
	return probeMedian(ctx, samples)
}

// The test client is independent of the running filter's cache and query log.
func queryProbeServer(ctx context.Context, address, bootstrap string, samples chan<- time.Duration) {
	opts := &upstream.Options{Timeout: 1800 * time.Millisecond, Logger: slog.New(slog.DiscardHandler)}
	var resolvers upstream.ParallelResolver
	for _, ip := range strings.Fields(bootstrap) {
		if _, err := netip.ParseAddr(ip); err != nil {
			return
		}
		r, err := upstream.NewUpstreamResolver(ip, opts)
		if r != nil {
			defer r.Close()
		}
		if err != nil {
			return
		}
		resolvers = append(resolvers, upstream.NewCachingResolver(r))
	}
	if len(resolvers) > 0 {
		opts.Bootstrap = resolvers
	}
	u, err := upstream.AddressToUpstream(address, opts)
	if err != nil {
		return
	}
	defer u.Close()
	measureDNS(ctx, u.Exchange, samples)
}

func measureDNS(ctx context.Context, exchange func(*dns.Msg) (*dns.Msg, error), samples chan<- time.Duration) {
	for range 3 {
		if ctx.Err() != nil {
			return
		}
		query := new(dns.Msg).SetQuestion("example.com.", dns.TypeA)
		start := time.Now()
		reply, err := exchange(query)
		elapsed := time.Since(start)
		if err == nil && ctx.Err() == nil && validProbeReply(query, reply) {
			samples <- elapsed
		}
	}
}

func validProbeReply(query, reply *dns.Msg) bool {
	if reply == nil || reply.Id != query.Id || !reply.Response || reply.Opcode != dns.OpcodeQuery ||
		reply.Truncated || reply.Rcode != dns.RcodeSuccess || len(reply.Question) != 1 {
		return false
	}
	q := reply.Question[0]
	if q.Qtype != dns.TypeA || q.Qclass != dns.ClassINET || !strings.EqualFold(q.Name, query.Question[0].Name) {
		return false
	}

	// Answer order is arbitrary. Only accept addresses belonging to this name
	// or its CNAME chain. Limit the walk even for a cyclic answer.
	aliases := make(map[string]string)
	addresses := make(map[string]bool)
	for _, rr := range reply.Answer {
		if rr.Header().Class != dns.ClassINET {
			continue
		}
		owner := dns.CanonicalName(rr.Header().Name)
		switch record := rr.(type) {
		case *dns.CNAME:
			aliases[owner] = dns.CanonicalName(record.Target)
		case *dns.A:
			if ip := record.A.To4(); ip != nil && !ip.IsUnspecified() && !ip.IsLoopback() {
				addresses[owner] = true
			}
		}
	}
	name := dns.CanonicalName(q.Name)
	for i := 0; i <= len(aliases) && name != ""; i++ {
		if addresses[name] {
			return true
		}
		name = aliases[name]
	}
	return false
}

func probeMedian(ctx context.Context, samples <-chan time.Duration) int {
	var valid []time.Duration
read:
	for {
		select {
		case <-ctx.Done():
			if ctx.Err() == context.Canceled {
				return -1
			}
			break read
		case sample, ok := <-samples:
			if !ok {
				break read
			}
			valid = append(valid, sample)
		}
	}
	// A failed attempt ranks after any valid reply.
	if len(valid) < 2 {
		return -1
	}
	slices.Sort(valid)
	return max(1, int(valid[1].Round(time.Millisecond).Milliseconds()))
}
