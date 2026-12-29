# Qiyun Shield user guide

[Back to the README](../README-en.md) · [简体中文](./USAGE.md)

## Control protection from the home screen

Complete setup in the app and select **VPN Mode** on Home. Touch and hold the app icon, open the widget picker and add the 1×2 or 2×2 widget.

Tap anywhere on the widget, including its title, power button or counters, to start or stop filtering with your saved engine and rules. The widget is slate blue when stopped and turns bright blue with a green dot when protection is active. The 2×2 widget also shows blocked and allowed request counts. Background updates can take a moment.

Follow any system prompts for VPN authorization. If authorization fails, start filtering once in the app. Use the app to control DNS Proxy mode.

## Use another VPN

On Home, stop filtering, select **DNS Proxy**, and start the DNS server. In your VPN or proxy app, set the upstream DNS server to the TCP address shown on Home, for example `tcp://127.0.0.1:5354`.

If the default port is busy, Qiyun Shield tries the next port. Use the address shown in the app. Prefer TCP because UDP replies between apps can fail on Wi-Fi.

## Filter specific apps

In **VPN Mode**, open **Per-app routing**. Choose **Only** to filter just the selected apps or **Bypass** to let them connect directly. Add an app using an AppGallery share link or bundle name.

To import a device list, run `hdc shell bm dump -a -l` on your computer. Save the output as a UTF-8 JSON array, transfer it to the device, and open **Choose apps → Import list**. The list stays on the device. Only selected new apps are saved.

## Choose DNS servers

Open **Me → Protection settings → DNS resolution**. When adding one custom server, you can give it a name. Tap the edit icon on its card to rename it. The new name appears immediately after you save, without restarting filtering. Clear the name to restore **Custom**.

Select servers and tap **Test latency**. Each server gets three queries for `example.com`. The app shows the median latency, skips domain-specific routes, and tests the default server if none are selected.

Tap **Sort by latency** to save the order manually, or enable **Automatically sort after testing**. Servers that fail the test move to the end. If all tests fail, the order stays the same. **Retest on network change here** is a separate option that works only while this screen is open.

Lite tries IP addresses in numbered order. Full also supports DoH and DoT. To use priority failover in Full, choose **Advanced DNS → Upstream mode → In order**. A timeout or `SERVFAIL` triggers the next server. An `NXDOMAIN` reply means the domain does not exist and ends the lookup.

## Rules and subscriptions

On a fresh installation, **Built-in Allow**, **Built-in Block**, and the subscription list are empty. The app provides the groups. You add the rules.

Both engines use the AdGuard Home DNS filter and support custom rules and online subscriptions. Lite can re-enable a previously validated list offline using its local cache.

- **Editing** — Open a file under **Rules → Custom rules** to search or toggle individual lines. Save to apply changes. Disabled lines remain as `! hcs:disabled ` comments. Duplicate lines have independent switches.
- **Priority** — Built-in allow rules take precedence over built-in blocks, followed by imported rules and subscriptions. Imported `$important` rules cannot override built-in rules. The DNS allowlist in **Only** mode suspends regular rules and subscriptions.
- **Syntax** — Use domains, subdomain wildcards, regular expressions, hosts entries, `@@`, `$important`, `$badfilter`, and `$dnstype`. Try `||example.org^$dnstype=MX|TXT` in the text editor. The `$client` modifier matches the local relay address and cannot identify an app by bundle name.
- **DNS rewrites** — Both engines accept `||router.example^$dnsrewrite=192.0.2.53` in a rule file. CNAME targets use the configured upstream. The separate DNS rewrite settings page requires Full.
- **Response checks** — Both engines check CNAME targets, A and AAAA addresses, and IP hints in HTTPS records. Explicit exceptions and local rewrites skip the second check. Open **Home → Recent DNS Requests** to inspect or export matches.

## Full VPN and HTTPS proxying (experimental)

The HTTPS proxy decrypts matching requests. Use it only on devices and apps you have permission to inspect. Avoid processing private traffic such as other people’s sign-ins or payments.

The engine controls DNS processing. Full VPN controls which traffic enters the tunnel and works with either engine.

Open **Me → Protection settings → Network routing**, select **VPN Mode**, and enable **Full VPN**. Select apps under **Per-app routing → Only**. Only those apps send TCP and UDP traffic through the tunnel.

- **Hostnames** — Even with cached IP addresses, the tunnel checks recognizable HTTP hosts on TCP port 80 and visible TLS server names (SNI) on TCP port 443 without a certificate. This check skips QUIC, connections without visible hostnames, and traffic already passing through transparently.
- **Images** — Turn off the DNS allowlist to use `$image` in imported files. For plain HTTP/1 GET requests on TCP port 80, the tunnel checks `Sec-Fetch-Dest: image` or, if absent, the response header `Content-Type: image/*`. This excludes DNS-only mode, HTTPS, QUIC, and online subscriptions. Avoid combining `$image` with `$dnstype`. Protocol upgrades, oversized headers, and unsupported framing trigger transparent forwarding.
- **HTTPS paths** — [Install a certificate and enable HTTPS proxying](./CHANGELOG-0.2.0.md) for all selected apps. The proxy checks the domain before applying image or path rules. A path exception cannot override a blocked domain.

Use **Recent HTTP(S) requests** on Home to search by URL or rule, filter results, and export all matching records. Traffic counts only measured request and response bodies. A dash (`—`) means unknown, and `≥` marks a partial total. Connections blocked during the TLS handshake appear only in the debug log.

## Sideload a HAP

- Download a package from [Releases](https://github.com/Tlntin/home-cloud-shield/releases) or the [third-party app site](https://sydxky.cn/detail.php?id=575). Install with [Auto-Installer](https://github.com/likuai2010/auto-installer/releases/latest) ([PDF](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf) · [video](https://www.bilibili.com/video/BV1hkZ7YnEMd/)) or [HO-Kit](https://sydxky.cn/hokit.php). For unsigned HAPs, check the signing requirements on the release page.

## Build from source

1. Run `git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git` or `git submodule update --init --recursive` in an existing clone.
2. On Linux (use WSL on Windows), complete steps 1–3 of the [toolchain guide](../native/adguardhome-ohos-lib/TOOLCHAIN.md). Follow the [README build instructions](../README-en.md#installation-options) to build the optional dashboard first, then compile the ARM64 libraries with `--with-tun`.
3. Open the repository root in DevEco Studio, configure signing, select your device, and run the `entry` module. See [build-profile.json5](../build-profile.json5) for SDK versions.

## Other apps by the author

[SonaWave](https://music.http5.cn/) · [frp Assistant](https://frp.http5.cn/) · [Home Cloud Box](https://box.http5.cn/)
