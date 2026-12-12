//go:build ohos_c_shared

package main

import (
	"bufio"
	"bytes"
	"io"
	"net"
	"net/http"
	"strings"
	"sync/atomic"
	"time"

	"github.com/AdguardTeam/urlfilter"
	"github.com/AdguardTeam/urlfilter/filterlist"
	"github.com/AdguardTeam/urlfilter/rules"
)

// In priority order: built-in exceptions, built-in image blocks, then imports.
// Plain DNS blocks must never turn into HTTP filters, or vice versa.
type imagePolicy [3]*urlfilter.NetworkEngine

var activeImages atomic.Pointer[imagePolicy]

func compileImages(text string) (*imagePolicy, error) {
	var groups [3][]string
	custom, hasBlock := false, false
	for raw := range strings.SplitSeq(text, "\n") {
		line := strings.TrimSpace(raw)
		if line == "! hcs:custom" {
			custom = true
		}
		if line == "" || line[0] == '!' || line[0] == '#' {
			continue
		}
		pattern, opts, _ := strings.Cut(line, "$")
		host, allow := strings.CutPrefix(pattern, "@@")
		image, valid := false, true
		if opts != "" {
			for opt := range strings.SplitSeq(strings.ToLower(opts), ",") {
				switch opt {
				case "image":
					image = true
				case "important", "badfilter":
				default:
					valid = false
				}
			}
		}
		// Also honor ordinary domain exceptions when an image rule matches.
		if !valid || (!image && (!allow || !strings.HasPrefix(host, "|"))) {
			continue
		}
		if strings.HasPrefix(host, "|") && !strings.HasPrefix(host, "||") &&
			strings.HasSuffix(host, "|") && len(host) > 2 && !strings.Contains(host, "/") {
			line = strings.Replace(line, host, "|http://"+host[1:len(host)-1]+"^", 1)
		}
		group := 2
		if custom {
			group = 1
			if allow {
				group = 0
			}
		}
		groups[group] = append(groups[group], line)
		hasBlock = hasBlock || !allow
	}
	if !hasBlock {
		return nil, nil
	}
	p := new(imagePolicy)
	for i, lines := range groups {
		if len(lines) == 0 {
			continue
		}
		store, err := filterlist.NewRuleStorage([]filterlist.RuleList{
			&filterlist.StringRuleList{ID: i + 1, RulesText: strings.Join(lines, "\n"), IgnoreCosmetic: true},
		})
		if err != nil {
			return nil, err
		}
		p[i] = urlfilter.NewNetworkEngine(store)
	}
	return p, nil
}

func (p *imagePolicy) matches(req *http.Request) bool {
	if p == nil || req.Host == "" || !strings.HasPrefix(req.RequestURI, "/") {
		return false
	}
	r := rules.NewRequest("http://"+req.Host+req.RequestURI, "", rules.TypeImage)
	for _, engine := range p {
		if engine != nil {
			if rule, ok := engine.Match(r); ok {
				return !rule.Whitelist
			}
		}
	}
	return false
}

// Only peek at bounded HTTP/1 headers. Non-HTTP traffic and unsupported
// framing fall back to the original byte relay with no bytes discarded.
func peekHead(r *bufio.Reader) []byte {
	for n, start := 1, 0; n <= r.Size(); {
		b, err := r.Peek(n)
		if err != nil {
			return nil
		}
		if end := bytes.Index(b[start:], []byte("\r\n\r\n")); end >= 0 {
			return b[:start+end+4]
		}
		start = max(0, n-3)
		if n < r.Buffered() {
			n = r.Buffered()
		} else {
			n++
		}
	}
	return nil
}

const imageBlocked = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"

func peekRequestHead(r *bufio.Reader) []byte {
	for n := 1; n <= 16; n++ {
		prefix, err := r.Peek(n)
		if err != nil {
			return nil
		}
		c := prefix[n-1]
		if c == ' ' && n > 1 {
			return peekHead(r)
		}
		if c < 'A' || c > 'Z' {
			return nil
		}
	}
	return nil
}

// Report the HTTP/1 request header and keep the raw relay for bodies, upgrades
// or framing we do not walk. Only the existing bodyless GETs use image rules.
func relayPlainHTTP(client, remote net.Conn, in, out *bufio.Reader, report func(*http.Request, bool)) bool {
	for {
		client.SetReadDeadline(time.Now().Add(5 * time.Second))
		head := peekRequestHead(in)
		client.SetReadDeadline(time.Time{})
		if head == nil {
			return false
		}
		req, err := http.ReadRequest(bufio.NewReader(bytes.NewReader(head)))
		if err != nil || req.ProtoMajor != 1 || req.Method == http.MethodConnect {
			return false
		}
		if req.Method != http.MethodGet || req.ContentLength != 0 || len(req.TransferEncoding) != 0 ||
			req.Header.Get("Upgrade") != "" || req.Header.Get("Expect") != "" {
			report(req, false)
			return false
		}
		dest := req.Header.Get("Sec-Fetch-Dest")
		candidate := (dest == "" || dest == "image") && activeImages.Load().matches(req)
		if candidate && dest == "image" {
			report(req, true)
			io.WriteString(client, imageBlocked)
			return true
		}
		if _, err = io.CopyN(remote, in, int64(len(head))); err != nil {
			return true
		}
		if !candidate {
			report(req, false)
		}
		remote.SetReadDeadline(time.Now().Add(15 * time.Second))
		reply := peekHead(out)
		remote.SetReadDeadline(time.Time{})
		if reply == nil {
			if candidate {
				report(req, false)
			}
			return false
		}
		res, err := http.ReadResponse(bufio.NewReader(bytes.NewReader(reply)), req)
		responseOK := err == nil && res.ProtoMajor == 1 && res.StatusCode >= 200
		blocked := candidate && responseOK && strings.HasPrefix(strings.ToLower(res.Header.Get("Content-Type")), "image/")
		if candidate {
			report(req, blocked)
		}
		if blocked {
			io.WriteString(client, imageBlocked)
			return true
		}
		if !responseOK {
			return false
		}
		// A fixed-length response allows another GET on this connection.
		if res.ContentLength < 0 || len(res.TransferEncoding) != 0 || req.Close || res.Close {
			return false
		}
		if _, err = io.CopyN(client, out, int64(len(reply))); err != nil {
			return true
		}
		if _, err = io.CopyN(client, out, res.ContentLength); err != nil {
			return true
		}
	}
}
