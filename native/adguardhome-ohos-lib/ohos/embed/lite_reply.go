//go:build ohos_c_shared

package dnsforward

import (
	"github.com/AdguardTeam/AdGuardHome/internal/filtering"
	"github.com/AdguardTeam/dnsproxy/proxy"
	"github.com/miekg/dns"
)

// LiteReply only uses the stateless response constructors. A CNAME without
// an address needs one round trip through the existing lightweight upstream.
func LiteReply(f *filtering.DNSFilter, req *dns.Msg, res *filtering.Result) (*dns.Msg, error) {
	s := Server{dnsFilter: f}
	p := &proxy.DNSContext{Req: req}
	if res.IsFiltered {
		return s.genDNSFilterMessage(p, res), nil
	}
	if res.CanonName != "" {
		req.Question[0].Name = dns.Fqdn(res.CanonName)
		return req, nil
	}
	if err := s.filterDNSRewrite(req, res, p); err != nil {
		return nil, err
	}
	return p.Res, nil
}

// LiteCheckAnswer reuses the full engine's CNAME, A, AAAA and HTTPS hint
// checks. The caller skips explicitly allowed queries and local rewrites.
func LiteCheckAnswer(f *filtering.DNSFilter, req, answer *dns.Msg, settings *filtering.Settings) (*dns.Msg, *filtering.Result, error) {
	s := Server{dnsFilter: f}
	p := &proxy.DNSContext{Req: req, Res: answer}
	ctx := &dnsContext{proxyCtx: p, setts: settings}
	err := s.filterDNSResponse(ctx)
	return p.Res, ctx.result, err
}
