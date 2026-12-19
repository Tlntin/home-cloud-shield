#!/usr/bin/env bash
set -euo pipefail

if [[ "$1" == --test-linux ]]; then
  test_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../tests" && pwd)"
else
  app_root="$(cd "$1" && pwd)"
fi
license_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../licenses" && pwd)"
patch_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../ohos/embed" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT

git -c advice.detachedHead=false -c http.version=HTTP/1.1 clone --quiet --branch 2.9.3 --depth 1 \
  --recurse-submodules --shallow-submodules https://github.com/heiher/hev-socks5-tunnel.git "$work/src"
cd "$work/src"
test "$(git rev-parse HEAD)" = b9b9b7b9b0febe32bb5d8cdb9ffa414d94242b75
patch -s -F0 -p1 < "$patch_dir/tun-health.patch"

# Signal readiness after initialization has created the shutdown pipe. This lets
# the VPN stop or reconfigure immediately without racing the worker startup.
sed -i '/^#include "hev-main.h"/a\
static void (*shield_tun_ready)(void);\n\
void shield_tun_set_ready_callback (void (*callback)(void))\n\
{\n\
    shield_tun_ready = callback;\n\
}' src/hev-main.c
sed -i '/^    hev_socks5_tunnel_run ();/i\    if (shield_tun_ready)\n        shield_tun_ready ();' src/hev-main.c
grep -q 'static void (\*shield_tun_ready)' src/hev-main.c

# This library runs in an app process that already has its own descriptor limit.
sed -i 's/^    res = set_limit_nofile (nofile);/    res = nofile > 0 ? set_limit_nofile (nofile) : 0;/' src/hev-main.c

# The upstream CLI normally exits after a run. Here the same process restarts
# lwIP across network changes. Rebuilding its static pools under live PCB lists
# corrupts queued SYN/ACK segments. Initialize once and release half-open and
# TIME_WAIT connections after the session tasks exit, before removing the netif.
sed -i 's/^    lwip_init ();/    static int initialized;\n    if (!initialized) {\n        lwip_init ();\n        initialized = 1;\n    }/' src/hev-main.c
sed -i '/^    tcp_close (tcp);/i\    while (tcp_active_pcbs)\n        tcp_abandon (tcp_active_pcbs, 0);\n    while (tcp_tw_pcbs)\n        tcp_abandon (tcp_tw_pcbs, 0);' src/hev-socks5-tunnel.c
grep -q 'static int initialized;' src/hev-main.c
grep -q 'tcp_abandon (tcp_active_pcbs' src/hev-socks5-tunnel.c

if [[ "$1" == --test-linux ]]; then
  make -j4 static
  mapfile -t archives < <(find . -type f -name '*.a')
  link=(-Wl,--start-group "${archives[@]}" -Wl,--end-group -lm -pthread)
  cc -O2 "$test_dir/tunnel_idle.c" -Wl,--wrap=epoll_wait,--wrap=read "${link[@]}" -o "$work/idle"
  cc -O2 "$test_dir/tunnel_restart.c" "${link[@]}" -o "$work/restart"
  for scenario in idle poll churn eof transient flood; do
    "$work/idle" "$scenario"
  done
  timeout 45 "$work/restart"
  exit 0
fi

llvm="${OHOS_NDK:?Set OHOS_NDK to the OpenHarmony native SDK}/llvm/bin"
cc="$llvm/aarch64-unknown-linux-ohos-clang"
flags="--target=aarch64-linux-ohos --sysroot=$OHOS_NDK/sysroot -fPIC -O2"
make -j4 static CC="$cc" AR="$llvm/llvm-ar" RANLIB="$llvm/llvm-ranlib" CFLAGS="$flags"
mapfile -t libs < <(find . -type f -name '*.a' ! -name libhev-socks5-tunnel.a)
"$cc" $flags -shared -Wl,--no-undefined,-soname,libhevsocks5tun.so -o "$work/libhevsocks5tun.so" \
  -Wl,--whole-archive bin/libhev-socks5-tunnel.a -Wl,--no-whole-archive "${libs[@]}" -lpthread
write_notice() {
  local title="$1" license="$2" source="$3" notice="$4"
  printf '\n%s\n%s\n%s\n\n' "$title" "$license" "$source"
  cat "$notice"
}

{
  write_notice 'hev-socks5-tunnel 2.9.3' MIT https://github.com/heiher/hev-socks5-tunnel License
  write_notice hev-socks5-core MIT https://github.com/heiher/hev-socks5-core src/core/License
  write_notice hev-task-system MIT https://github.com/heiher/hev-task-system third-part/hev-task-system/License
  write_notice lwIP BSD-3-Clause https://github.com/heiher/lwip third-part/lwip/License
  write_notice 'yaml (HEV fork)' MIT https://github.com/heiher/yaml third-part/yaml/License
  write_notice 'LibYAML 0.2.5' MIT https://github.com/yaml/libyaml "$license_dir/libyaml-0.2.5.txt"
} > "$work/licenses.txt"
install -D -m 0644 "$work/libhevsocks5tun.so" "$app_root/entry/src/main/libs/arm64-v8a/libhevsocks5tun.so"
install -D -m 0644 "$work/licenses.txt" "$app_root/entry/src/main/resources/rawfile/hevsocks5tun-licenses.txt"
