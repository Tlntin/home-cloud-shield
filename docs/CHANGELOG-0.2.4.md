# 更新日志 / Changelog — v0.2.4

## [0.2.4] - 2026-12-16

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

### 中文

**新增 DNS 一键测速。** 在「我的 → 防护设置 → DNS 解析」勾选服务器，点「一键测速」即可比较响应速度。每个地址会查询三次 `example.com`，结果显示延迟中位数。未勾选时测试默认地址，分域规则会跳过。

- **切网后自动重测。** 可在 DNS 解析页开启，默认关闭。仅在停留于该页时自动重测，点「按延迟排序」才会保存新顺序。完整引擎仍按所选查询策略运行。
- **更方便地选择 DNS。** 普通和加密 DNS 分组显示，支持多选和手动排序。切换到轻量引擎时保留加密 DNS 配置，切回完整引擎后可继续使用。
- **首页和「我的」更易用。** 点击首页统计可查看对应的请求记录。「我的」补充了推荐应用介绍，并提供固定的 AppTest 邀请入口和 [GitHub 反馈入口](https://github.com/Tlntin/home-cloud-shield/issues)。
- 修复从「我的」退出后，应用冷启动仍停留在该页的问题。现在冷启动会直接打开首页。

GitHub 附件为未签名的 ARM64 HAP，安装前请自行签名。

### English

**Compare DNS response times in one tap.** Open Me → Protection → DNS resolution, select servers and run the test. Each server receives three queries for `example.com`. The app displays the median latency. If no servers are selected, it tests the default server. Domain-specific routes are skipped.

- **Retest after a network change.** This option is off by default and works while the DNS screen is open. Tap “Sort by latency” to save the new order. The full engine keeps using your chosen query strategy.
- **Manage DNS servers more easily.** Plain and encrypted DNS servers appear in separate groups. Select multiple servers and reorder them manually. Switching to the lightweight engine preserves encrypted DNS settings for the next time you use the full engine.
- **Find requests and send feedback faster.** Tap a statistic on Home to see matching requests. Me now includes app descriptions, a permanent AppTest link and a shortcut to [GitHub Issues](https://github.com/Tlntin/home-cloud-shield/issues).
- Fixed an issue where closing the app on Me could reopen that tab on a cold start. Cold starts now open Home.

The ARM64 HAP attached to the GitHub release is unsigned. Sign it before installation.

[0.2.4]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.3...v0.2.4
