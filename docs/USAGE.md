# 栖云盾使用指南

[返回首页](../README.md) · [English](./USAGE-en.md)

## 从桌面启停防护

首次使用时，打开栖云盾完成初始设置，在主页选择「VPN 模式」。长按桌面的栖云盾图标，选择「卡片」，选好 1×2 或 2×2 后点「添加至桌面」。

轻触卡片任意位置即可按已保存的引擎和规则启停过滤，包括标题、电源键和统计区。停止时卡片为深灰蓝色，防护中卡片变为亮蓝色，状态旁会亮起绿点。2×2 卡片还会显示拦截和放行次数，后台统计可能稍有延迟。

如需 VPN 授权，请按系统提示确认。如果无法完成授权，请在应用内启动一次过滤。纯 DNS 代理模式仍需在应用内操作。

## 和其他 VPN 一起用

在「主页」停止当前过滤，选择「纯 DNS 代理」并启动 DNS 服务器。在另一个 VPN 或代理应用中，将 DNS 上游设为栖云盾显示的 TCP 地址，例如 `tcp://127.0.0.1:5354`。

默认端口被占用时，栖云盾会尝试下一个端口，请以页面显示为准。Wi-Fi 下跨应用的 UDP 回环可能收不到应答，建议优先使用 TCP。

## 只过滤部分应用

在「VPN 模式」下打开「分应用代理」。选「仅代理」只过滤勾选的应用，选「白名单」让勾选的应用直连。可以粘贴应用市场分享链接或包名。

要批量导入，在电脑上运行 `hdc shell bm dump -a -l`，把输出保存为 UTF-8 编码的 JSON 数组，传到设备后点「选择应用 → 导入清单」。清单只在本地使用，未勾选的新应用不会保存。

## 选择 DNS 服务器

进入「我的 → 防护设置 → DNS 解析」。添加单个自定义地址时可以填写名称。点自定义 DNS 卡片上的编辑图标可改名，保存后立即显示，无需重启过滤。清空名称可恢复「自定义」。

勾选地址后点「一键测速」。每个地址查询 `example.com` 三次，取延迟中位数。未勾选时测试默认地址，分域规则不参与测速。

点「按延迟排序」可手动保存新顺序，也可以开启「测速后自动按延迟排序」。测速失败的地址排在末尾，全部失败时保留原顺序。「本页切换网络时自动重测」是独立开关，仅在此页打开时生效。

轻量引擎按编号依次尝试 IP 地址。完整引擎还支持 DoH 和 DoT。要按编号进行故障切换，在「DNS 高级设置 → 上游模式」选择「按顺序尝试」。上游超时或返回 `SERVFAIL` 时会尝试下一个地址，返回域名不存在（`NXDOMAIN`）时停止查询。

## 规则与订阅

首次安装时，「内置放行」和「内置拦截」两个分组都是空的，在线订阅列表也为空。这里的「内置」指应用提供的分组，规则由你添加。

两种内核共用 AdGuard Home 的 DNS 过滤模块，均支持自定义规则和在线订阅。轻量引擎使用本地缓存，已验证的订阅可离线重新启用。

- **编辑**　在「配置 → 自定义规则」打开文件，可搜索并逐条开关，点「保存规则」生效。停用的行保留为 `! hcs:disabled ` 注释，重复行独立控制。
- **优先级**　内置放行 > 内置拦截 > 导入规则和在线订阅。导入规则中的 `$important` 无法覆盖内置规则。开启「仅代理」下的 DNS 白名单后，普通规则和订阅暂停生效。
- **写法**　支持域名、子域名通配符、正则、hosts、`@@`、`$important`、`$badfilter` 和 `$dnstype`。可在文本编辑中写入 `||example.org^$dnstype=MX|TXT`。`$client` 匹配本地 DNS 转发地址，无法识别应用包名。
- **DNS 重写**　两种内核都支持 `||router.example^$dnsrewrite=192.0.2.53`。CNAME 目标由上游解析。独立的「DNS 重写」设置页需要完整引擎。
- **响应检查**　两种内核都会检查 CNAME、A、AAAA 和 HTTPS 记录中的 IP 提示。已明确放行的查询和本地重写跳过二次过滤。在「主页 → 最近 DNS 请求」可查看或导出命中记录。

## 全量 VPN 与 HTTPS 代理（实验性）

HTTPS 代理会解密符合条件的请求。仅在获授权的设备和应用上调试，避免处理他人的登录、支付等敏感流量。

「完整引擎」决定如何处理 DNS，「全量 VPN」决定哪些流量经过隧道。两种内核都能使用全量 VPN。

在「我的 → 防护设置 → 网络接管」选择 VPN 模式并开启「全量 VPN」，然后在「分应用代理 → 仅代理」勾选应用。只有这些应用的 TCP 和 UDP 流量经过隧道。

- **域名检查**　即使应用缓存了 IP，隧道也会复查 TCP 80 上可识别的 HTTP 域名和 TCP 443 上可见的 TLS 服务器名（SNI），无需安装证书。QUIC、没有可见域名的连接和已透传的流量无法复查。
- **图片规则**　导入文件中的 `$image` 需关闭 DNS 白名单。对 TCP 80 上的明文 HTTP/1 GET 请求，先看 `Sec-Fetch-Dest: image`，缺少该字段时再看响应的 `Content-Type: image/*`。此规则不覆盖仅 DNS 模式、HTTPS、QUIC 或在线订阅，不能与 `$dnstype` 组合。协议升级、头部过长或消息边界无法识别时恢复透传。
- **HTTPS 路径过滤**　[安装证书并开启 HTTPS 代理](./CHANGELOG-0.2.0.md)后，设置对全部勾选的应用生效。代理先检查域名，再匹配图片或路径规则。单独放行路径无法解除域名拦截。

在「主页 → 最近 HTTP(S) 请求」可按网址或规则搜索、筛选并导出所有匹配记录。流量只统计可计量的请求和响应正文，`—` 表示未知，`≥` 表示只统计了已知部分。TLS 握手阶段被拦截的连接只出现在调试日志中。

## 侧载 HAP

- 从 [Releases](https://github.com/Tlntin/home-cloud-shield/releases) 或[第三方应用站](https://sydxky.cn/detail.php?id=575)下载安装包，使用[小白调试助手](https://github.com/likuai2010/auto-installer/releases/latest)（[PDF 教程](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf) · [视频](https://www.bilibili.com/video/BV1hkZ7YnEMd/)）或 [HO-Kit](https://sydxky.cn/hokit.php) 安装。`unsigned.hap` 是未签名包，安装要求见对应版本说明。

## 源码编译

1. 运行 `git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git`。已有仓库可在根目录运行 `git submodule update --init --recursive`。
2. 在 Linux 环境（Windows 下使用 WSL）按[工具链指南](../native/adguardhome-ohos-lib/TOOLCHAIN.md)第 1 至 3 步配置环境。按[首页的源码编译步骤](../README.md#安装方式)先构建可选的网页管理面板，再用 `--with-tun` 编译 ARM64 原生库。
3. 用 DevEco Studio 打开仓库根目录，配置签名，选择目标设备并运行 `entry` 模块。SDK 版本见 [build-profile.json5](../build-profile.json5)。

## 作者的其他应用

[听澜盒](https://music.http5.cn/) · [frp 助手](https://frp.http5.cn/) · [栖云盒](https://box.http5.cn/)
