# 更新日志 / Changelog — v0.2.5

## [0.2.5] - 2026-12-16

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

> 如果打开 AppTest 后看不到最新版本，说明新版仍在审核中，请耐心等待。
>
> If the latest version isn’t visible in AppTest yet, it’s still under review. Please check back later.

### 中文

- 修复首页「最近 HTTP(S) 请求」和「最近 DNS 请求」已有记录时，已放行、已拦截和流量仍显示为零的问题。现在数据加载后会自动更新。
- 修复「我的 → 防护设置」中「过滤引擎」的图标和标题与其他选项未对齐的问题。

GitHub 附件为未签名的 ARM64 HAP，安装前需自行签名。

### English

- Fixed an issue where Home showed zero allowed requests, blocked requests and traffic even when HTTP(S) and DNS records were available. The numbers now update as records load.
- Fixed the alignment of the Filtering engine icon and label under Me → Protection.

The ARM64 HAP attached to the GitHub release is unsigned. Sign it before installation.

[0.2.5]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.4...v0.2.5
