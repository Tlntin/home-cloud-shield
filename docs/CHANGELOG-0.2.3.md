# 更新日志 / Changelog — v0.2.3

## [0.2.3] - 2026-12-14

### 中文

**修复长时间开启全量 VPN 后，新请求可能无法连接的问题。** 应用断开后，即使服务器迟迟没有响应，栖云盾也会释放连接。短暂的 DNS 查询结束后，空闲连接会更快回收，减少评论、章节等内容逐渐加载不出来的情况。

- **降低后台开销。** 修复完整模式多次重启后，旧统计任务可能在整点持续占用 CPU 的问题。减少本地连接的保活探测，关闭过滤时释放闲置任务。
- **改善切网后的恢复。** 修复 DNS 正在记录请求时，重建 VPN 可能卡住的问题。切换网络后会复查 DNS 和 IPv6 可用性，减少沿用旧设置导致的连接失败。全量 VPN 在仅支持 IPv4 的网络上会暂停返回 IPv6 地址，恢复双栈后按原设置处理。
- **方便排查加载失败。** HTTPS 请求记录会标出上游错误，调试日志新增隧道线程的 CPU 使用时间。

升级后请重新开启过滤，再刷新之前加载失败的内容。附件是未签名的 ARM64 HAP，安装前请自行签名。

### English

**Fixed an issue that could prevent new connections after Full VPN had been running for a while.** When an app disconnects, the tunnel now releases the connection even if the server stays silent. It also frees idle DNS sessions sooner. These changes help prevent comments, chapters and other content from gradually failing to load.

- **Reduced background activity.** Fixed a Full mode issue where old statistics tasks could keep the CPU busy at the start of an hour after multiple restarts. Local connections now send fewer keepalive probes, and stopping filtering releases idle tasks.
- **Improved recovery after network changes.** Fixed a hang when the VPN restarted while DNS requests were being logged. The app rechecks DNS and IPv6 availability after a switch. On IPv4-only networks, Full VPN temporarily stops returning IPv6 addresses and restores your settings when dual-stack connectivity returns.
- **Made failed requests easier to diagnose.** HTTPS activity now identifies upstream errors. Debug logs include CPU time for the tunnel thread.

After updating, restart filtering and refresh any content that failed to load. The attached ARM64 HAP is unsigned. Sign it before installation.

[0.2.3]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.2...v0.2.3
