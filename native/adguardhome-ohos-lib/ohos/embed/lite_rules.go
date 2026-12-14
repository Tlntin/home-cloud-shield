//go:build ohos_c_shared

package main

/*
#include <stdint.h>
#include <stdlib.h>
// kind: 0 forward, 1 block, 2 local rewrite, 3 resolve alias, -1 SERVFAIL.
// Non-null rule and wire are owned by the caller and released with free().
typedef struct {
    int kind;
    char *rule;
    void *wire;
    int size;
    int allowed; // An explicit exception bypasses response filtering.
} ShieldDecision;
*/
import "C"

import (
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"runtime/cgo"
	"strings"
	"unsafe"

	"github.com/AdguardTeam/AdGuardHome/internal/dnsforward"
	"github.com/AdguardTeam/AdGuardHome/internal/filtering"
	"github.com/miekg/dns"
)

// Only the UI-generated first line may select cached lists. Never interpret
// a path or a priority marker inside the downloaded list.
func loadLite(path string, allowlist bool) (*filtering.DNSFilter, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var lists [][]byte
	head, tail, _ := strings.Cut(string(data), "\n")
	if allowlist {
		if head != "*" && head != "/^.*$/" {
			return nil, errors.New("invalid app DNS allowlist")
		}
		data = []byte("/^.*$/\n" + tail)
	} else if names, ok := strings.CutPrefix(head, "! hcs:subs "); ok {
		data = []byte(tail)
		for _, name := range strings.Fields(names) {
			hash, valid := strings.CutSuffix(name, ".txt")
			if !valid || len(hash) == 0 || len(hash) > 8 || strings.Trim(hash, "0123456789abcdef") != "" {
				return nil, errors.New("invalid subscription cache name")
			}
			b, e := os.ReadFile(filepath.Join(filepath.Dir(path), "subs", name))
			if e != nil {
				return nil, e
			}
			lists = append(lists, b)
		}
	}
	return filtering.NewLiteFilter(data, lists)
}

//export ShieldRulesOpen
func ShieldRulesOpen(path *C.char, allowlist C.int, errText **C.char) C.uintptr_t {
	f, err := loadLite(C.GoString(path), allowlist != 0)
	if err != nil {
		*errText = C.CString(err.Error())
		return 0
	}
	return C.uintptr_t(cgo.NewHandle(f))
}

//export ShieldRulesActivate
func ShieldRulesActivate(id C.uintptr_t) {
	cgo.Handle(id).Value().(*filtering.DNSFilter).AttachTunnel(false)
}

//export ShieldLoadedSubscriptions
func ShieldLoadedSubscriptions() C.int {
	return C.int(filtering.TunnelSubscriptions())
}

//export ShieldRulesClose
func ShieldRulesClose(id C.uintptr_t) {
	h := cgo.Handle(id)
	f := h.Value().(*filtering.DNSFilter)
	f.DetachTunnel()
	f.Close()
	h.Delete()
}

func litePack(out C.ShieldDecision, m *dns.Msg) C.ShieldDecision {
	m.Compress = true
	b, err := m.Pack()
	if err != nil || len(b) > dns.MaxMsgSize {
		out.kind = -1
		return out
	}
	out.wire = C.CBytes(b)
	out.size = C.int(len(b))
	return out
}

//export ShieldRulesMatch
func ShieldRulesMatch(id C.uintptr_t, name *C.char, qtype C.uint16_t, wire unsafe.Pointer, size C.int) (out C.ShieldDecision) {
	f := cgo.Handle(id).Value().(*filtering.DNSFilter)
	res, err := f.CheckHostRules(C.GoString(name), uint16(qtype), liteSettings())
	if err != nil {
		out.kind = -1
		return out
	}
	if len(res.Rules) > 0 {
		out.rule = C.CString(res.Rules[0].Text)
	}
	if res.Reason == filtering.NotFilteredAllowList {
		out.allowed = 1
	}
	if !res.IsFiltered && res.Reason != filtering.RewrittenRule {
		return out
	}
	req := new(dns.Msg)
	if req.Unpack(unsafe.Slice((*byte)(wire), int(size))) != nil || len(req.Question) != 1 {
		out.kind = -1
		return out
	}
	reply, err := dnsforward.LiteReply(f, req, &res)
	if err != nil {
		out.kind = -1
		return out
	}
	switch {
	case res.IsFiltered:
		out.kind = 1
	case res.CanonName != "":
		out.kind = 3
	default:
		out.kind = 2
	}
	return litePack(out, reply)
}

// Both modes see requests from the local DNS relay.
func liteSettings() *filtering.Settings {
	return &filtering.Settings{
		ProtectionEnabled: true, FilteringEnabled: true,
		ClientIP: netip.AddrFrom4([4]byte{127, 0, 0, 1}),
	}
}

// ShieldRulesCheckAnswer only returns wire bytes when replacing the original
// reply. Keep upstream flags, EDNS, TTLs and compression intact on a pass.
//
//export ShieldRulesCheckAnswer
func ShieldRulesCheckAnswer(id C.uintptr_t, original unsafe.Pointer, size C.int, response unsafe.Pointer, n C.int) (out C.ShieldDecision) {
	var req, answer dns.Msg
	if size < 12 || n < 12 || size > dns.MaxMsgSize || n > dns.MaxMsgSize ||
		req.Unpack(unsafe.Slice((*byte)(original), int(size))) != nil || len(req.Question) != 1 ||
		answer.Unpack(unsafe.Slice((*byte)(response), int(n))) != nil || len(answer.Question) != 1 ||
		!answer.Response || answer.Id != req.Id ||
		!strings.EqualFold(answer.Question[0].Name, req.Question[0].Name) ||
		answer.Question[0].Qtype != req.Question[0].Qtype || answer.Question[0].Qclass != req.Question[0].Qclass {
		out.kind = -1
		return out
	}
	f := cgo.Handle(id).Value().(*filtering.DNSFilter)
	reply, res, err := dnsforward.LiteCheckAnswer(f, &req, &answer, liteSettings())
	if err != nil {
		out.kind = -1
		return out
	}
	if res == nil || !res.IsFiltered {
		return out
	}
	out.kind = 1
	if len(res.Rules) > 0 {
		out.rule = C.CString(res.Rules[0].Text)
	}
	return litePack(out, reply)
}

//export ShieldFinishAlias
func ShieldFinishAlias(original unsafe.Pointer, size C.int, target unsafe.Pointer, targetSize C.int, response unsafe.Pointer, n C.int) C.ShieldDecision {
	var req, alias, answer dns.Msg
	if req.Unpack(unsafe.Slice((*byte)(original), int(size))) != nil ||
		alias.Unpack(unsafe.Slice((*byte)(target), int(targetSize))) != nil ||
		answer.Unpack(unsafe.Slice((*byte)(response), int(n))) != nil ||
		len(req.Question) != 1 || len(alias.Question) != 1 || len(answer.Question) != 1 ||
		!answer.Response || answer.Id != req.Id || !strings.EqualFold(answer.Question[0].Name, alias.Question[0].Name) ||
		answer.Question[0].Qtype != req.Question[0].Qtype || answer.Question[0].Qclass != req.Question[0].Qclass {
		return C.ShieldDecision{kind: -1}
	}
	answer.Question = req.Question
	cname := &dns.CNAME{Hdr: dns.RR_Header{Name: req.Question[0].Name, Rrtype: dns.TypeCNAME, Class: dns.ClassINET, Ttl: 60}, Target: alias.Question[0].Name}
	answer.Answer = append([]dns.RR{cname}, answer.Answer...)
	return litePack(C.ShieldDecision{kind: 2}, &answer)
}
