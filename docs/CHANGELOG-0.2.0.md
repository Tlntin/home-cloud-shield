# 更新日志 / Changelog — v0.2.0

## [0.2.0] - 2026-12-13

### 中文

#### 新增 HTTPS 代理与精确路径过滤（实验性）

**现在可以只拦截某个 HTTPS 路径，保留同一域名下的其他功能。** 例如，拦截 `https://example.com/api/ads` 后，`/api/feed` 和 `/api/ads/extra` 仍可正常访问，除非另有规则命中。

- **从请求记录直接添加规则。** 打开首页「最近 HTTP(S) 请求」，找到目标请求，点「拦截路径」或「放行路径」。也可以在「配置 → 自定义规则」中输入完整 HTTPS 网址。仅修改路径规则时，无需重启 VPN。
- **选择代理范围。** 在「仅代理」中勾选应用，HTTPS 开关对全部勾选的应用生效。可以每行指定一个精确域名，留空则不限制域名。
- **查看请求详情。** 对成功代理的 HTTP/1.1 和 HTTP/2 请求，可查看 GET、POST 等请求方法、域名、路径、处理结果和正文流量。路径匹配和请求日志都省略网址中 `?` 后的查询参数。

**如何开启**

1. 进入「我的 → 防护设置 → 网络接管」，选择 VPN 模式并开启「全量 VPN」。
2. 进入「分应用代理 → 仅代理」，勾选应用，在「代理 HTTPS（实验性）」中导出根证书。
3. 在系统设置中搜索「证书与凭据」，将导出的 PEM 文件安装为 CA 证书。返回栖云盾开启「代理 HTTPS」，使用所选应用后回到首页查看请求。

> HTTPS 代理在本机处理所选应用的加密请求。部分应用不信任用户证书或使用证书固定，开启后可能无法连接。HTTP/3（QUIC）直接转发，无法按路径过滤。

#### 轻量引擎与规则管理

- **轻量引擎支持更多 DNS 规则。** 两种引擎现在共用 AdGuard Home 的 DNS 过滤模块。轻量引擎支持正则表达式、hosts 地址映射和 `$dnsrewrite` 重写，也能用 `$dnstype` 匹配 MX、TXT 等更多查询类型。独立的「DNS 重写」设置页仍需完整引擎。
- **轻量引擎也能使用在线订阅。** 可在「配置 → 在线订阅」添加、刷新和检查规则列表。已验证并缓存的列表可离线重新启用。
- **检查 DNS 应答。** 两种引擎都会检查上游返回的 CNAME 别名、IPv4 和 IPv6 地址，以及 HTTPS 记录中的 IP 提示。可在「最近 DNS 请求」查看拦截结果和命中规则。
- **统一规则优先级。** 内置放行优先于内置拦截，其次是导入规则和订阅。导入规则中的 `$important` 不会覆盖内置规则。
- **逐条管理导入规则。** 可搜索、单独启停、拖动排序或置顶置底。停用的规则保留原文并高亮显示，同一条规则重复出现时也能分别控制。
- **明文 HTTP 图片过滤。** 在「仅代理」下开启全量 VPN 并关闭域名白名单后，两种引擎均可使用导入规则中的 `$image` 过滤明文 HTTP/1 图片请求。这项条件不适用于 HTTPS。

#### VPN 稳定性与后台运行

- **优化代理过程中 VPN 意外断开的问题。** 切换网络或修改分应用设置时，重新创建 VPN 连接并清理旧连接。改进仅 IPv4 网络下的解析，减少切网后请求失败的情况。
- **改进临时故障恢复。** UDP 连接失败后可重新尝试，个别连接出错时隧道仍可继续接收新连接。修复返回前台时旧状态可能覆盖最新 VPN 状态的问题。
- **减少后台开销。** 关闭常驻统计通知后，后台空闲检查间隔可从 3 秒延长至 10 秒。切网时，若手动上游、规则和网络策略不变，完整 DNS 引擎可继续运行。重复访问同一域名时复用 HTTPS 证书，密集请求的日志合并写入。

#### 请求历史与其他改进

- **分应用选择。** 支持导入设备应用清单并搜索、勾选，也可以粘贴应用市场分享链接或填写包名。应用清单仅在本地使用。
- **流量统计与历史分页。** 首页预览最近最多 60 条 HTTP(S) 请求的放行、拦截和流量统计。点开后可按时间、流量或请求次数排序，每页 100 条，可导出保留期内的全部记录。清空请求历史时会同步重置统计，调试日志仍按原保留设置管理。流量为可计量的请求和响应正文大小，不含协议头和 TLS 开销。
- **修复 DNS 历史显示。** 停止 VPN 后，首页仍显示已保存的 DNS 历史计数。「最近 DNS 请求」卡片补齐了图标。
- **完善调试日志。** 导出范围扩展至保留期内的当前和归档日志，并加入 VPN 进程 CPU 耗时和状态检查次数。
- **新增应用推荐。** 在「我的 → 应用推荐」中可查看其他应用并前往应用市场。

附件为 ARM64 未签名 HAP，请自行签名后安装。

### English

#### New HTTPS proxy and exact path filtering (experimental)

**Block a specific HTTPS path while keeping other paths on the same domain available.** For example, blocking `https://example.com/api/ads` leaves `/api/feed` and `/api/ads/extra` accessible unless another rule matches them.

- **Create rules from request history.** Open Recent HTTP(S) requests on Home and tap **Block path** or **Allow path**. You can also enter a full HTTPS URL under Configuration → Custom rules. Changes limited to path rules take effect without restarting the VPN.
- **Choose the scope.** The HTTPS switch applies to all apps selected in Only proxy mode. Enter one exact hostname per line or leave the list blank to include all hostnames.
- **Inspect requests.** For successfully proxied HTTP/1.1 and HTTP/2 requests, view the method, hostname, path, filtering result, and body size. Path matching and request logs omit query parameters.

**How to enable it**

1. Go to Me → Protection settings → Network routing. Select VPN mode and turn on Full VPN.
2. Open Per-app routing → Only proxy, select apps, and export the root certificate under HTTPS proxy (experimental).
3. Install the exported PEM file as a CA certificate in system settings. Return to the app, enable HTTPS proxy, use a selected app, and check its requests on Home.

> The proxy processes encrypted requests locally. Apps that reject user-installed certificates or use certificate pinning may fail to connect. HTTP/3 (QUIC) passes through without path filtering.

#### Lightweight engine and rule management

- **More DNS rule formats.** Both engines now use the AdGuard Home DNS filtering module. The lightweight engine supports regular expressions, hosts mappings, `$dnsrewrite`, and additional `$dnstype` query types such as MX and TXT. The dedicated DNS rewrites page still requires the full engine.
- **Online subscriptions in lightweight mode.** Add, refresh, and check lists under Configuration → Online subscriptions. Previously verified and cached lists can be re-enabled offline.
- **DNS response filtering.** Both engines check CNAME aliases, IPv4 and IPv6 addresses, and IP hints in HTTPS records. The Recent DNS requests list shows the filtering result and matching rule.
- **Consistent rule priority.** Built-in allow rules take precedence over built-in blocks, followed by imported rules and subscriptions. Imported `$important` rules cannot override built-in rules.
- **Individual rule controls.** Search, enable, disable, reorder, or move imported rules to the top or bottom. Disabled entries stay highlighted and retain their text. Duplicate entries can be toggled separately.
- **Plain HTTP image filtering.** In Only proxy mode with Full VPN on and the domain allowlist off, both engines support imported `$image` rules for plain HTTP/1 image requests. This condition does not apply to HTTPS.

#### VPN stability and background activity

- **Improved VPN connection stability.** Network switches and per-app routing changes now create a fresh VPN connection and clean up old connections. Improved DNS handling on IPv4-only networks helps prevent failed requests after switching networks.
- **Recovery from temporary failures.** Failed UDP connections can retry. The tunnel can continue accepting connections after temporary errors. Fixed an issue where stale VPN status could overwrite a fresh update when returning to the app.
- **Less background work.** With persistent statistics notifications off, the interval between idle checks can increase from 3 to 10 seconds. The full DNS engine can keep running across network changes when the manual upstream, rules, and network policy stay the same. The proxy reuses certificates for repeat connections to a host and batches log writes during bursts.

#### Request history and other improvements

- **Per-app selection.** Import a device app list to search and select apps, paste an AppGallery link, or enter a bundle name. Imported lists stay on the device.
- **Traffic and history.** Home previews allowed and blocked counts and traffic for up to 60 recent HTTP(S) requests. Browse 100 records per page, sort by time, traffic, or request count, and export all retained requests. Clearing request history resets these counts and preserves debug logs according to their retention settings. Traffic includes measurable request and response bodies, excluding headers and TLS overhead.
- **DNS history.** Fixed saved DNS counts appearing as zero after stopping the VPN. Added the missing icon to the Recent DNS requests card.
- **Debug logs.** Exports include current and archived logs within the retention period, VPN process CPU time, and status check counts.
- **Recommended apps.** Open Me → Recommended apps to browse other apps and visit their AppGallery pages.

The attached ARM64 HAP is unsigned. Sign it before installation.

[0.2.0]: https://github.com/Tlntin/home-cloud-shield/compare/v0.1.4...v0.2.0
