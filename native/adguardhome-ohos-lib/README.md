# adguardhome-ohos-lib

将上游 `AdGuardHome` 适配为 OpenHarmony 可加载的 `.so`，供 ArkTS 通过 C/C++/NAPI bridge 调用。

当前该目录随主仓库一起分发，其中上游 `AdGuardHome` 以 git submodule 方式接入，便于固定版本并避免重复拷贝源码。

## 目录结构

```text
native/adguardhome-ohos-lib/
├── ohos/embed/
├── scripts/
├── tests/
└── third_party/
    └── AdGuardHome/
```

## 当前状态

- `third_party/AdGuardHome/`：以 git submodule 方式接入的上游源码，当前固定为 `v0.107.64`。
- `scripts/build_ohos_shared.sh`：构建 `.so` 并可复制到应用工程。
- `scripts/update_third_party_adguardhome.sh`：切换上游版本。

## TUN 线程诊断和回归测试

更新 `ohos/embed/tun-health.patch` 后需用 `--with-tun` 重新构建 ARM64 库。桥接层读取 `shield_tun_health`，旧版预编译库缺少该接口。

在仓库根目录用 Linux 或 WSL 运行 `bash native/adguardhome-ohos-lib/scripts/build_tun_ohos.sh --test-linux`。脚本下载固定版本源码，应用与正式构建相同的补丁，在临时目录测试空闲等待、轮询连续失败、无数据频繁唤醒、持续 EOF、单次空读后恢复、持续收包时停止和 100 次重启，不覆盖应用内的库。

排查时对照同一隧道两次 `power_sample` 的增量。重建隧道会重置包数、会话和轮询计数。

- `tun_loop=waiting` 说明采样时线程在等待事件。长时间没有包且调度计数不变、线程也没有等待事件时，记录 `stall_suspected`，需结合系统栈确认。
- `tun_backoffs` 持续增加说明在无收发进展时频繁唤醒。`tun_read_errors` 和 `tun_last_errno` 记录读取失败次数和最近一次错误码，空读的错误码为 0。
- `tun_poll_errno` 记录最近一次轮询错误码，忽略信号中断。连续 5 次轮询失败时，调度器直接唤醒停止任务，避免因无法收到停止事件而挂起。
- `tun_sessions` 统计活跃的 TCP 和 UDP 转发会话。`rss_kb` 和 `fd_count` 为扩展进程的常驻内存和打开的文件描述符数，读取失败时为 -1。
- `process_gone` 表示上一次心跳对应的进程已不存在。需结合系统日志区分系统回收、崩溃等原因。

## 轻量模式规则接口

轻量模式在同一个共享库内使用 AdGuard Home 的 DNS 过滤模块。每次加载生成一个独立的规则快照。C++ 持有快照，最后一个使用者退出后释放 Go 句柄。轻量模式不调用完整服务的启动接口。

- `lite_filter.go` 仅初始化规则索引。两个模式都使用 `filtering.patch` 定义的内置放行、内置拦截、导入规则三个优先级。
- `lite_rules.go` 处理快照、订阅缓存及匹配结果。`lite_reply.go` 复用完整模式的 DNS 应答构造和 `filterDNSResponse`。轻量内核缓存经过过滤的结果，热更新时清空缓存，旧快照的请求不能写入新缓存。别名查询仍走轻量代理的上游。
- 应用生成的运行文件首行可包含 `! hcs:subs ` 和空格分隔的缓存文件名，目录固定为 `subs/`。不要将该行写入导出文件。
- 更新本地库和头文件后再构建 HAP。旧版共享库缺少 `ShieldRulesOpen` 等接口。

### 上游 DNS 测速

`dns_probe.go` 使用独立客户端，向同一个上游最多发送三次 `example.com` 的 A 查询，单个地址最多等待 6 秒。至少两次收到有效应答才报告延迟。失败视为最慢的一次，三次测量取中位数。离开页面或切换网络会取消当前批次。已发出的请求可能仍在等待应答，结果会被丢弃。

更新后需要重建 `libadguardhome_ohos.so` 和头文件，确保包含 `ShieldBeginDNSProbe`、`ShieldProbeDNS` 和 `ShieldEndDNSProbe`。测速查询使用批次编号，旧版共享库与新版调用参数不兼容。

在仓库根目录执行以下命令可使用本地 UDP 和 TCP 服务验证查询与应答校验。需要与子模块匹配的 Go 工具链和依赖。

```sh
libdir=native/adguardhome-ohos-lib
work=$(mktemp -d)
cp "$libdir"/third_party/AdGuardHome/go.mod "$libdir"/third_party/AdGuardHome/go.sum "$work/"
cp "$libdir"/ohos/embed/dns_probe.go "$libdir"/tests/dns_probe_test.go "$work/"
(cd "$work" && go test -timeout 35s -v dns_probe.go dns_probe_test.go)
```

### 轻量模式故障切换

轻量模式按列表顺序查询普通 DNS。连接失败、超时、收到 SERVFAIL 或应答头无效时，继续尝试备用地址。NXDOMAIN 和 REFUSED 会直接返回给客户端。调整上游顺序后会清空缓存，按旧顺序发出的请求即使稍后才收到应答，也不会写入新顺序的缓存。

### 完整引擎按顺序尝试

选择「DNS 高级设置 → 上游模式 → 按顺序尝试」后，完整引擎使用 `upstream_mode: sequential`。每次未命中缓存时，先按分域规则选出适用的上游，再按列表顺序查询。连接失败、超时或 SERVFAIL 时尝试下一个地址。NXDOMAIN 是有效应答，会结束查询。

VPN 转发层最多等待 6 秒。顺序模式在 5 秒内发起各次尝试，单次超时配置为 1 秒。有多个候选地址时，普通 DNS 和 DoT 会按剩余地址数分配剩余等待时间。DoT 建连、握手、读写和连接重试共用本次尝试的截止时间。域名引导解析和其他加密协议的重试仍可能耗时较长，网络很慢时可能无法试完所有地址。

构建脚本通过 Go overlay 为固定版本的 AdGuard Home 和 dnsproxy 增加此模式。更新相关补丁后需重新构建并打包 `libadguardhome_ohos.so`。下面的 `dns_relay.py` 使用本地 UDP 和 TCP 服务检查请求顺序、故障切换、DoT 握手超时和分域应答。

### Linux 对照测试

使用单独的测试工作区，按同一份构建脚本生成 Linux 共享库。在仓库根目录执行下列命令。测试工作区的输出目录也叫 `openharmony-arm64`，不能把生成的 Linux 文件装进应用。

```sh
libdir=native/adguardhome-ohos-lib
GOOS=linux GOARCH=amd64 CC=gcc CXX=g++ bash "$libdir/scripts/build_ohos_shared.sh"
lib="$libdir/ohos/prebuilt/openharmony-arm64/libadguardhome_ohos.so"
python3 "$libdir/tests/lite_rules.py" "$lib"
python3 "$libdir/tests/dns_relay.py" "$lib"
```

在 `lite_rules.py` 的库路径后可追加本地规则文件，按每条 `||` 或 `@@||` 规则生成一组 A 和 AAAA 查询。测试只使用本地回环上游，比较响应码、答案数和关键数据。

## 获取源码

若首次拉取主仓库，请一并初始化子模块：

```bash
git submodule update --init --recursive
```

否则 `third_party/AdGuardHome/` 会为空目录，构建与版本切换脚本都无法正常工作。

## 构建

```bash
./scripts/build_ohos_shared.sh --app-root /path/to/home_cloud_shield
```

会尝试输出到：

- `ohos/prebuilt/openharmony-arm64/libadguardhome_ohos.so`
- `ohos/prebuilt/openharmony-arm64/libadguardhome_ohos.h`

并在指定 `--app-root` 时复制到应用工程。

本机(Windows + WSL Ubuntu-20.04)可直接用封装脚本,内置工具链环境变量(GOROOT / OHOS_NDK / GOPROXY,见 TOOLCHAIN.md)并自动 `--app-root` 到本仓库:

```powershell
wsl -d Ubuntu-20.04 -u tlntin -- bash native/adguardhome-ohos-lib/scripts/wsl_build.sh --with-tun
```

`--with-tun` 会用 `OHOS_NDK` 构建固定版本的 [hev-socks5-tunnel 2.9.3](https://github.com/heiher/hev-socks5-tunnel/tree/b9b9b7b9b0febe32bb5d8cdb9ffa414d94242b75)，并将内核和许可证放入应用工程。其他 Linux 环境可给 `build_ohos_shared.sh --app-root` 加上相同参数。打包时检查 HAP 中的 `libs/arm64-v8a/libhevsocks5tun.so`。

## 许可证说明

上游 `AdGuardHome` 采用 `GPL-3.0`。本目录中的移植与修改部分随主仓库一起按 GPL 条件分发。

如以源码包形式重新分发本项目，请确保同时提供子模块内容，或提供可复现的子模块提交与拉取说明。
