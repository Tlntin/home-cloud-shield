# 更新日志 / Changelog — v0.2.8

## 0.2.8 · Build 1 · 2026-12-25

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

> 审核期间，AppTest 可能仍显示上一版。请在审核通过后再查看。
>
> AppTest may show the previous version until the update is approved.

### 中文

- 改善移动数据和 Wi-Fi 之间切换时的 DNS 过滤。新网络暂未提供 DNS 地址时，栖云盾会在 60 秒内分阶段复查。收到系统 DNS 更新会提前检查，地址就绪后停止重试。再次切网或停止过滤会取消上一次的复查。
- 修复启动过滤或重建 VPN 期间切网可能漏掉 DNS 变化的问题。重建时如果同一网络的 DNS 地址暂时消失，会沿用刚刚读取的地址。手动指定的上游 DNS 保持不变。

本次优化从构建 1 开始提供。构建 0 仅在首次检查后重试一次。

GitHub 附件为未签名的 ARM64 HAP，适用于 HarmonyOS 6.1.0（API 23）及以上，安装前需自行签名。

### English

- Improved DNS filtering when switching between mobile data and Wi-Fi. If DNS addresses are missing, Home Cloud Shield checks at increasing intervals for up to 60 seconds. It checks sooner when the system reports a DNS update and stops retrying once addresses are available. Switching networks again or stopping filtering cancels pending retries.
- Fixed missed DNS changes during startup and VPN reconnection. If DNS addresses briefly disappear while reconnecting to the same network, the app keeps the addresses it just read. Manually configured upstream DNS servers stay unchanged.

The extended retry window is available starting with build 1. Build 0 retried only once after the initial check.

The unsigned ARM64 HAP on GitHub requires HarmonyOS 6.1.0 (API 23) or later. Sign it before installation.
