# 更新日志 / Changelog — v0.2.6

## [0.2.6] - 2026-12-19

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

> 新版审核期间，AppTest 可能只显示旧版。请在审核通过后再查看。
>
> AppTest may show the previous version while the update is under review. Please check again after approval.

### 中文

- 修复开启「自动启动过滤」后，打开栖云盾有时仍需手动启动过滤的问题。
- 修复全量 VPN 在部分异常情况下持续占用 CPU、增加耗电或停止缓慢的问题。日常使用仍推荐默认的轻量引擎。
- 新增后台 VPN 状态检查。应用在后台运行时，确认 VPN 异常退出后会尝试恢复。手动停止过滤后不会触发自动恢复。
- 改进调试日志，记录应用和系统版本、VPN 状态和资源占用。遇到耗电异常或断开时，可在「我的 → 日志与诊断 → 调试日志」导出日志。分享前请删除敏感信息。
- 新增可离线查看的隐私政策，说明日志如何保存、反馈和删除。首次启动时可查看，也可在「我的 → 关于」中打开。

GitHub 附件为未签名的 ARM64 HAP，适用于 HarmonyOS 6.1.0（API 23）及以上，安装前需自行签名。

### English

- Fixed an issue that sometimes required starting filtering manually after opening the app, even with automatic startup enabled.
- Fixed excessive CPU use, battery drain, and slow shutdown in some Full VPN error conditions. The default Lite engine remains the recommended choice for everyday use.
- Added background VPN checks. While the app is running in the background, it attempts to recover from confirmed unexpected VPN exits. Stopping filtering manually does not trigger recovery.
- Debug logs now include the app and OS versions, VPN status, and resource usage. To investigate battery drain or disconnections, export logs under **Me → Logs & diagnostics → Debug Log**. Remove sensitive details before sharing.
- Added an offline privacy policy covering log retention, feedback, and deletion. Read it on first launch or under **Me → About**.

The unsigned ARM64 HAP on GitHub requires HarmonyOS 6.1.0 (API 23) or later. Sign it before installation.

[0.2.6]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.5...v0.2.6
