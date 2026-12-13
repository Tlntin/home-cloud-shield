# 更新日志 / Changelog — v0.2.0

## [0.2.0] - 2026-12-13

### 中文

- **分应用代理**。可导入设备应用清单并勾选应用，也可以粘贴应用市场链接或填写包名。在「仅代理」模式开启全量 VPN 后，可为所选应用启用实验性 HTTPS 代理。需要安装并信任本地证书，部分应用可能不兼容。
- **请求历史**。首页「最近 HTTP(S) 请求」显示请求方法、放行和拦截次数，以及可统计的请求和响应正文流量。点开卡片可按时间、流量或请求次数排序，每页查看 100 条记录，也能导出保留期内的全部记录。
- **规则管理**。导入的规则可以逐条启停、拖动排序、置顶或置底。轻量引擎增加了对上游 DNS 应答的检查。全量 VPN 支持按规则过滤明文 HTTP 图片请求。
- **后台运行**。关闭常驻统计通知后，VPN 在后台会减少状态检查。切换网络时，如果手动上游、规则和网络策略保持不变，完整引擎可继续运行。重复访问同一域名时可复用 HTTPS 证书。
- **日志与应用推荐**。调试日志支持导出保留期内的历史记录，新增 VPN 进程 CPU 耗时和状态检查次数。「我的」新增「应用推荐」入口。

附件为 ARM64 未签名 HAP，请自行签名后安装。

### English

- **Per-app proxy**. Import a device app list and select apps, paste an AppGallery link, or enter a bundle name. In Only proxy mode, turn on full VPN to enable the experimental HTTPS proxy for the selected apps. It requires a trusted local certificate and may be incompatible with some apps.
- **Request history**. The recent HTTP(S) card shows request methods, allowed and blocked counts, and measurable request and response body sizes. Open the card to sort by time, traffic, or request count, browse 100 records per page, or export the full retained history.
- **Rules**. Toggle individual imported rules, drag to reorder them, or move them to the top or bottom. The lightweight engine now checks upstream DNS responses. Full VPN supports image filtering for plain HTTP requests.
- **Background activity**. The VPN checks status less often in the background when the persistent statistics notification is off. The full DNS engine can stay running across network changes when the manual upstream, rules, and network policy are unchanged. Repeat HTTPS connections to the same host can reuse a certificate.
- **Diagnostics and recommendations**. Debug exports include retained history, VPN process CPU time, and status check counts. Find recommended apps in the Me tab.

The attached ARM64 HAP is unsigned. Sign it before installation.

[0.2.0]: https://github.com/Tlntin/home-cloud-shield/compare/v0.1.4...v0.2.0
