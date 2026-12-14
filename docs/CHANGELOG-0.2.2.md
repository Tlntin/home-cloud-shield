# 更新日志 / Changelog — v0.2.2

## [0.2.2] - 2026-12-14

### 中文

**修复全量 VPN 下部分广告请求漏拦的问题。** 应用使用缓存的 IP 地址时，可能不会再次查询 DNS。现在轻量和完整模式都会用当前 DNS 规则复查 HTTP 请求和 TLS 握手中可见的域名，命中拦截规则就会阻止请求。检查握手域名无需安装证书。

- **复查同一连接上的新请求。** 开启 HTTPS 代理后，每个请求都会检查域名，包括复用同一条 HTTP/2 连接的请求。域名被拦截时，单独放行路径不会解除拦截。
- **确认哪些应用受保护。** 全量 VPN 设置现在显示已勾选的应用数量。请在「分应用代理 → 仅代理」中勾选要过滤的应用，其他应用直连。
- **方便排查漏拦。** 调试日志新增实际加载的订阅数量、代理范围和 TLS 握手拦截记录，并区分规则放行和默认放行。

请在规则生效后重新发起请求。此项复查适用于 TCP 80 上可识别的 HTTP 请求和 TCP 443 上可见的域名，不覆盖 QUIC 或无法识别域名的连接。附件为未签名的 ARM64 HAP，安装前请自行签名。

### English

**Fixed an issue where Full VPN missed some ad requests.** An app using a cached IP address may skip the DNS lookup. Both DNS engines now check hostnames visible in HTTP requests and TLS handshakes against active DNS rules. Checking the handshake requires no certificate.

- **Check new requests on existing connections.** With HTTPS proxying enabled, the proxy checks each request, including requests sharing an HTTP/2 connection. A path exception cannot override a blocked domain.
- **Check which apps are covered.** Full VPN settings show the selected app count. Select apps under Per-app routing → Only. Other apps connect directly.
- **Investigate missed blocks.** Debug logs now show the number of subscriptions loaded, the proxy scope and blocked TLS handshakes. They distinguish explicit exceptions from requests allowed by default.

Retry the request after the rules take effect. This check covers recognizable HTTP requests on TCP port 80 and visible hostnames on TCP port 443. It cannot check QUIC or connections with no identifiable hostname. The attached ARM64 HAP is unsigned. Sign it before installation.

[0.2.2]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.1...v0.2.2
