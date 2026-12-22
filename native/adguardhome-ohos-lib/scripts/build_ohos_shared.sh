#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGH_DIR="$ROOT_DIR/third_party/AdGuardHome"
EMBED_DIR="$ROOT_DIR/ohos/embed"
OUT_DIR="$ROOT_DIR/ohos/prebuilt/openharmony-arm64"
APP_ROOT=""
WITH_TUN=false

usage() {
  cat <<'EOF'
Usage:
  ./native/adguardhome-ohos-lib/scripts/build_ohos_shared.sh [--app-root <path> [--with-tun]]

Builds libadguardhome_ohos.so (OpenHarmony arm64, c-shared) from the pinned
AdGuardHome submodule plus the OHOS embedding/export sources in ohos/embed/.
Use --with-tun to also build and package the experimental app tunnel core.

Required toolchain (see TOOLCHAIN.md):
  - PATH must point at the OpenHarmony patched Go (>= go1.24.5, supports
    GOOS=openharmony), e.g. ohos_golang_go.
  - A C cross-compiler for OHOS arm64 (CGO_ENABLED=1).  Either export CC/CXX/AR
    yourself, or set OHOS_NDK to the SDK "native" dir and they are derived as:
      CC  = $OHOS_NDK/llvm/bin/aarch64-unknown-linux-ohos-clang
      CXX = $OHOS_NDK/llvm/bin/aarch64-unknown-linux-ohos-clang++
      AR  = $OHOS_NDK/llvm/bin/llvm-ar
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-root)
      [[ $# -ge 2 ]] || { echo "--app-root requires a value" >&2; exit 1; }
      APP_ROOT="$2"
      shift 2
      ;;
    --with-tun)
      WITH_TUN=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if $WITH_TUN && [[ -z "$APP_ROOT" ]]; then
  echo "[build] --with-tun requires --app-root" >&2
  exit 1
fi

# The AdGuardHome submodule must be checked out.
if [[ ! -f "$AGH_DIR/go.mod" ]]; then
  echo "[build] AdGuardHome submodule not found at $AGH_DIR" >&2
  echo "[build] run: git submodule update --init --recursive" >&2
  exit 1
fi

# The OHOS embedding/export sources live in this repo (outside the submodule)
# so the corresponding source is tracked and the build is reproducible.
for f in dns_probe.go image_filter.go https_paths.go lite_rules.go lite_filter.go lite_reply.go main_ohos_c_shared.go full_tunnel_ohos.go embed_ohos.go reset_dnsforward_ohos.go; do
  [[ -f "$EMBED_DIR/$f" ]] || { echo "[build] missing custom source: $EMBED_DIR/$f" >&2; exit 1; }
done

# Inject the custom sources into the otherwise-pristine submodule, and remove
# them again on exit so the submodule working tree stays clean.
INJECTED_EXPORT="$AGH_DIR/main_ohos_c_shared.go"
INJECTED_TUNNEL="$AGH_DIR/full_tunnel_ohos.go"
INJECTED_EMBED="$AGH_DIR/internal/home/embed_ohos.go"
INJECTED_RESET="$AGH_DIR/internal/dnsforward/reset_ohos.go"
overlay="$(mktemp -d)"
cleanup_injected() { rm -rf -- "$overlay"; rm -f "$INJECTED_EXPORT" "$INJECTED_TUNNEL" "$INJECTED_EMBED" "$INJECTED_RESET"; }
trap cleanup_injected EXIT

# Apply the app's rule order and short DNS log batches without editing the
# pinned submodule. A context mismatch must fail the build.
for file in filtering/filtering querylog/qlog querylog/querylogfile stats/stats dnsforward/dnsforward dnsforward/stats dnsforward/upstreams dnsforward/http; do
  name="${file##*/}"
  if [[ "$file" == dnsforward/stats ]]; then name=dnsforward_stats; fi
  if [[ "$file" == dnsforward/http ]]; then name=dnsforward_http; fi
  tr -d '\r' < "$AGH_DIR/internal/$file.go" > "$overlay/$name.orig"
  tr -d '\r' < "$EMBED_DIR/$name.patch" | patch -s -F0 -o "$overlay/$name.go" "$overlay/$name.orig"
done
# Patch only this build's view of the pinned dependency. Keep the Go module
# cache intact and preserve dnsproxy's domain routing and per-upstream stats.
dnsproxy_dir=$(cd "$AGH_DIR" && go list -find -f '{{.Module.Dir}}' github.com/AdguardTeam/dnsproxy/proxy)
for file in proxy/config proxy/exchange upstream/plain upstream/dot; do
  name="${file/\//_}"
  tr -d '\r' < "$dnsproxy_dir/$file.go" > "$overlay/$name.orig"
  tr -d '\r' < "$EMBED_DIR/$name.patch" | patch -s -F0 -o "$overlay/$name.go" "$overlay/$name.orig"
done
cat > "$overlay/overlay.json" <<EOF
{"Replace":{
  "$dnsproxy_dir/proxy/config.go":"$overlay/proxy_config.go",
  "$dnsproxy_dir/proxy/exchange.go":"$overlay/proxy_exchange.go",
  "$dnsproxy_dir/upstream/plain.go":"$overlay/upstream_plain.go",
  "$dnsproxy_dir/upstream/dot.go":"$overlay/upstream_dot.go",
  "internal/dnsforward/upstreams.go":"$overlay/upstreams.go",
  "internal/dnsforward/http.go":"$overlay/dnsforward_http.go",
  "dns_probe.go":"$EMBED_DIR/dns_probe.go",
  "image_filter.go":"$EMBED_DIR/image_filter.go",
  "https_paths.go":"$EMBED_DIR/https_paths.go",
  "lite_rules.go":"$EMBED_DIR/lite_rules.go",
  "internal/filtering/lite_filter.go":"$EMBED_DIR/lite_filter.go",
  "internal/dnsforward/lite_reply.go":"$EMBED_DIR/lite_reply.go",
  "internal/filtering/filtering.go":"$overlay/filtering.go",
  "internal/stats/stats.go":"$overlay/stats.go",
  "internal/dnsforward/dnsforward.go":"$overlay/dnsforward.go",
  "internal/dnsforward/stats.go":"$overlay/dnsforward_stats.go",
  "internal/querylog/querylogfile.go":"$overlay/querylogfile.go",
  "internal/querylog/qlog.go":"$overlay/qlog.go"
}}
EOF

cp "$EMBED_DIR/main_ohos_c_shared.go" "$INJECTED_EXPORT"
cp "$EMBED_DIR/full_tunnel_ohos.go" "$INJECTED_TUNNEL"
cp "$EMBED_DIR/embed_ohos.go" "$INJECTED_EMBED"
cp "$EMBED_DIR/reset_dnsforward_ohos.go" "$INJECTED_RESET"

# The full-mode web admin (AdGuardHome dashboard) is served from the embedded
# frontend at build/static (//go:embed build in main.go). It is a generated
# artifact; build it once with Node before building the .so:
#   cd "$AGH_DIR/client" && npm ci && npm run build-prod
# If absent, the .so still works for DNS filtering but the web dashboard 404s.
if [[ ! -f "$AGH_DIR/build/static/index.html" ]]; then
  echo "[build] WARNING: $AGH_DIR/build/static/index.html missing" >&2
  echo "[build] WARNING: the AdGuardHome web dashboard will NOT be available." >&2
  echo "[build] WARNING: build it with: (cd $AGH_DIR/client && npm ci && npm run build-prod)" >&2
fi

# Derive the OHOS C cross-compiler from OHOS_NDK when CC is not set explicitly.
if [[ -z "${CC:-}" && -n "${OHOS_NDK:-}" ]]; then
  export CC="$OHOS_NDK/llvm/bin/aarch64-unknown-linux-ohos-clang"
  export CXX="$OHOS_NDK/llvm/bin/aarch64-unknown-linux-ohos-clang++"
  export AR="$OHOS_NDK/llvm/bin/llvm-ar"
fi

mkdir -p "$OUT_DIR"

echo "[build] root    => $AGH_DIR"
echo "[build] embed   => $EMBED_DIR"
echo "[build] CC      => ${CC:-<from environment / go default>}"
echo "[build] output  => $OUT_DIR/libadguardhome_ohos.so"

pushd "$AGH_DIR" >/dev/null
# Set DT_SONAME so the consuming module records a basename (not the absolute
# build path) in DT_NEEDED; the dynamic loader then resolves it from the app's
# packaged lib dir.  Go c-shared uses external linking (cgo), so -extldflags
# reaches the OHOS clang/lld.
GOTOOLCHAIN="${GOTOOLCHAIN:-local}" GOOS="${GOOS:-openharmony}" GOARCH="${GOARCH:-arm64}" CGO_ENABLED="${CGO_ENABLED:-1}" \
  go build -overlay="$overlay/overlay.json" -tags ohos_c_shared -buildmode=c-shared \
    -ldflags "-X github.com/AdguardTeam/AdGuardHome/internal/version.version=v0.107.64 -extldflags=-Wl,-soname,libadguardhome_ohos.so" \
    -o "$OUT_DIR/libadguardhome_ohos.so" .
popd >/dev/null

echo "[ok] generated:"
echo "  - $OUT_DIR/libadguardhome_ohos.so"
echo "  - $OUT_DIR/libadguardhome_ohos.h"

if [[ -n "$APP_ROOT" ]]; then
  install -D -m 0644 "$OUT_DIR/libadguardhome_ohos.so" "$APP_ROOT/entry/src/main/libs/arm64-v8a/libadguardhome_ohos.so"
  install -D -m 0644 "$OUT_DIR/libadguardhome_ohos.h" "$APP_ROOT/entry/src/main/cpp/include/libadguardhome_ohos.h"
  echo "[ok] copied:"
  echo "  - $APP_ROOT/entry/src/main/libs/arm64-v8a/libadguardhome_ohos.so"
  echo "  - $APP_ROOT/entry/src/main/cpp/include/libadguardhome_ohos.h"
fi

if $WITH_TUN; then
  bash "$ROOT_DIR/scripts/build_tun_ohos.sh" "$APP_ROOT"
fi
