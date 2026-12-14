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
// Host rules are checked separately, before image-specific decisions.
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

func (p *imagePolicy) match(req *http.Request) *rules.NetworkRule {
	if p == nil || req.Host == "" || !strings.HasPrefix(req.RequestURI, "/") {
		return nil
	}
	r := rules.NewRequest("http://"+req.Host+req.RequestURI, "", rules.TypeImage)
	for _, engine := range p {
		if engine != nil {
			if rule, ok := engine.Match(r); ok {
				return rule
			}
		}
	}
	return nil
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

// Never wait for an upload before reading an early server response. Only walk
// request bodies already buffered with their headers. Other uploads, upgrades
// and ambiguous framing keep the raw duplex relay and an unknown byte count.
func relayPlainHTTP(client, remote net.Conn, in, out *bufio.Reader, ipv6 bool, report func(*http.Request, bool, time.Time, int64, string)) bool {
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
		start := time.Now()
		blocked, allowRule := checkTunnelHost(req.Host, ipv6)
		if blocked {
			report(req, true, start, 0, allowRule)
			io.WriteString(client, imageBlocked)
			return true
		}
		allowed := func(size int64) { report(req, false, start, size, allowRule) }
		if req.ContentLength < 0 || req.ContentLength > int64(in.Buffered()-len(head)) || len(req.TransferEncoding) != 0 ||
			req.Header.Get("Upgrade") != "" || req.Header.Get("Expect") != "" {
			allowed(-1)
			return false
		}
		dest := req.Header.Get("Sec-Fetch-Dest")
		var match *rules.NetworkRule
		if req.Method == http.MethodGet && req.ContentLength == 0 && (dest == "" || dest == "image") {
			match = activeImages.Load().match(req)
		}
		candidate := match != nil && !match.Whitelist
		if match != nil && match.Whitelist && dest == "image" {
			allowRule = match.Text()
		}
		if candidate && dest == "image" {
			report(req, true, start, 0, match.Text())
			io.WriteString(client, imageBlocked)
			return true
		}
		headSize := int64(len(head))
		if sent, err := io.CopyN(remote, in, headSize+req.ContentLength); err != nil {
			allowed(max(0, sent-headSize))
			return true
		}
		remote.SetReadDeadline(time.Now().Add(15 * time.Second))
		reply := peekHead(out)
		remote.SetReadDeadline(time.Time{})
		if reply == nil {
			allowed(-1)
			return false
		}
		res, err := http.ReadResponse(bufio.NewReader(bytes.NewReader(reply)), req)
		responseOK := err == nil && res.ProtoMajor == 1 && res.StatusCode >= 200
		image := responseOK && strings.HasPrefix(strings.ToLower(res.Header.Get("Content-Type")), "image/")
		if image && match != nil && match.Whitelist {
			allowRule = match.Text()
		}
		if candidate && image {
			report(req, true, start, 0, match.Text())
			io.WriteString(client, imageBlocked)
			return true
		}
		// A new request can only be distinguished after a known body boundary.
		if !responseOK {
			allowed(-1)
			return false
		}
		if res.Body == http.NoBody {
			// HEAD can declare a nonzero representation length without sending a body.
			res.ContentLength = 0
			res.TransferEncoding = nil
		}
		if res.ContentLength < 0 || len(res.TransferEncoding) != 0 {
			// Forward the original framing, including chunks and trailers. The
			// parser only observes bytes already sent. Resume raw relay afterwards,
			// since any read-ahead has already reached the client as well.
			observed, err := http.ReadResponse(bufio.NewReader(io.TeeReader(out, client)), req)
			if err != nil {
				allowed(-1)
				return false
			}
			n, err := io.Copy(io.Discard, observed.Body)
			if err != nil {
				allowed(-1)
			} else {
				allowed(req.ContentLength+n)
			}
			return false
		}
		if _, err = io.CopyN(client, out, int64(len(reply))); err != nil {
			allowed(req.ContentLength)
			return true
		}
		n, err := io.CopyN(client, out, res.ContentLength)
		allowed(req.ContentLength+n)
		if err != nil {
			return true
		}
		if req.Close || res.Close {
			return false
		}
	}
}
