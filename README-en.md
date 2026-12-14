# home_cloud_shield / Qiyun Shield

[简体中文](./README.md) | [English](./README-en.md)

<p align="center">
	<img src="./images/readme_banner_en.png" alt="Qiyun Shield - HarmonyOS 6.0+ only" width="760" />
</p>

![OpenHarmony](https://img.shields.io/badge/OpenHarmony-App-blue)
![ArkTS](https://img.shields.io/badge/ArkTS-C%2B%2B%20Bridge-6f42c1)
![AdGuardHome](https://img.shields.io/badge/AdGuardHome-v0.107.64-2ea44f)
![Version](https://img.shields.io/badge/Version-v0.2.3-orange)
![License](https://img.shields.io/badge/License-GPL--3.0--only-red)

`home_cloud_shield` is a local DNS filtering app for **HarmonyOS 6.0+**: it intercepts DNS traffic through a **local VPN** or a **pure DNS proxy**, blocks ad and tracking domains with **AdGuard-style rules**, and ships a **dual filtering engine** (lightweight / full AdGuardHome).

Project URL: <https://github.com/Tlntin/home-cloud-shield> | Current version: **v0.2.3** ([Changelog](#changelog))

## Table of Contents

- [Highlights](#highlights)
- [Screenshots](#screenshots)
- [Get and Install](#get-and-install)
- [Changelog](#changelog)
- [Engines and Network Modes](#engines-and-network-modes)
- [Rule Compatibility](#rule-compatibility)
- [Current Limitations](#current-limitations)
- [Disclaimer](#disclaimer)
- [Quick Start and Build](#quick-start-and-build)
- [Open Source and License](#open-source-and-license)
- [Other Apps You May Like](#other-apps-you-may-like)

## Highlights

- **Dual filtering engine**: lightweight (default, low power) / full (embedded AdGuardHome core), switchable from a dropdown on the home page.
- **Dual network mode**: VPN mode (device-wide DNS takeover) / pure DNS proxy mode (no VPN slot used, **coexists with another VPN / proxy app**).
- **Per-app routing** (VPN mode): Bypass skips the selected apps and Only filters just those apps. Paste an AppGallery link or enter a bundle name. Ordinary apps cannot enumerate all installed apps directly. To import a device list, save the output of `hdc shell bm dump -a -l` as a UTF-8 JSON array and open it on the device under **Choose apps → Import list**. Only selected new apps are saved.
- **Recent HTTP(S) requests**: With Full VPN in Only mode, Home counts all retained requests since the last clear. Tap Allowed or Blocked to filter the list, or search by URL or rule. The first page updates automatically at the top. While scrolling or browsing older pages, tap the update notice to see new requests. Each page shows up to 100 entries. Exports include matching requests from all pages and the rules recorded at the time. HTTPS proxying requires a certificate and applies to all selected apps. Traffic includes measured request and response bodies, excluding headers, TLS overhead and opaque connections. `—` means unavailable and `≥` marks a partial total. Sort by time (default), individual size or frequency grouped by method, URL without query parameters, filtering result and matched rule.
- **Works on Wi-Fi too**: Wi-Fi-provided resolvers and common public DNS are captured automatically, with re-adaptation on Wi-Fi ↔ cellular switches (fixed in v0.0.5).
- **Rule management**: import / edit / toggle / export AdGuard-style DNS rules; plus **whole-config JSON import / export** (compatible with the `adguard.json` of the "AdGuard content blocker" app).
- **Both engines** support cached online subscriptions with preview, refresh and validation.
- **Full mode** adds a separate DNS rewrite settings page, advanced DNS settings and the AdGuardHome dashboard.
- **Logs and stats**: SQLite-backed persistent DNS query log; "allowed / blocked" counters accumulate across restarts; tapping a card jumps straight to the matching filtered list; plus domain rankings, debug logs, and a **persistent status-bar notification** (live Blocked / Allowed / Total counts, off by default to save battery).
- **More**: custom upstream DNS (IP presets AliDNS / DNSPod / Baidu / AdGuard, plus DoH / DoT and other encrypted upstreams on the full engine), **automatic upstream that follows the system / router** (VPN mode), background keep-alive (audio / location / data transfer), an immersive blurred title bar, light/dark theme, and instant in-app switching between Simplified Chinese / English / Traditional Chinese.

## Screenshots

| Home | Config | Me | Settings |
| --- | --- | --- | --- |
| ![Home](./images/home.jpg) | ![Config](./images/configs.jpg) | ![Me](./images/me.jpg) | ![Settings](./images/settings.jpg) |

## Get and Install

**Huawei AppGallery invitation tests** (Chinese mainland)

| Version | Invitation link | Test ends (Beijing time) |
| --- | --- | --- |
| v0.2.3 (latest) | [Join the v0.2.3 invitation test](https://appgallery.huawei.com/link/invite-test-wap?taskId=49f4e0cf5e9803374a6bd115ce021c44&invitationCode=56zMSsvLM0t) | March 14, 2027 at 22:15 |
| v0.2.2 | [Join the v0.2.2 invitation test](https://appgallery.huawei.com/link/invite-test-wap?taskId=f5ba2a46f1e65dd92dc31e841e999899&invitationCode=56zMSsvLM0t) | March 14, 2027 at 18:40 |
| v0.2.1 | [Join the v0.2.1 invitation test](https://appgallery.huawei.com/link/invite-test-wap?taskId=21e914eade5d90bd4be876badd8621fb&invitationCode=56zMSsvLM0t) | March 14, 2027 at 14:00 |

If the **latest version** shows **“Task has ended” (任务已结束)** or **“Task has not started” (任务未开始)**, the test may be awaiting approval or its scheduled start. Try again later or use the previous version.

All three versions use the same invitation code. It is valid for **30 days** and expires on **January 13, 2027 at 15:50** Beijing time. If it expires, please [open an issue](https://github.com/Tlntin/home-cloud-shield/issues/new?title=Expired%20invitation%20code) to request a new code.

<details>
<summary>Show the invitation code and how to build a link</summary>

All three links include the invitation code `56zMSsvLM0t`. If prompted, enter this code.

To build a link manually, append `&invitationCode=56zMSsvLM0t` to the [v0.2.3 test URL](https://appgallery.huawei.com/link/invite-test-wap?taskId=49f4e0cf5e9803374a6bd115ce021c44), the [v0.2.2 test URL](https://appgallery.huawei.com/link/invite-test-wap?taskId=f5ba2a46f1e65dd92dc31e841e999899), or the [v0.2.1 test URL](https://appgallery.huawei.com/link/invite-test-wap?taskId=21e914eade5d90bd4be876badd8621fb).

```text
https://appgallery.huawei.com/link/invite-test-wap?taskId=TASK_ID&invitationCode=INVITATION_CODE
```

</details>

Grab a package from **Releases**: <https://github.com/Tlntin/home-cloud-shield/releases>

It is also available from a third-party app site: <https://sydxky.cn/detail.php?id=575>

[Auto-Installer](https://github.com/likuai2010/auto-installer/releases/latest) and [HO-Kit](https://sydxky.cn/hokit.php) are the recommended ways to install Release packages; you can also build the app yourself with **DevEco Studio** (see [Quick Start and Build](#quick-start-and-build)).

<details>
<summary>Auto-Installer tutorials</summary>

Auto-Installer is a free, cross-platform HarmonyOS app deployment and debugging tool, well suited for installing packages downloaded from Releases.

- [Guide document (PDF)](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf)
- [Video tutorial (Bilibili)](https://www.bilibili.com/video/BV1hkZ7YnEMd/)

</details>

<details>
<summary>Release package naming</summary>

- Package names usually reflect the **module name / build artifact type / signing state**.
- A file such as `entry-default-unsigned.hap` is an **unsigned HAP** built from the `entry` module — more suitable for artifact verification or pre-signing checks; whether it installs directly depends on your device environment and signing setup.
- Treat the notes on the Releases page as the source of truth.

</details>

## Changelog

**v0.2.3 fixes connection failures after extended use of Full VPN.** It reduces background CPU activity and improves DNS and IPv6 recovery after network changes. [Full changelog](./docs/CHANGELOG-0.2.3.md)

**v0.2.2 fixes missed blocks in Full VPN.** Even when an app uses a cached IP address, both DNS engines now check hostnames visible in HTTP requests and TLS handshakes. This check requires no certificate. [Full changelog](./docs/CHANGELOG-0.2.2.md)

**v0.2.1 fixes the counts in Recent HTTP(S) requests.** Home now counts all retained requests since the last clear. Filter by result, search by URL or rule, and see which rule matched each new request. [Full changelog](./docs/CHANGELOG-0.2.1.md)

**v0.2.0 introduces an experimental HTTPS proxy.** Block or allow a specific path from Recent HTTP(S) requests on Home while keeping other paths on the same domain available. The lightweight engine adds online subscriptions, regular expressions, and DNS rewrites in rule files. VPN connections are more stable during network switches and tunnel restarts. See the [setup instructions and full changelog](./docs/CHANGELOG-0.2.0.md).

Version **v0.1.4** (2026-11-28) improves custom rule editing and the landscape tablet layout.

- Edit imported rules individually or as text, with live previews and labeled comments.
- On landscape tablets, the system dialog places the editor and live preview side by side, with Save and Update actions in the top right.

Full bilingual changelogs: [v0.2.3](./docs/CHANGELOG-0.2.3.md) | [v0.2.2](./docs/CHANGELOG-0.2.2.md) | [v0.2.1](./docs/CHANGELOG-0.2.1.md) | [v0.2.0](./docs/CHANGELOG-0.2.0.md) | [v0.1.4](./docs/CHANGELOG-0.1.4.md) | [v0.1.3](./docs/CHANGELOG-0.1.3.md) | [v0.1.2](./docs/CHANGELOG-0.1.2.md) | [v0.1.1](./docs/CHANGELOG-0.1.1.md) | [v0.1.0](./docs/CHANGELOG-0.1.0.md) | [v0.0.9](./docs/CHANGELOG-0.0.9.md) | [v0.0.8](./docs/CHANGELOG-0.0.8.md) | [v0.0.7](./docs/CHANGELOG-0.0.7.md) | [v0.0.6](./docs/CHANGELOG-0.0.6.md) | [v0.0.5](./docs/CHANGELOG-0.0.5.md) | [v0.0.4](./docs/CHANGELOG-0.0.4.md) | [v0.0.3 and earlier](./docs/CHANGELOG-0.0.3.md)

## Engines and Network Modes

The home page offers two independent switches: the **filtering engine** (dropdown) and the **network mode** (segmented control).

### Filtering engine

- **Lightweight mode (default)**: native DNS forwarding with the AdGuard rule matcher (`entry/src/main/cpp/vpnclient_bridge.cpp`), prioritizing low power usage and fast response for always-on mobile operation.
- **Full mode (AdGuardHome)**: the ported AdGuardHome filtering core from `native/adguardhome-ohos-lib/` provides DNS rewrite settings, advanced settings, and the dashboard. It uses more resources.

### Network mode

- **VPN mode (default)**: routes device-wide DNS traffic through a local VPN.
- **Pure DNS proxy mode**: runs the filtering engine as a local DNS server (`127.0.0.1`, both TCP and UDP) **without a VPN**, so it **coexists with another VPN / proxy app**. Point your proxy app's DNS upstream at `tcp://127.0.0.1:<port>` to filter while proxying; the port is configurable in Settings (default `5354`) and auto-advances to the next free port when busy.

<details>
<summary>Pure DNS proxy mode: choosing TCP vs UDP</summary>

- Across apps, **UDP loopback** on HarmonyOS is **unreliable**: in testing it works off Wi-Fi, but on Wi-Fi the system binds the app's UDP socket to the Wi-Fi interface so the loopback reply never arrives; **TCP loopback always works**.
- So point the peer proxy (e.g. `mihomo` / `clash-meta`, `sing-box`) at a `tcp://127.0.0.1:<port>` DNS upstream.
- To use `udp://127.0.0.1:<port>`: since v0.0.5 both the lightweight and full engines listen on UDP, but **turn Wi-Fi off (use cellular)**.
- Enabling "Background keep-alive" is also recommended so the proxy keeps running in the background.

</details>

## Rule Compatibility

Open an imported file under custom rules to search and toggle individual lines. Save to apply changes. Disabled entries are preserved as `! hcs:disabled ` comments. Duplicate lines can be toggled independently.

Both engines use the same priority order, **Built-in Allow > Built-in Block > Imported Rules**. Imported `$important` rules cannot override built-in rules. The per-app DNS allowlist still pauses regular rules.

Both engines use the same pinned AdGuard Home DNS filter. Lightweight mode keeps the native forwarder and cache without starting the full service or dashboard. The per-app DNS allowlist suspends subscriptions as well as normal rules.

- Supported DNS syntax includes domains, subdomain wildcards, regular expressions, hosts entries, `@@`, `$important`, `$badfilter` and `$dnstype`. Enter advanced syntax such as `||example.org^$dnstype=MX|TXT` in the text editor.
- Both engines check CNAME targets, A and AAAA addresses, and IP hints in HTTPS records from upstream DNS answers. Explicit exceptions and local rewrites skip the second check. HTTPS traffic remains encrypted. Open Recent DNS requests on the home screen to inspect or export matches.

- Full VPN routes only the apps selected under Per-app routing → Only. Even when an app uses a cached IP, both DNS engines check recognizable HTTP hosts on TCP port 80 and visible TLS server names (SNI) on TCP port 443 against active DNS rules. No certificate is required for this check. It cannot check QUIC, connections without a visible hostname, or traffic already being forwarded transparently.
- With HTTPS proxying enabled, the proxy checks the hostname on each request. A path exception cannot override a blocked domain. Image and path rules still apply after the domain check. Open Recent HTTP(S) requests on Home to see matches. Connections blocked during the TLS handshake appear only in the debug log because there is no HTTP request yet.
- Use `$dnsrewrite` directly in rule files, for example `||router.example^$dnsrewrite=192.0.2.53`. CNAME targets use the configured upstream. The separate DNS rewrite settings page still requires full mode.
- `$client` matches the local DNS relay address. It cannot identify an app by bundle name. DNS queries do not carry resource types.
- Both engines support `$image` in imported files for selected apps with the full VPN tunnel enabled and the DNS allowlist off. For plain HTTP/1 GET requests on TCP port 80, the tunnel checks `Sec-Fetch-Dest: image` or, when that header is absent, the response `Content-Type: image/*`. Other requests to the same domain stay eligible for forwarding.
- This excludes DNS-only mode, HTTPS, QUIC and image rules in online subscriptions. Protocol upgrades, oversized headers and unsupported framing revert to transparent forwarding. Do not combine `$image` with `$dnstype`.
- Both modes support adding and refreshing online subscriptions. Lightweight mode reads enabled local caches and can re-enable a validated list offline. Subscriptions share the imported tier and cannot elevate their rules to the custom tier.

## Current Limitations

- Filtering focuses on **DNS domain filtering**, not a full network proxy stack or firewall.
- The project depends on a local VPN extension and native bridge integration; running on a **physical HarmonyOS 6.0+ device** is recommended, and emulator support has not been verified.
- Full mode (AdGuardHome) is more resource-intensive and still being polished; the default remains the lightweight mode.

<details>
<summary>Good fit / not a good fit</summary>

Good fit for:

- validating local-VPN or pure-DNS-proxy DNS takeover on HarmonyOS
- experimenting with AdGuard-style DNS rule compatibility in a lightweight mobile implementation
- studying the ArkTS ↔ C/C++ ↔ NAPI native bridge, and porting a Go project (AdGuardHome) to OHOS
- organizing GPL source, third-party notices, and an open-source release chain

Not a good fit for:

- expecting a drop-in full AdGuardHome product experience like on desktop or router deployments
- expecting complete support for all AdGuard syntax, cosmetic filtering, script injection, or advanced rule combinations
- needing a mature and stable full proxy, firewall, or enterprise-grade network policy platform

</details>

## Disclaimer

- This app is an on-device **DNS filtering tool**. Online rule subscriptions are provided by third parties and may over- or under-block.
- You decide whether to enable filtering, which rules to use, and which lists to subscribe to. Use the app only on **devices and networks you are authorized to manage** and for lawful purposes.
- The authors provide no warranty and are not liable for any service disruption, data loss, or other damage arising from use of this app.
- This app is open source under `GPL-3.0-only`. **On first launch you must read and accept this disclaimer before using the app**; declining exits the app. You can re-read it anytime via "Me → About → Disclaimer".

## Quick Start and Build

### 1. Fetch the full source tree (with submodules)

```bash
git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git
# If you already cloned without submodules:
git submodule update --init --recursive
```

> The `AdGuardHome` submodule is pinned to `v0.107.64` to stay aligned with the OHOS adaptation scripts in this repository.

### 2. Open and build with DevEco Studio

Open the repository root (workspace root `home_cloud_shield`, main module `entry`):

- Minimum compatible SDK: `HarmonyOS 6.0.0(20)`; target SDK: `HarmonyOS 6.1.0(23)`.
- A DevEco Studio installation with the `HarmonyOS 6.1.0(23)` SDK is recommended for building and debugging, with validation on a physical device.

<details>
<summary>Native library (AdGuardHome OHOS shared library) build</summary>

The relevant scripts are located at:

- `native/adguardhome-ohos-lib/scripts/build_ohos_shared.sh`
- `native/adguardhome-ohos-lib/scripts/update_third_party_adguardhome.sh`

For build details, see [`native/adguardhome-ohos-lib/README.md`](./native/adguardhome-ohos-lib/README.md).

</details>

<details>
<summary>Repository layout</summary>

```text
home_cloud_shield/
├── AppScope/                          # App-level configuration
├── entry/                             # Main OpenHarmony application module
│   ├── src/main/cpp/                  # C/C++ / NAPI native bridge (lightweight engine)
│   ├── src/main/ets/                  # ArkTS pages and abilities
│   └── src/main/resources/            # resources, i18n, rawfiles, etc.
├── native/
│   └── adguardhome-ohos-lib/          # OHOS porting project for AdGuardHome
│       ├── scripts/                   # build and upstream sync scripts
│       └── third_party/AdGuardHome/   # upstream AdGuardHome submodule
├── docs/                              # per-version changelogs
├── LICENSE
├── THIRD_PARTY_NOTICES.md
└── README.md
```

</details>

## Open Source and License

This repository is distributed under `GPL-3.0-only` (it contains a ported and modified variant of `AdGuardHome`, distributed together with the application project). See [`LICENSE`](./LICENSE) and [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md) for details; the in-app "Open Source Licenses" page keeps the matching notices.

## Other Apps You May Like

Other HarmonyOS apps by the same author (tap an icon to open it in AppGallery):

| App | One-liner | Website | Download |
| :---: | --- | :---: | :---: |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.sonawave&channelId=SHARE&source=appshare"><img src="./images/apps/sonawave.png" width="64" alt="SonaWave" /></a><br />**SonaWave** | A SonaWave: a cross-platform multi-source music player for Android, Windows, macOS, Linux, and HarmonyOS — supports Navidrome, Subsonic, Emby, Jellyfin, WebDAV, SMB, Feiniu Music, Baidu Netdisk, Audiobookshelf, Huawei Cloud Space, and local music | [Website](https://music.http5.cn/) | [Download](https://music.http5.cn/#download) |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare"><img src="./images/apps/frp.png" width="64" alt="frp Assistant" /></a><br />**frp Assistant** | An frp tunneling tool for HarmonyOS: import multiple configs, one-tap start/stop, live logs, all data kept local | [Website](https://frp.http5.cn/) | [Download](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare) |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare"><img src="./images/apps/home-cloud-box.png" width="64" alt="Home Cloud Box" /></a><br />**Home Cloud Box** | A Home Assistant management app for HarmonyOS — control your smart home anywhere | [Website](https://box.http5.cn/) | [Download](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare) |
