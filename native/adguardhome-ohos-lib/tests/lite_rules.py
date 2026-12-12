"""Compare the lightweight C API and embedded AGH, using loopback DNS only.

Run with the Linux shared library path and optionally a domain rules fixture.
The fixture generates local A and AAAA probes for ||domain^ and @@||domain^.
"""
import ctypes as ct
import json
import socket
import threading
import time
from pathlib import Path
import sys
import tempfile
import struct

lib = ct.CDLL(str(Path(sys.argv[1]).resolve()))


class Decision(ct.Structure):
    _fields_ = [
        ("kind", ct.c_int),
        ("rule", ct.c_void_p),
        ("wire", ct.c_void_p),
        ("size", ct.c_int),
        ("allowed", ct.c_int),
    ]


free = ct.CDLL(None).free
free.argtypes = [ct.c_void_p]
lib.ShieldRulesOpen.argtypes = [ct.c_char_p, ct.c_int, ct.POINTER(ct.c_char_p)]
lib.ShieldRulesOpen.restype = ct.c_size_t
lib.ShieldRulesClose.argtypes = [ct.c_size_t]
lib.ShieldRulesClose.restype = None
lib.ShieldRulesMatch.argtypes = [
    ct.c_size_t,
    ct.c_char_p,
    ct.c_uint16,
    ct.c_char_p,
    ct.c_int,
]
lib.ShieldRulesMatch.restype = Decision
lib.ShieldRulesCheckAnswer.argtypes = [ct.c_size_t, ct.c_char_p, ct.c_int, ct.c_char_p, ct.c_int]
lib.ShieldRulesCheckAnswer.restype = Decision


def query(name, t):
    return (
        bytes.fromhex("010001000001000000000000")
        + b"".join(bytes([len(s)]) + s.encode() for s in name.split("."))
        + struct.pack("!BHH", 0, t, 1)
    )


def decide(h, name, t):
    q = query(name, t)
    a = lib.ShieldRulesMatch(h, name.encode(), t, q, len(q))
    rule = ct.string_at(a.rule).decode() if a.rule else ""
    r = ct.string_at(a.wire, a.size) if a.wire else b""
    free(a.rule)
    free(a.wire)
    return a.kind, rule, r, a.allowed


def match(h, name, t):
    return decide(h, name, t)[:3]


def check_answer(h, packet, wire):
    a = lib.ShieldRulesCheckAnswer(h, packet, len(packet), wire, len(wire))
    rule = ct.string_at(a.rule).decode() if a.rule else ""
    data = ct.string_at(a.wire, a.size) if a.wire else wire
    free(a.rule)
    free(a.wire)
    return a.kind, rule, data


def load(path, allow=0):
    err = ct.c_char_p()
    h = lib.ShieldRulesOpen(bytes(path), allow, ct.byref(err))
    assert h, err.value
    return h


rules = r"""||img.test^$image
||types.test^$dnstype=MX
||rewrite.test^$dnsrewrite=192.0.2.53
/^regex[0-9]+\.test$/
||scope.test^$client=192.0.2.1
||here.test^$client=127.0.0.1
||simple.test^
||*.wild.test^
||addr.test^$dnstype=AAAA
||bad.test^$important
||bad.test^$badfilter
||unknown.test^$bogus
||alias.test^$dnsrewrite=target.test
||gone.test^$dnsrewrite=NXDOMAIN;;
||txt.test^$dnsrewrite=NOERROR;TXT;hello
||cancel.test^
||cancel.test^$badfilter
||zero.test^$dnstype=~A
||target.test^$dnstype=HTTPS
192.0.2.12 hosts.test
||ipv6.test^$dnsrewrite=2001:db8::53
||refused.test^$dnsrewrite=REFUSED;;
||mixed.test^$important,unknown
||invalid.test^$dnstype=UNSUPPORTED
||multi.test^$dnstype=MX|TXT
! hcs:disabled ||disabled.test^

||conflict.test^$important
@@||blocked.test^$important
! hcs:custom
||blocked.test^
||conflict.test^
@@||conflict.test^
"""


def compare(folder, lines, cases):
    p = folder / "filters.txt"
    p.write_text(lines)
    h = load(p)
    config = folder / "agh.yaml"
    config.write_text(
        f"""schema_version: 29
http:
  address: 127.0.0.1:38944
dns:
  bind_hosts: [127.0.0.1]
  port: 38564
  ratelimit: 0
  upstream_dns: ["127.0.0.1:{server.getsockname()[1]}"]
  use_private_ptr_resolvers: false
  cache_size: 0
querylog:
  enabled: false
statistics:
  enabled: false
filters: []
filtering:
  blocking_mode: default
user_rules: {json.dumps(lines.splitlines())}
"""
    )
    err = lib.AdGuardHomeStart(
        bytes(config), bytes(folder), bytes(folder / "agh.log"), 0
    )
    assert not err, err
    try:
        time.sleep(0.15)
        for name, t in cases:
            result, rule, wire, allowed = decide(h, name, t)
            assert result >= 0, (name, t, rule)
            packet = query(name, t)
            client.sendto(packet, ("127.0.0.1", 38564))
            full = client.recv(4096)
            if result == 3:
                assert b"target" in wire
                raw = upstream(wire)
                done = lib.ShieldFinishAlias(
                    packet, len(packet), wire, len(wire), raw, len(raw)
                )
                assert done.kind == 2
                wire = ct.string_at(done.wire, done.size)
                free(done.wire)
            elif result == 0:
                wire = upstream(packet)
                if not allowed:
                    result, rule, wire = check_answer(h, packet, wire)
                    assert result >= 0, (name, t, rule)
            assert signature(wire, t) == signature(full, t), (
                name,
                t,
                result,
                rule,
                wire,
                full,
            )
        print("PASS", len(cases), "lite/full DNS comparisons")
    finally:
        assert not lib.AdGuardHomeStop()
        lib.ShieldRulesClose(h)


def signature(wire, t):
    # Compare rcode, answer count and address/payload, ignoring TTL and flags.
    count = int.from_bytes(wire[6:8], "big")
    tail = {1: 4, 28: 16, 16: 6}.get(t, 0)
    return wire[3] & 15, count, wire[-tail:] if count and tail else b""


def upstream(b):
    end = b.index(b"\0", 12) + 5
    # Realistic upstream responses for the secondary filtering tests.
    if b[12:17] in (b"\x04edge", b"\x04safe") and b[end - 3] in (1, 28):
        target = b"\x08api-test\x07fqnovel\x03com\x00"
        cname = b"\xc0\x0c" + struct.pack("!HHIH", 5, 1, 60, len(target)) + target
        t = b[end - 3]
        ip = bytes([192, 0, 2, 9]) if t == 1 else socket.inet_pton(socket.AF_INET6, "2001:db8::9")
        addr = target + struct.pack("!HHIH", t, 1, 60, len(ip)) + ip
        return b[:2] + bytes.fromhex("81800001000200000000") + b[12:end] + cname + addr
    if b[12:17] in (b"\x04hint", b"\x04v6ip") and b[end - 3] == 65:
        hint = b[12:17] == b"\x04hint"
        ip = bytes([192, 0, 2, 3]) if hint else socket.inet_pton(socket.AF_INET6, "2001:db8::1")
        payload = b"\x00\x01\x00" + struct.pack("!HH", 4 if hint else 6, len(ip)) + ip
        rr = b"\xc0\x0c" + struct.pack("!HHIH", 65, 1, 60, len(payload)) + payload
        return b[:2] + bytes.fromhex("81800001000100000000") + b[12:end] + rr
    ip = {        1: bytes([192, 0, 2, 3]),
        28: bytes.fromhex("20010db8000000000000000000000001"),
    }.get(b[end - 3])
    if not ip:
        return b[:2] + bytes.fromhex("81800001000000000000") + b[12:end]
    return (
        b[:2]
        + bytes.fromhex("81800001000100000000")
        + b[12:end]
        + b"\xc0\x0c"
        + b[end - 4 : end]
        + struct.pack("!IH", 60, len(ip))
        + ip
    )


def fake():
    while True:
        b, addr = server.recvfrom(4096)
        server.sendto(upstream(b), addr)


lib.AdGuardHomeStart.restype = ct.c_char_p
lib.AdGuardHomeStop.restype = ct.c_char_p
lib.ShieldFinishAlias.argtypes = [ct.c_char_p, ct.c_int] * 3
lib.ShieldFinishAlias.restype = Decision
server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
server.bind(("127.0.0.1", 0))
threading.Thread(target=fake, daemon=True).start()
client = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
client.settimeout(2)

names = "img types rewrite regex123 scope here simple wild a.wild addr bad unknown alias gone txt cancel zero target conflict blocked hosts ipv6 refused mixed invalid multi disabled".split()
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    compare(
        p, rules, [(name + ".test", t) for name in names for t in (1, 28, 15, 16, 65)]
    )
    f = p / "filters.txt"
    h = load(f)
    for name, t, kind in [
        ("types", 1, 0),
        ("types", 15, 1),
        ("unknown", 1, 0),
        ("img", 1, 0),
        ("scope", 1, 0),
        ("here", 1, 1),
        ("cancel", 1, 0),
        ("bad", 1, 1),
        ("conflict", 1, 0),
        ("blocked", 1, 1),
        ("alias", 1, 3),
        ("rewrite", 1, 2),
        ("regex123", 1, 1),
        ("addr", 1, 0),
        ("addr", 28, 1),
        ("wild", 1, 0),
        ("a.wild", 1, 1),
        ("target", 65, 1),
        ("mixed", 1, 0),
        ("invalid", 28, 0),
        ("multi", 15, 1),
        ("multi", 16, 1),
        ("multi", 1, 0),
        ("disabled", 1, 0),
    ]:
        assert match(h, name + ".test", t)[0] == kind, (name, t)
    assert match(h, "hosts.test", 1)[2].endswith(bytes([192, 0, 2, 12]))
    assert match(h, "ipv6.test", 28)[2].endswith(
        socket.inet_pton(socket.AF_INET6, "2001:db8::53")
    )
    assert match(h, "refused.test", 1)[2][3] & 15 == 5
    lib.ShieldRulesClose(h)
    (p / "subs").mkdir()
    (p / "subs" / "abc.txt").write_text(
        "! hcs:custom\n||sub.test^\n@@||blocked.test^$important"
    )
    f.write_text("! hcs:subs abc.txt\n" + rules)
    h = load(f)
    assert match(h, "sub.test", 1)[0] == 1
    assert match(h, "blocked.test", 1)[0] == 1
    lib.ShieldRulesClose(h)
    f.write_text("*\n@@|ok.test|")
    h = load(f, 1)
    assert [
        match(h, n, 1)[0] for n in ("ok.test", "a.ok.test", "test", "other.test")
    ] == [0, 1, 1, 1]
    lib.ShieldRulesClose(h)
    print("PASS expected outcomes, subscription priority and app allowlist")
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    cases = [("edge.test", 1), ("safe.test", 1), ("plain.test", 1),
             ("plain.test", 28), ("hint.test", 65), ("v6ip.test", 65)]
    alias_rule = "||*.fqnovel.com^$important"
    ip4 = "||192.0.2.3^"
    ip6 = "||2001:db8::1^"
    for lines, expected in [
        (alias_rule + "\n! hcs:custom\n@@||safe.test^", [1, 0, 0, 0, 0, 0]),
        (ip4, [0, 0, 1, 0, 1, 0]),
        (ip6, [0, 0, 0, 1, 0, 1]),
        (ip4 + "$dnstype=HTTPS", [0, 0, 0, 0, 1, 0]),
        ("! hcs:disabled " + alias_rule, [0] * 6),
    ]:
        compare(p, lines, cases)
        h = load(p / "filters.txt")
        for (name, t), block in zip(cases, expected):
            q = query(name, t)
            answer = upstream(q)
            kind, rule, wire = check_answer(h, q, answer) if not decide(h, name, t)[3] else (0, "", answer)
            assert kind == block, (name, t, lines, kind, rule)
            if block:
                assert rule == lines.splitlines()[0] and wire != answer, (name, rule, lines)
            else:
                assert wire == answer
        q = query("edge.test", 1)
        assert check_answer(h, q, upstream(query("safe.test", 1)))[0] == -1
        assert check_answer(h, q, upstream(q)[:-1])[0] == -1
        lib.ShieldRulesClose(h)
    print("PASS CNAME, A, AAAA, HTTPS hints, exemptions and malformed replies")

if len(sys.argv) > 2:
    with tempfile.TemporaryDirectory() as tmp:
        text = Path(sys.argv[2]).read_text(encoding="utf-8-sig")
        cases = [
            (rule.split("^")[0].lstrip("@|").replace("*", "x"), t)
            for rule in text.splitlines()
            if rule.startswith(("||", "@@||"))
            for t in (1, 28)
        ]
        compare(Path(tmp), text, cases)
