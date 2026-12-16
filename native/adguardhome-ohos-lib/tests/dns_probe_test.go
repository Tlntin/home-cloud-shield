package main

import (
	"context"
	"net"
	"testing"
	"time"

	"github.com/miekg/dns"
)

func probeReply(q *dns.Msg) *dns.Msg {
	r := new(dns.Msg).SetReply(q)
	r.Answer = []dns.RR{&dns.A{
		Hdr: dns.RR_Header{Name: q.Question[0].Name, Rrtype: dns.TypeA, Class: dns.ClassINET},
		A:   net.IPv4(192, 0, 2, 42),
	}}
	return r
}

func TestProbeDNS(t *testing.T) {
	for _, network := range []string{"udp", "tcp"} {
		t.Run(network, func(t *testing.T) {
			ready := make(chan struct{})
			srv := &dns.Server{Addr: "127.0.0.1:0", Net: network, NotifyStartedFunc: func() { close(ready) },
				Handler: dns.HandlerFunc(func(w dns.ResponseWriter, q *dns.Msg) {
					_ = w.WriteMsg(probeReply(q))
				})}
			done := make(chan error, 1)
			go func() { done <- srv.ListenAndServe() }()
			select {
			case err := <-done:
				t.Fatal(err)
			case <-ready:
			}
			defer srv.Shutdown()
			var addr string
			if network == "tcp" {
				addr = "tcp://" + srv.Listener.Addr().String()
			} else {
				addr = srv.PacketConn.LocalAddr().String()
			}
			id := beginDNSProbe()
			defer endDNSProbe(id)
			if got := probeInBatch(id, addr, ""); got < 1 {
				t.Fatalf("local %s server failed: %d", network, got)
			}
		})
	}
}

func testMeasurement(exchange func(*dns.Msg) (*dns.Msg, error)) int {
	samples := make(chan time.Duration, 3)
	measureDNS(context.Background(), exchange, samples)
	close(samples)
	return probeMedian(context.Background(), samples)
}

func TestMeasureDNS(t *testing.T) {
	for valid := 0; valid <= 3; valid++ {
		attempts := 0
		ms := testMeasurement(func(q *dns.Msg) (*dns.Msg, error) {
			if q.Question[0].Name != "example.com." || q.Question[0].Qtype != dns.TypeA {
				t.Fatal("unexpected question")
			}
			attempts++
			r := probeReply(q)
			if attempts > valid {
				r.Id++
			}
			return r, nil
		})
		if attempts != 3 || (ms > 0) != (valid >= 2) {
			t.Fatalf("valid=%d attempts=%d latency=%d", valid, attempts, ms)
		}
	}
	if ms := testMeasurement(func(q *dns.Msg) (*dns.Msg, error) {
		return new(dns.Msg).SetRcode(q, dns.RcodeServerFailure), nil
	}); ms != -1 {
		t.Fatal("SERVFAIL ranked as a successful reply")
	}
}

func TestReplyNameAndClass(t *testing.T) {
	q := new(dns.Msg).SetQuestion("example.com.", dns.TypeA)
	r := probeReply(q)
	r.Question[0].Name = "EXAMPLE.COM."
	if !validProbeReply(q, r) {
		t.Fatal("DNS names are case insensitive")
	}
	r.Answer[0].Header().Name = "alias.example."
	if validProbeReply(q, r) {
		t.Fatal("unrelated address")
	}
	r.Answer = append(r.Answer, &dns.CNAME{
		Hdr:    dns.RR_Header{Name: "example.com.", Rrtype: dns.TypeCNAME, Class: dns.ClassINET},
		Target: "ALIAS.example.",
	})
	if !validProbeReply(q, r) {
		t.Fatal("out-of-order CNAME target")
	}
	r.Answer[0].Header().Class = dns.ClassCHAOS
	if validProbeReply(q, r) {
		t.Fatal("wrong address class")
	}
	r.Answer[1].(*dns.CNAME).Target = "example.com."
	if validProbeReply(q, r) {
		t.Fatal("CNAME loop")
	}
}

func TestCancelPendingAndQueuedProbes(t *testing.T) {
	id := beginDNSProbe()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	addr := "tls://" + listener.Addr().String()
	result := make(chan int, 1)
	go func() { result <- probeInBatch(id, addr, "") }()
	// Stall the handshake until after cancellation.
	conn, err := listener.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	endDNSProbe(id)
	select {
	case ms := <-result:
		if ms != -1 {
			t.Fatal(ms)
		}
	case <-time.After(time.Second):
		t.Fatal("cancel did not release caller")
	}
	if probeInBatch(id, addr, "") != -1 {
		t.Fatal("queued probe ran after cancellation")
	}
}

func TestMedianWithTimeout(t *testing.T) {
	for _, samples := range [][]time.Duration{{85, 5, 20}, {5, 20}, {20, 5, 20}} {
		ch := make(chan time.Duration, 3)
		for _, ms := range samples {
			ch <- ms * time.Millisecond
		}
		close(ch)
		if got := probeMedian(context.Background(), ch); got != 20 {
			t.Fatal(got)
		}
	}
}
