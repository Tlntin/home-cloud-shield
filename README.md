# 栖云盾 / home_cloud_shield

[简体中文](./README.md) | [English](./README-en.md)

<p align="center">
	<img src="./images/readme_banner_zh.png" alt="栖云盾 - 仅支持鸿蒙 6.0+" width="760" />
</p>

![OpenHarmony](https://img.shields.io/badge/OpenHarmony-App-blue)
![ArkTS](https://img.shields.io/badge/ArkTS-C%2B%2B%20Bridge-6f42c1)
![AdGuardHome](https://img.shields.io/badge/AdGuardHome-v0.107.64-2ea44f)
![Version](https://img.shields.io/badge/Version-v0.2.3-orange)
![License](https://img.shields.io/badge/License-GPL--3.0--only-red)

`栖云盾` 是一个面向 **HarmonyOS 6.0+** 的本地 DNS 过滤应用：通过**本地 VPN** 或**纯 DNS 代理**接管 DNS 流量，按 **AdGuard 风格规则**拦截广告与跟踪域名，内置**轻量级 / 完整（AdGuardHome）双过滤引擎**。

项目地址：<https://github.com/Tlntin/home-cloud-shield> ｜ 当前版本：**v0.2.3**（[更新日志](#更新日志)）

## 目录

- [核心特性](#核心特性)
- [应用截图](#应用截图)
- [获取与安装](#获取与安装)
- [更新日志](#更新日志)
- [引擎与网络模式](#引擎与网络模式)
- [规则兼容范围](#规则兼容范围)
- [当前限制](#当前限制)
- [免责声明](#免责声明)
- [快速开始与构建](#快速开始与构建)
- [开源与许可证](#开源与许可证)
- [你可能感兴趣的其它 App](#你可能感兴趣的其它-app)

## 核心特性

- **双过滤引擎**：轻量级（默认，低功耗）/ 完整（AdGuardHome 内核），首页下拉一键切换。
- **双网络模式**：VPN 模式（接管全设备 DNS）/ 纯 DNS 代理模式（不占用 VPN，**可与其他 VPN / 代理 App 共存**）。
- **分应用代理**（VPN 模式）：白名单中的应用直连，「仅代理」只过滤勾选的应用。可粘贴应用市场分享链接或包名。普通应用无法直接读取全部已安装应用，可将 `hdc shell bm dump -a -l` 的输出保存成 UTF-8 JSON 数组，传到设备后在「选择应用 → 导入清单」打开。清单仅在本地使用，未勾选的新应用不会保存。
- **最近 HTTP(S) 请求**：在「仅代理」模式开启全量 VPN 后，首页统计上次清理后仍在保留期内的全部请求。点「已放行」或「已拦截」可筛选记录，也可以搜索网址或命中规则。每页最多 100 条，第一页顶部自动刷新。向下滚动或翻页后，可点更新提示查看最新记录。导出包含所有页中符合筛选条件的请求和当时记录的规则。HTTPS 代理需安装证书，作用于全部已勾选应用。流量按可计量的请求和响应正文合计，不含协议头、TLS 开销和透传连接。旧记录或无法确定大小时显示 `—`，总量标 `≥` 表示仅统计了已知部分。默认按时间倒序，可按单次流量排序，或按请求方法、去掉查询参数的网址、处理结果和命中规则分组查看次数及合计流量。
- **Wi-Fi 下同样有效**：自动捕获 Wi-Fi 下发的解析器与常见公共 DNS，Wi-Fi ↔ 蜂窝切换时自动适配（v0.0.5 修复）。
- **规则管理**：导入 / 编辑 / 启停 / 导出 AdGuard 风格 DNS 规则；还支持**整体配置的 JSON 导入 / 导出**（兼容「AdGuard 内容拦截」App 的 `adguard.json`）。
- **两种模式均可使用** 在线订阅，支持本地缓存、查看、刷新和检测。
- **完整模式专属** 独立 DNS 重写设置、DNS 高级设置（拦截方式 / 上游模式 / 缓存 / DNSSEC / 限速）、AdGuardHome 管理面板。
- **日志与统计**：DNS 查询日志基于 SQLite 持久存储，「已放行 / 已拦截」跨重启累计，卡片点击直达对应筛选列表，另有域名排行、调试日志，以及**常驻通知栏**（实时显示已拦截 / 已放行 / 总解析，默认关闭以省电）。
- **其他**：自定义上游 DNS（IP 预设 AliDNS / DNSPod / Baidu / AdGuard，完整引擎还支持 DoH / DoT 等加密上游）、**自动跟随系统 / 路由器上游**（VPN 模式）、后台保活（音频 / 定位 / 数据传输）、沉浸式模糊标题栏、深浅色主题、简中 / English / 繁中三语即时切换。

## 应用截图

| 首页 | 配置页 | 我的 | 设置页 |
| --- | --- | --- | --- |
| ![首页](./images/home.jpg) | ![配置页](./images/configs.jpg) | ![我的](./images/me.jpg) | ![设置页](./images/settings.jpg) |

## 获取与安装

**华为应用市场邀请测试**（中国大陆）

| 版本 | 邀请测试链接 | 测试结束时间（北京时间） |
| --- | --- | --- |
| v0.2.3（最新版） | [加入 v0.2.3 邀请测试](https://appgallery.huawei.com/link/invite-test-wap?taskId=49f4e0cf5e9803374a6bd115ce021c44&invitationCode=56zMSsvLM0t) | 2027 年 3 月 14 日 22:15 |
| v0.2.2 | [加入 v0.2.2 邀请测试](https://appgallery.huawei.com/link/invite-test-wap?taskId=f5ba2a46f1e65dd92dc31e841e999899&invitationCode=56zMSsvLM0t) | 2027 年 3 月 14 日 18:40 |
| v0.2.1 | [加入 v0.2.1 邀请测试](https://appgallery.huawei.com/link/invite-test-wap?taskId=21e914eade5d90bd4be876badd8621fb&invitationCode=56zMSsvLM0t) | 2027 年 3 月 14 日 14:00 |

如果打开**最新版**链接时显示 **「任务已结束」或「任务未开始」**，可能仍在审核中或尚未到开始时间。请稍后再试，也可以先使用上一版。

以上版本共用同一个邀请码，有效期为 **30 天**，将于 **2027 年 1 月 13 日 15:50**（北京时间）到期。如果已过期，请[提交 Issue](https://github.com/Tlntin/home-cloud-shield/issues/new?title=%E9%82%80%E8%AF%B7%E7%A0%81%E5%B7%B2%E8%BF%87%E6%9C%9F) 提醒我们更新邀请码。

<details>
<summary>查看邀请码和链接拼接方式</summary>

上方链接已包含邀请码 `56zMSsvLM0t`。如果页面提示输入邀请码，请复制此码。

手动拼接时，在 [v0.2.3 测试地址](https://appgallery.huawei.com/link/invite-test-wap?taskId=49f4e0cf5e9803374a6bd115ce021c44)、[v0.2.2 测试地址](https://appgallery.huawei.com/link/invite-test-wap?taskId=f5ba2a46f1e65dd92dc31e841e999899) 或 [v0.2.1 测试地址](https://appgallery.huawei.com/link/invite-test-wap?taskId=21e914eade5d90bd4be876badd8621fb)末尾加上 `&invitationCode=56zMSsvLM0t`。

```text
https://appgallery.huawei.com/link/invite-test-wap?taskId=任务ID&invitationCode=邀请码
```

</details>

直接从 **Releases** 获取安装包：<https://github.com/Tlntin/home-cloud-shield/releases>

也可以从第三方应用站获取：<https://sydxky.cn/detail.php?id=575>

推荐使用 [小白调试助手（Auto-Installer）](https://github.com/likuai2010/auto-installer/releases/latest) 或 [HO-Kit](https://sydxky.cn/hokit.php) 安装；也可以用 **DevEco Studio** 自行构建（见[快速开始与构建](#快速开始与构建)）。

<details>
<summary>小白调试助手使用教程</summary>

小白调试助手是一款免费、跨平台的鸿蒙应用开发调试工具，适合直接安装 Releases 中的安装包。

- [下载教程文档（PDF）](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf)
- [视频教程（Bilibili）](https://www.bilibili.com/video/BV1hkZ7YnEMd/)

</details>

<details>
<summary>Release 包命名说明</summary>

- 安装包文件名通常体现 **模块名 / 构建产物类型 / 签名状态**。
- 类似 `entry-default-unsigned.hap` 的文件表示 `entry` 模块的 **未签名 HAP**，更适合用于产物校验或二次签名前检查；能否直接安装取决于设备环境与签名配置。
- 以 Releases 页面的说明为准。

</details>

## 更新日志

**v0.2.3 修复了全量 VPN 长时间运行后新请求可能无法连接的问题。** 减少后台 CPU 占用，改善切换网络后的 DNS 和 IPv6 连接恢复。[完整更新日志](./docs/CHANGELOG-0.2.3.md)

**v0.2.2 修复了全量 VPN 下部分广告请求漏拦的问题。** 即使应用使用缓存的 IP 地址，栖云盾也会用 DNS 规则复查 HTTP 请求和 TLS 握手中可见的域名。无需安装证书。[完整更新日志](./docs/CHANGELOG-0.2.2.md)

**v0.2.1 修复了「最近 HTTP(S) 请求」只统计最近 60 条的问题。** 首页统计上次清理后仍在保留期内的全部请求。点「已拦截」可直接查看拦截记录，还能搜索网址、查看新请求命中的规则。[完整更新日志](./docs/CHANGELOG-0.2.1.md)

**v0.2.0 新增实验性 HTTPS 代理。** 在首页「最近 HTTP(S) 请求」中，可直接拦截或放行指定路径，保留同一域名下的其他功能。轻量引擎新增在线订阅、正则匹配和规则内 DNS 重写。本次更新也改进了 VPN 在切网和隧道重建时的稳定性。详见 [开启步骤与完整更新日志](./docs/CHANGELOG-0.2.0.md)。

**v0.1.4**（2026-11-28）优化了自定义规则编辑和平板横屏布局。

- 导入规则支持逐条可视化编辑、文本编辑和实时预览，注释会单独标记。
- 平板横屏使用系统居中弹窗，左侧编辑、右侧预览，保存和更新操作位于右上角。

完整变更（中英双语）：[v0.2.3](./docs/CHANGELOG-0.2.3.md) ｜ [v0.2.2](./docs/CHANGELOG-0.2.2.md) ｜ [v0.2.1](./docs/CHANGELOG-0.2.1.md) ｜ [v0.2.0](./docs/CHANGELOG-0.2.0.md) ｜ [v0.1.4](./docs/CHANGELOG-0.1.4.md) ｜ [v0.1.3](./docs/CHANGELOG-0.1.3.md) ｜ [v0.1.2](./docs/CHANGELOG-0.1.2.md) ｜ [v0.1.1](./docs/CHANGELOG-0.1.1.md) ｜ [v0.1.0](./docs/CHANGELOG-0.1.0.md) ｜ [v0.0.9](./docs/CHANGELOG-0.0.9.md) ｜ [v0.0.8](./docs/CHANGELOG-0.0.8.md) ｜ [v0.0.7](./docs/CHANGELOG-0.0.7.md) ｜ [v0.0.6](./docs/CHANGELOG-0.0.6.md) ｜ [v0.0.5](./docs/CHANGELOG-0.0.5.md) ｜ [v0.0.4](./docs/CHANGELOG-0.0.4.md) ｜ [v0.0.3 及更早](./docs/CHANGELOG-0.0.3.md)

## 引擎与网络模式

首页提供两个相互独立的开关：**过滤引擎**（下拉）与**网络模式**（分段控件）。

### 过滤引擎

- **轻量级模式（默认）**：原生 DNS 转发与 AdGuard 规则匹配（`entry/src/main/cpp/vpnclient_bridge.cpp`），优先保证常驻运行的功耗与响应速度。
- **完整模式（AdGuardHome）**：接入 `native/adguardhome-ohos-lib/` 移植的 AdGuardHome 过滤内核，提供 DNS 重写设置、高级设置与管理面板。完整模式使用更多资源。

### 网络模式

- **VPN 模式（默认）**：通过本地 VPN 接管全设备 DNS 流量。
- **纯 DNS 代理模式**：**不开启 VPN**，把过滤引擎作为本地 DNS 服务器（`127.0.0.1`，TCP / UDP 均支持）运行，从而**与其他 VPN / 代理 App 共存**。在你的代理软件里把 DNS 上游设为 `tcp://127.0.0.1:<端口>` 即可边代理边过滤；端口可在设置页自定义（默认 `5354`），被占用时自动顺延到下一个空闲端口。

<details>
<summary>纯 DNS 代理模式：TCP / UDP 怎么选</summary>

- 跨 App 的 **UDP 回环**在 HarmonyOS 上**并不可靠**：实测未连 Wi-Fi 时可用，连 Wi-Fi 时系统会把 App 的 UDP socket 绑定到 Wi-Fi 网卡，回环应答收不到；而 **TCP 回环始终可用**。
- 因此建议对端代理（如 `mihomo` / `clash-meta`、`sing-box`）使用 `tcp://127.0.0.1:<端口>` 形式的 DNS 上游。
- 若想用 `udp://127.0.0.1:<端口>`：自 v0.0.5 起轻量级与完整引擎都监听 UDP，但请**断开 Wi-Fi（改用蜂窝网络）**使用。
- 建议同时开启「后台保活」以维持后台运行。

</details>

## 规则兼容范围

在「配置 → 自定义规则」中点开导入的文件，可搜索规则并逐条开关。点击「保存规则」后生效。停用的规则在文本中保留为 `! hcs:disabled ` 注释，重新启用即可恢复原文。同一规则出现多次时，每一行独立开关。

两种引擎的优先级均为 **内置放行 > 内置拦截 > 导入规则**。导入规则中的 `$important` 无法覆盖内置规则。应用分流的域名白名单开启时，普通规则仍暂停生效。

两种引擎共用项目内固定版本的 AdGuard Home DNS 过滤模块。轻量模式继续使用原生转发和缓存，不启动完整服务或管理面板。开启「仅代理」域名白名单时，普通规则和订阅暂停生效。

- 两种内核都会检查上游 DNS 应答中的 CNAME 别名、A 和 AAAA 地址，以及 HTTPS 记录中的 IP 提示。明确放行的原始查询和本地重写跳过二次过滤。此过程不解密 HTTPS。可在「首页 → 最近 DNS 请求」查看响应拦截及命中规则，按需导出排查。

- 开启「全量 VPN（实验）」后，只有「分应用代理 → 仅代理」中勾选的应用会经过隧道。即使应用已缓存 IP，轻量和完整模式也会用当前 DNS 规则复查 TCP 80 上可识别的 HTTP 请求域名和 TCP 443 上可见的 TLS 服务器名称（SNI）。这一步不需要安装证书。没有可见域名的连接、QUIC 和已透传的流量无法用此方式复查。
- 开启 HTTPS 代理时，代理内的每个请求都会先检查域名。域名被拦截时，单独放行路径不会解除拦截。通过域名检查后，仍会应用图片或路径规则。可在「首页 → 最近 HTTP(S) 请求」查看请求和命中规则。仅通过 TLS 握手拦截的连接没有 HTTP 请求，记录在调试日志中。
- 支持域名、子域名通配符、正则表达式、hosts、`@@`、`$important`、`$badfilter` 和 `$dnstype` 等 DNS 规则。高级写法可以在「文本编辑」中输入，例如 `||example.org^$dnstype=MX|TXT`。
- `$dnsrewrite` 可以直接写进规则文件，例如 `||router.example^$dnsrewrite=192.0.2.53`。CNAME 目标通过已有的上游解析。独立的「DNS 重写」设置页仍由完整模式使用。
- `$client` 匹配本地 DNS 转发地址，不代表应用包名。DNS 查询本身不包含资源类型。
- 导入文件中的 `$image` 适用于两种内核。在「仅代理」中选择应用并开启「全量 VPN（实验）」，关闭域名白名单。对 TCP 80 端口的明文 HTTP/1 GET 请求，隧道按 `Sec-Fetch-Dest: image` 或未指定目标时的响应 `Content-Type: image/*` 识别图片。同域名的普通接口不会因此整域被拦截。
- 仅 DNS 模式、HTTPS、QUIC 和在线订阅中的图片条件不在此范围。遇到协议升级、超长头部或无法继续识别的消息边界时，连接恢复透传。图片条件不与 `$dnstype` 组合使用。
- 两种模式均可在「配置 → 在线订阅」添加和刷新列表。轻量模式读取已启用的本地缓存，重新开启已验证的列表可离线生效。订阅与导入文件一起参与低优先级匹配，下载内容不能提升为自定义规则。

## 当前限制

- 过滤能力聚焦 **DNS 域名过滤**，并非完整网络层代理或防火墙。
- 依赖本地 VPN 扩展与原生桥接，推荐在 **HarmonyOS 6.0+ 真机**上运行验证，模拟器支持情况未验证。
- 完整模式（AdGuardHome）相对更耗资源，仍在持续打磨，默认保持轻量级模式。

<details>
<summary>适用 / 暂不适用场景</summary>

适用：

- 验证 HarmonyOS 上本地 VPN / 纯 DNS 代理接管 DNS 的可行性。
- 实验 AdGuard 风格 DNS 规则在移动端轻量实现中的兼容性。
- 研究 ArkTS ↔ C/C++ ↔ NAPI 原生桥接，以及 Go 项目（AdGuardHome）向 OHOS 的移植。
- 整理 GPL 对应源码、第三方声明与开源发布链路。

暂不适用：

- 期望直接等同于桌面 / 路由器环境中的完整 AdGuardHome 成品体验。
- 期望完整支持所有 AdGuard 语法、浏览器元素隐藏、脚本注入或复杂策略组合。
- 需要成熟稳定的全量代理、防火墙或企业级网络策略平台。

</details>

## 免责声明

- 本应用是运行在本机的 **DNS 过滤工具**。在线订阅的规则由第三方提供，可能存在误拦截或漏拦截。
- 是否启用过滤、使用哪些规则、订阅哪些列表，**均由你自行决定并承担相应后果**。请仅在你**有权管理的设备 / 网络**上使用，请勿用于任何非法用途。
- 作者不提供任何担保，且不对因使用本应用造成的服务不可用、数据丢失或其他损失承担责任。
- 本应用基于 `GPL-3.0-only` 开源。**首次启动需阅读并同意本免责声明后方可使用**；如不同意将退出应用。应用内「我的 → 关于 → 免责声明」可随时再次查看。

## 快速开始与构建

### 1. 获取完整源码（含子模块）

```bash
git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git
# 若已普通克隆过：
git submodule update --init --recursive
```

> `AdGuardHome` 子模块固定到 `v0.107.64`，与仓库内的 OHOS 适配脚本保持一致。

### 2. 用 DevEco Studio 打开并构建

打开仓库根目录（根工程 `home_cloud_shield`，主模块 `entry`）：

- 最低兼容 SDK：`HarmonyOS 6.0.0(20)`；目标 SDK：`HarmonyOS 6.1.0(23)`。
- 推荐使用已安装 `HarmonyOS 6.1.0(23)` SDK 的 DevEco Studio 编译调试，并在真机上验证。

<details>
<summary>原生库（AdGuardHome OHOS 共享库）构建</summary>

相关脚本位于：

- `native/adguardhome-ohos-lib/scripts/build_ohos_shared.sh`
- `native/adguardhome-ohos-lib/scripts/update_third_party_adguardhome.sh`

构建细节见 [`native/adguardhome-ohos-lib/README.md`](./native/adguardhome-ohos-lib/README.md)。

</details>

<details>
<summary>仓库结构</summary>

```text
home_cloud_shield/
├── AppScope/                          # 应用级配置
├── entry/                             # OpenHarmony 主应用模块
│   ├── src/main/cpp/                  # C/C++ / NAPI 原生桥接（轻量级引擎）
│   ├── src/main/ets/                  # ArkTS 页面与能力实现
│   └── src/main/resources/            # 资源、多语言、rawfile 等
├── native/
│   └── adguardhome-ohos-lib/          # AdGuardHome 的 OHOS 移植工程
│       ├── scripts/                   # 构建与上游同步脚本
│       └── third_party/AdGuardHome/   # 上游 AdGuardHome 子模块
├── docs/                              # 各版本更新日志
├── LICENSE
├── THIRD_PARTY_NOTICES.md
└── README.md
```

</details>

## 开源与许可证

本仓库按 `GPL-3.0-only` 发布（仓库包含基于 `AdGuardHome` 的移植与修改版本，并与应用工程一起分发）。完整许可证见 [`LICENSE`](./LICENSE) 与 [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md)；应用内「开源授权」页同步保留了相关说明。

## 你可能感兴趣的其它 App

同作者的其它 HarmonyOS 应用（点击图标即可直达应用商店下载）：

| 应用 | 一句话介绍 | 官网 | 下载 |
| :---: | --- | :---: | :---: |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.sonawave&channelId=SHARE&source=appshare"><img src="./images/apps/sonawave.png" width="64" alt="听澜盒" /></a><br />**听澜盒** | 全平台多音源音乐播放器，支持安卓、Windows、MacOS、Linux、鸿蒙，支持接入Navidrome/Subsonic、Emby、Jellyfin、WebDAV、SMB、飞牛音乐、百度网盘、华为云空间、AudioBookShelf及本地音乐 | [官网](https://music.http5.cn/) | [下载](https://music.http5.cn/#download) |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare"><img src="./images/apps/frp.png" width="64" alt="frp 助手" /></a><br />**frp 助手** | 鸿蒙版 frp 内网穿透工具：多配置导入、一键启停、实时日志，数据全部保留在本地 | [官网](https://frp.http5.cn/) | [下载](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare) |
| <a href="https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare"><img src="./images/apps/home-cloud-box.png" width="64" alt="栖云盒" /></a><br />**栖云盒** | 鸿蒙端的 Home Assistant 管理应用，随时随地掌控你的智能家居 | [官网](https://box.http5.cn/) | [下载](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare) |
