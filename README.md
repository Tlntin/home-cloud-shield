# <img src="./images/app_logo.png" alt="" width="40" align="center" /> 栖云盾

[English](./README-en.md) · [下载安装](#安装方式) · [v0.2.8 邀请测试更新日志](./docs/CHANGELOG-0.2.8.md) · [隐私政策](./entry/src/main/resources/rawfile/privacy-zhHans.md) · [作者的其他应用](#作者的其他应用)

栖云盾是一款鸿蒙上的**网络调试与 DNS 过滤工具**。你可以查看本机的网络请求，排查连接问题，按自己选择的规则放行或拦截域名。

**首次安装不预置广告拦截规则，也不默认订阅任何规则列表。**「内置放行」和「内置拦截」是两个空分组，供你自行添加规则。

> **为减少耗电，栖云盾默认使用轻量级内核。** 完整版内核（AdGuard Home）目前在部分设备上耗电较高。
>
> 日常过滤建议先用轻量版。如果需要加密 DNS（DoH / DoT）或管理面板，再到「主页」点「轻量引擎 ▾」，切换到「完整引擎」。

## 开始使用

### 安装方式

1. **AppTest 安装（推荐）**　[仅限中国大陆分发](https://developer.huawei.com/consumer/cn/doc/App/agc-help-invite-test-overview-0000002287701773/)。先从应用市场安装 AppTest，再用鸿蒙设备打开[邀请链接](https://appgallery.huawei.com/apptest/AVjb9ObxjuW)，按提示加入测试并安装栖云盾。新版审核期间可能只显示旧版。
2. **侧载 HAP**　从 [GitHub Releases](https://github.com/Tlntin/home-cloud-shield/releases) 下载。v0.2.7 的 ARM64 安装包要求 HarmonyOS 6.1.0（API 23）或更高版本，**安装前需自行签名**。[小白调试助手图文指南（PDF）](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf) · [视频教程](https://www.bilibili.com/video/BV1hkZ7YnEMd/)

   <details>
   <summary><strong>展开侧载步骤（HAP 签名与安装）</strong></summary>

   1. 在 [GitHub Releases](https://github.com/Tlntin/home-cloud-shield/releases) 中展开对应版本的 **Assets**，下载以 `.hap` 结尾的安装包。
   2. 在电脑上打开[小白调试助手](https://github.com/likuai2010/auto-installer/releases/latest)或 [HO-Kit](https://sydxky.cn/hokit.php)，按工具提示连接鸿蒙设备。
   3. 选择下载的 HAP 文件。文件名以 `-unsigned.hap` 结尾时，按工具提示完成签名，再安装到设备。

   </details>

3. **源码编译**　先在 Linux 环境（Windows 下使用 WSL）编译原生库，再用 DevEco Studio 构建并安装应用。

   <details>
   <summary><strong>展开源码编译步骤（ARM64 真机）</strong></summary>

   在 Linux 或 WSL 中准备 Git、Make、patch 和 Node.js（含 npm）。按[工具链指南](./native/adguardhome-ohos-lib/TOOLCHAIN.md)第 1 至 3 步配置支持 OpenHarmony 的 Go（1.24.5 或更高版本）和 Linux 版 OHOS NDK，确保 `OHOS_NDK` 指向 SDK 的 `native` 目录。

   ```bash
   git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git
   cd home-cloud-shield
   (cd native/adguardhome-ohos-lib/third_party/AdGuardHome/client && npm ci && npm run build-prod)
   bash native/adguardhome-ohos-lib/scripts/build_ohos_shared.sh --app-root "$PWD" --with-tun
   ```

   已有源码可在仓库根目录运行 `git submodule update --init --recursive`，然后执行最后两条命令。若无需完整引擎的网页管理面板，可跳过 npm 这一步。

   确认 `entry/src/main/libs/arm64-v8a/` 下已生成 `libadguardhome_ohos.so` 和 `libhevsocks5tun.so`。用 DevEco Studio 打开仓库根目录，配置签名，选择真机并运行 `entry` 模块。

   </details>

### 配置与启动

1. **添加规则（可跳过）**　在「配置 → 在线订阅」添加并启用订阅，或到「配置 → 自定义规则」导入文件。没有规则也可以先查看请求。
2. **在「主页」选择一种启动方式**
   - **日常使用**　保留默认的「VPN 模式」，点「启动过滤」并允许创建本地 VPN。
   - **已在使用其他 VPN**　如果栖云盾正在过滤，先点「停止过滤」。切换到「纯 DNS 代理」，点「启动 DNS 服务器」，将页面显示的 TCP 地址（例如 `tcp://127.0.0.1:5354`）填到另一个应用的 DNS 上游设置里。
3. **查看结果**　打开几个应用，再到「主页 → 最近 DNS 请求」查看放行和拦截记录。

**没有现成的规则？** 记下广告出现的大致时间，从「主页」导出「最近 DNS 请求」。如果已为指定应用开启全量 VPN，也可以导出「最近 HTTP(S) 请求」。让 AI 分析对应时段的请求，生成 AdGuard Home 兼容的 DNS 规则。检查后在「配置 → 自定义规则」导入几条试用。

**导入后网页打不开了？** 规则可能误拦正常内容。先在「配置 → 自定义规则」停用或删除刚导入的规则，再刷新页面。恢复后，可让 AI 根据误拦情况和新导出的请求记录调整规则，必要时补充相关调试日志片段。

可能要试几次，也不一定能成功。有些广告和正常内容共用同一个域名，甚至同一条链接，单靠 DNS 规则无法只拦广告。

> **隐私提示**　上传日志到第三方 AI 服务可能泄露浏览记录。只分享脱敏后的必要片段，或在自己的设备上部署 AI 模型，离线分析日志。

## 耗电异常或后台 VPN 自动断开？

**栖云盾不会主动上传你的网络请求日志或调试日志。** 反馈时可以只说明设备型号、应用版本、所用内核、问题现象和发生时间。

如需协助排查，可到「我的 → 日志与诊断 → 调试日志 → 导出日志」，在下载目录找到 `debug_log_*.txt`。**只截取故障前后的片段，删去域名、IP 地址、账号标识等隐私信息。**

- **公开反馈**　在 [GitHub Issues](https://github.com/Tlntin/home-cloud-shield/issues) 发布的内容和附件任何人都能查看，请只发布你愿意并有权公开的信息。
- **私下反馈**　可发邮件到 [tlntindeng01@gmail.com](mailto:tlntindeng01@gmail.com)。作者仅用邮件日志排查问题和改进栖云盾，不会公开。保存期限和删除方式见[隐私政策](./entry/src/main/resources/rawfile/privacy-zhHans.md)。

## 使用范围与责任

请仅在有权管理的设备和网络上调试，只查看获授权的流量。不得侵犯他人隐私或违法干扰第三方服务。

规则的来源、启用范围和日志分享由你决定。你依法对自己的使用行为负责。开发者不保证规则准确或始终有效，依法应承担的责任不因本声明免除。

## 应用截图

截图展示的是添加规则后的示例配置。

**首次安装不预置广告拦截规则，也不默认订阅任何规则列表。**「内置放行」和「内置拦截」是两个空分组，供你自行添加规则。

| 主页 | 配置 | 我的 |
| --- | --- | --- |
| ![主页](./images/home.jpg) | ![配置](./images/configs.jpg) | ![我的](./images/me.jpg) |

## 作者的其他应用

| [<img src="./images/apps/sonawave.png" width="64" alt="听澜盒" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.sonawave&channelId=SHARE&source=appshare)<br>听澜盒 | [<img src="./images/apps/frp.png" width="64" alt="frp 助手" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare)<br>frp 助手 | [<img src="./images/apps/home-cloud-box.png" width="64" alt="栖云盒" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare)<br>栖云盒 |
| :---: | :---: | :---: |
| 跨平台收听本地、NAS 和网盘里的音乐与有声书 | 在鸿蒙设备上一键启停 frp 隧道，查看实时日志 | 用 Home Assistant 管理家里的智能设备 |
| [官网](https://music.http5.cn/) · [下载](https://music.http5.cn/#download) | [官网](https://frp.http5.cn/) · [下载](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare) | [官网](https://box.http5.cn/) · [下载](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare) |

## 更多信息

[使用指南](./docs/USAGE.md) · [历史更新](./docs/) · [原生库构建](./native/adguardhome-ohos-lib/README.md) · [GPL-3.0-only](./LICENSE) · [第三方声明](./THIRD_PARTY_NOTICES.md)

在「我的 → 关于」可查看隐私政策和免责声明。宽屏布局下，直接在「我的」页面查看。
