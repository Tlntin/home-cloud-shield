# 更新日志 / Changelog — v0.2.7

## [0.2.7] - 2026-12-22

[通过 AppTest 加入邀请测试 / Join the invitation test via AppTest](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)

> 新版审核期间，AppTest 可能只显示旧版。请在审核通过后再查看。
>
> AppTest may show the previous version while the update is under review. Please check again after approval.

### 中文

冬至快乐！愿你碗里有热汤，身边有暖意。感谢大家一直以来的支持和反馈！

- 新增自定义 DNS 名称。在「我的 → 防护设置 → DNS 解析」添加单个地址时可以命名，也可以点卡片上的编辑图标改名。保存后立即显示，无需重启过滤。
- 新增「测速后自动按延迟排序」。开启后，响应快的地址排在前面，测速全部失败时保留原顺序。还可开启「本页切换网络时自动重测」。
- 新增完整引擎的优先级故障切换。在「DNS 高级设置 → 上游模式」选择「按顺序尝试」，首选服务器超时或返回服务器故障时会尝试下一个地址。轻量引擎也能在收到服务器故障应答后切换。
- 优化纯 DNS 代理。按延迟排序后保留原监听端口，轻量代理可直接应用新顺序。切换上游后，旧请求的应答不会写回轻量引擎的缓存。
- 完善本地 JSON 备份。导出和恢复配置时会保留自定义 DNS 名称、已停用的自定义地址、自动排序和切网重测开关。

GitHub 附件为未签名的 ARM64 HAP，适用于 HarmonyOS 6.1.0（API 23）及以上，安装前需自行签名。

### English

Happy Winter Solstice! Wishing you a warm meal and good company. Thank you for your support and feedback.

- Give a custom DNS server a name when adding a single address under **Me → Protection settings → DNS resolution**. Tap the edit icon on its card to rename it. Changes appear immediately without restarting filtering.
- Enable **Automatically sort after testing** to put faster servers first. If all tests fail, the order stays the same. You can also enable automatic retesting when the network changes while this screen is open.
- Full now supports priority failover. Choose **Advanced DNS → Upstream mode → In order** to try the next server after a timeout or a server failure. Lite now also tries the next server on a server failure response.
- Sorting by latency keeps the DNS proxy on its current port. Lite applies the new order without restarting and keeps late replies from the previous server list out of the cache.
- Local JSON backups now preserve custom DNS names, disabled custom servers, and the automatic sorting and retesting settings.

The unsigned ARM64 HAP on GitHub requires HarmonyOS 6.1.0 (API 23) or later. Sign it before installation.

[0.2.7]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.6...v0.2.7
