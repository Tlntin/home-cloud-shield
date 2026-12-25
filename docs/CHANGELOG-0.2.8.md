# 更新日志 / Changelog — v0.2.8

## [0.2.8] - 2026-12-25

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

> 审核期间，AppTest 可能仍显示上一版。请在审核通过后再查看。
>
> AppTest may show the previous version until the update is approved.

### 中文

- 改善移动数据和 Wi-Fi 之间切换时的 DNS 过滤。新网络暂时未提供 DNS 地址时，栖云盾会在 1.5 秒后再检查一次。持续断网时不会反复重试。
- 修复启动过滤或重建 VPN 期间切网可能漏掉 DNS 变化的问题。重建时如果同一网络的 DNS 地址暂时消失，会沿用刚刚读取的地址。手动指定的上游 DNS 保持不变。

GitHub 附件为未签名的 ARM64 HAP，适用于 HarmonyOS 6.1.0（API 23）及以上，安装前需自行签名。

### English

- DNS filtering now handles switches between mobile data and Wi-Fi more reliably. If the new network has yet to provide DNS addresses, Home Cloud Shield checks again after 1.5 seconds. It stops retrying if the device stays offline.
- Fixed missed DNS changes during startup and VPN reconnection. If DNS addresses briefly disappear while reconnecting to the same network, the app keeps the addresses it just read. Manually configured upstream DNS servers stay unchanged.

The unsigned ARM64 HAP on GitHub requires HarmonyOS 6.1.0 (API 23) or later. Sign it before installation.

[0.2.8]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.7...v0.2.8
