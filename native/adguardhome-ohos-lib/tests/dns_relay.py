"""Run with Python 3 and the path to the Linux build of libadguardhome_ohos.so.

Use the same build_ohos_shared.sh overlays with GOOS=linux GOARCH=amd64 in
a test checkout. Do not pass --app-root. All test DNS traffic stays local.
"""
import ctypes as ct
import http.client
import json
import socket
import struct
import sys
import tempfile
import threading
import time
from pathlib import Path

lib = ct.CDLL(str(Path(sys.argv[1]).resolve()))
lib.AdGuardHomeStart.restype = ct.c_char_p
lib.AdGuardHomeStop.restype = ct.c_char_p
server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
server.bind(("127.0.0.1", 0))


def fake():
    while True:
        b, peer = server.recvfrom(4096)
        end = b.index(b"\0", 12) + 5
        addr = bytes([192, 0, 2, 3]) if b[end - 3] == 1 else bytes(15) + b"\x01"
        server.sendto(
            b[:2]
            + bytes.fromhex("81800001000100000000")
            + b[12:end]
            + b"\xc0\x0c"
            + b[end - 4 : end]
            + struct.pack("!IH", 60, len(addr))
            + addr,
            peer,
        )


threading.Thread(target=fake, daemon=True).start()
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.settimeout(2)


def ask(name, qtype):
    b = (
        bytes.fromhex("010001000001000000000000")
        + b"".join(bytes([len(s)]) + s.encode() for s in name.split("."))
        + struct.pack("!BHH", 0, qtype, 1)
    )
    sock.sendto(b, ("127.0.0.1", 38564))
    a = sock.recv(4096)
    assert a[3] & 15 == 0, (name, a)
    return a[-(4 if qtype == 1 else 16) :] == bytes(4 if qtype == 1 else 16)


rules = r"""@@||a.example.test^$important
||deep.ok.test^$important
||x.test^$important
@@||x.test^
||example.test^$badfilter
@@||query.test^$important
! hcs:custom
||example.test^$important
@@||allowed.example.test^
@@||ok.test^
||query.test^$dnstype=AAAA""".splitlines()
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    for cycle in range(2):
        (p / "agh.yaml").write_text(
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
  enabled: true
  file_enabled: true
  size_memory: 1024
  interval: 24h
statistics:
  enabled: false
filters: []
filtering:
  blocking_mode: default
user_rules: {json.dumps(rules if not cycle else ['||other.test^','! hcs:custom','||x.test^'])}
"""
        )
        def start(web=False):
            return lib.AdGuardHomeStart(
                bytes(p / "agh.yaml"), bytes(p), bytes(p / "agh.log"), int(web)
            )

        # A network rebuild can race another listener. Release its port and
        # retry in the same process and work directory, with no extra Stop.
        with socket.socket() as busy:
            busy.bind(("127.0.0.1", 38564))
            busy.listen()
            for _ in range(2):
                err = start()
                assert err and b"address already in use" in err, err
        if cycle:
            with socket.socket() as busy:
                busy.bind(("127.0.0.1", 38944))
                busy.listen()
                err = start(True)
                assert err and b"starting web dashboard" in err, err
            # Stop before the HTTP goroutine necessarily runs, then rebind.
            for _ in range(3):
                assert not start(True)
                assert not lib.AdGuardHomeStop()
        err = start(bool(cycle))
        assert not err, err
        if cycle:
            web = http.client.HTTPConnection("127.0.0.1", 38944, timeout=2)
            web.request("GET", "/control/status")
            response = web.getresponse()
            assert response.status == 200 and json.loads(response.read())["running"]
            web.close()
        time.sleep(0.12)
        log = p / "data/querylog.json"
        if cycle == 0:
            for t in [1, 28]:
                for host, blocked in [
                    ("a.example.test", True),
                    ("allowed.example.test", False),
                    ("deep.ok.test", False),
                    ("x.test", True),
                    ("query.test", t == 28),
                ]:
                    actual = ask(host, t)
                    assert actual == blocked, (host, t, actual)
            for i in range(100):
                assert ask("a.example.test", 1)
            print("bytes immediately", log.stat().st_size if log.exists() else 0)
            time.sleep(0.8)
            print("lines after 800ms", len(log.read_text().splitlines()))
            assert len(log.read_text().splitlines()) == 110
        else:
            assert not ask("a.example.test", 1)
            assert ask("x.test", 1)
        assert not lib.AdGuardHomeStop()
        print("after stop", len(log.read_text().splitlines()))
        assert len(log.read_text().splitlines()) == 110 + 2 * cycle
print("PASS: custom precedence, log batching and restart")
sock.close()

# Rejected UDP destinations must not exhaust the association.
lib.ShieldTunnelStart.restype = ct.c_char_p
echo = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
echo.bind(("127.0.0.1", 0))
echo.settimeout(2)
with tempfile.TemporaryDirectory() as tmp:
    raw = lib.ShieldTunnelStart(b"", bytes(Path(tmp) / "log"), echo.getsockname()[1], 0)
    port, password = raw.split(b"\n")
    c = socket.create_connection(("127.0.0.1", int(port)), 2)
    c.sendall(b"\x05\x01\x02")
    assert c.recv(2) == b"\x05\x02"
    c.sendall(b"\x01\x06shield" + bytes([len(password)]) + password)
    assert c.recv(2) == b"\x01\0"
    c.sendall(bytes.fromhex("050300017f0000010000"))
    addr = ("127.0.0.1", int.from_bytes(c.recv(10)[8:], "big"))
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.settimeout(2)

    def msg(port):
        return bytes.fromhex("000000017f000001") + struct.pack("!H", port) + b"test"

    for i in range(1, 33):
        u.sendto(msg(i), addr)
    time.sleep(0.05)
    u.sendto(msg(53), addr)
    b, peer = echo.recvfrom(100)
    assert b == b"test"
    echo.sendto(b, peer)
    assert u.recv(100) == msg(53)
    u.close()
    c.close()
    echo.close()
    lib.ShieldTunnelStop()
    # Stop flushes the tail of the 100 ms log batch before returning.
    assert len((Path(tmp) / "log").read_text().splitlines()) == 32
    print("PASS: DNS relay still receives replies after 32 rejected UDP peers")
