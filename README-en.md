# <img src="./images/app_logo.png" alt="" width="40" align="center" /> Qiyun Shield

[简体中文](./README.md) · [Install](#installation-options) · [v0.2.8 invitation test notes](./docs/CHANGELOG-0.2.8.md) · [Privacy policy](./entry/src/main/resources/rawfile/privacy-en.md) · [More apps](#more-apps-by-the-author)

Qiyun Shield is a **network diagnostics and DNS filtering tool for HarmonyOS**. Inspect requests from your device, troubleshoot connectivity, and allow or block domains using rules you choose.

**A fresh installation has no preconfigured ad-blocking rules or active filter subscriptions.** The **Built-in Allow** and **Built-in Block** groups start empty. You can add your own rules to them.

> **Qiyun Shield uses the Lite engine by default to save battery.** The Full engine (AdGuard Home) can drain the battery on some devices.
>
> Stick with Lite for everyday filtering. If you need encrypted DNS (DoH or DoT) or the management dashboard, tap **Lite engine ▾ → Full engine** on Home.

## Get started

### Installation options

1. **AppTest (recommended)** — [Distribution is limited to mainland China](https://developer.huawei.com/consumer/cn/doc/App/agc-help-invite-test-overview-0000002287701773/). Install AppTest from AppGallery, then open the [invitation](https://appgallery.huawei.com/apptest/AVjb9ObxjuW) on your HarmonyOS device to join the test and install Qiyun Shield. You may see only the previous version while an update is under review.
2. **Sideload a HAP** — Download from [GitHub Releases](https://github.com/Tlntin/home-cloud-shield/releases). The v0.2.7 ARM64 package requires HarmonyOS 6.1.0 (API 23) or later. **Sign the HAP before installing it.** Auto-Installer tutorials in Chinese · [PDF guide](https://github.com/Zitann/HarmonyOS-Haps/raw/refs/heads/main/assets/guide.pdf) · [Video](https://www.bilibili.com/video/BV1hkZ7YnEMd/)

   <details>
   <summary><strong>Show sideloading guide (sign and install a HAP)</strong></summary>

   1. Open [GitHub Releases](https://github.com/Tlntin/home-cloud-shield/releases), expand **Assets** for the version you want, and download the file ending in `.hap`.
   2. Open [Auto-Installer](https://github.com/likuai2010/auto-installer/releases/latest) or [HO-Kit](https://sydxky.cn/hokit.php) on your computer and follow the prompts to connect your HarmonyOS device.
   3. Select the downloaded HAP file. If its name ends in `-unsigned.hap`, follow the tool's signing instructions before installing it on the device.

   </details>

3. **Build from source** — Compile the native libraries on Linux (use WSL on Windows), then build and install the app in DevEco Studio.

   <details>
   <summary><strong>Show build instructions for ARM64 devices</strong></summary>

   In Linux or WSL, install Git, Make, patch, and Node.js with npm. Follow steps 1–3 of the [toolchain guide](./native/adguardhome-ohos-lib/TOOLCHAIN.md) to set up an OpenHarmony build of Go 1.24.5 or later and the Linux OHOS NDK. Set `OHOS_NDK` to the SDK's `native` directory.

   ```bash
   git clone --recurse-submodules https://github.com/Tlntin/home-cloud-shield.git
   cd home-cloud-shield
   (cd native/adguardhome-ohos-lib/third_party/AdGuardHome/client && npm ci && npm run build-prod)
   bash native/adguardhome-ohos-lib/scripts/build_ohos_shared.sh --app-root "$PWD" --with-tun
   ```

   For an existing clone, run `git submodule update --init --recursive` from the repository root, then run the last two commands. Skip the npm step if you do not need the Full engine's web dashboard.

   Check that `entry/src/main/libs/arm64-v8a/` contains both `libadguardhome_ohos.so` and `libhevsocks5tun.so`. Open the repository root in DevEco Studio, configure signing, select your device, and run the `entry` module.

   </details>

### Set up filtering

1. **Add rules (optional)** under **Rules → Online subscriptions** and enable the list, or import a file under **Rules → Custom rules**. You can start without rules to see which domains your apps contact.
2. **Choose one mode on Home**
   - **Everyday use** — Keep **VPN Mode**, tap **Start Filter**, and allow the local VPN connection.
   - **Already using another VPN** — Stop filtering in Qiyun Shield if it is running, select **DNS Proxy**, then tap **Start DNS server**. Enter the TCP address shown on Home (for example, `tcp://127.0.0.1:5354`) as the upstream DNS server in your other app.
3. **Check the results.** Open a few apps, then see which requests were allowed or blocked under **Home → Recent DNS Requests**.

**No rules yet?** Note when an ad appears, then export **Recent DNS Requests** from Home. If you enabled Full VPN for selected apps, you can also export **Recent HTTP(S) requests**. Ask an AI tool to analyze requests around that time and suggest AdGuard Home DNS rules. Review the rules, then import a few under **Rules → Custom rules** to test them.

**A page stopped loading?** Rules can block legitimate content. Disable or delete the rules you just imported under **Rules → Custom rules**, then reload the page. Once it works again, describe what broke and use fresh request records to help the AI tool revise the rules. Include relevant debug log excerpts only if needed.

It may take several tries, and some ads cannot be filtered this way. When ads and regular content share a domain or even the same URL, DNS rules alone cannot block just the ads.

> **Privacy** — Uploading logs to a third-party AI service could expose your browsing history. Share only essential excerpts with sensitive details removed, or run an AI model offline on your own device.

## Battery drain or VPN disconnects in the background?

**Qiyun Shield does not automatically upload network request logs or debug logs.** You can report symptoms, your device model, app version, engine, and approximate time without sending logs.

To include diagnostic details, open **Me → Logs & diagnostics → Debug Log → Export Log**. Look for `debug_log_*.txt` in Downloads. **Share only the lines around the incident. Remove domains, IP addresses, account identifiers, and other private details.**

- **Public reports** — Anyone can view posts and attachments on [GitHub Issues](https://github.com/Tlntin/home-cloud-shield/issues). Only post information you want to make public and have permission to share.
- **Private reports** — Email [tlntindeng01@gmail.com](mailto:tlntindeng01@gmail.com). The developer uses emailed logs only to diagnose issues and improve Qiyun Shield and will not publish them. See the [privacy policy](./entry/src/main/resources/rawfile/privacy-en.md) for retention and deletion.

## Responsible use

Only troubleshoot devices and networks you have permission to manage. Inspect only traffic you are authorized to access. Respect others’ privacy and do not unlawfully interfere with third-party services.

You choose which rules to use, where to apply them, and what logs to share. You are responsible for your own actions under applicable law. The developer cannot guarantee that rules will be accurate or effective. This notice does not waive any legal responsibility the developer bears.

## Screenshots

These examples show the app after rules have been added.

**A fresh installation has no preconfigured ad-blocking rules or active filter subscriptions.** The **Built-in Allow** and **Built-in Block** groups start empty. You can add your own rules to them.

| Home | Rules | Me |
| --- | --- | --- |
| ![Home](./images/home.jpg) | ![Rules](./images/configs.jpg) | ![Me](./images/me.jpg) |

## More apps by the author

| [<img src="./images/apps/sonawave.png" width="64" alt="SonaWave" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.sonawave&channelId=SHARE&source=appshare)<br>SonaWave | [<img src="./images/apps/frp.png" width="64" alt="frp Assistant" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare)<br>frp Assistant | [<img src="./images/apps/home-cloud-box.png" width="64" alt="Home Cloud Box" />](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare)<br>Home Cloud Box |
| :---: | :---: | :---: |
| Play music and audiobooks from local storage, a NAS, or the cloud across devices | Start and stop frp tunnels and view live logs on HarmonyOS | Control smart home devices with Home Assistant |
| [Website](https://music.http5.cn/) · [Download](https://music.http5.cn/#download) | [Website](https://frp.http5.cn/) · [Download](https://appgallery.huawei.com/app/detail?id=com.tlntin.frp&channelId=SHARE&source=appshare) | [Website](https://box.http5.cn/) · [Download](https://appgallery.huawei.com/app/detail?id=com.tlntin.homecloudbox&channelId=SHARE&source=appshare) |

## More information

[User guide](./docs/USAGE-en.md) · [Past releases](./docs/) · [Native build instructions](./native/adguardhome-ohos-lib/README.md) · [GPL-3.0-only](./LICENSE) · [Third-party notices](./THIRD_PARTY_NOTICES.md)

Open **Me → About** to read the privacy policy and disclaimer. On wide screens, find both directly on **Me**.
