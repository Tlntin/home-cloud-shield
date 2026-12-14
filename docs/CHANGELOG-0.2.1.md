# 更新日志 / Changelog — v0.2.1

## [0.2.1] - 2026-12-14

### 中文

**修复首页「最近 HTTP(S) 请求」只统计最近 60 条的问题。** 之前即使有过拦截，只要最近 60 条都放行，首页就会显示「已拦截 0」。现在请求数、放行数、拦截数和流量都按上次清理后仍在保留期内的记录统计，首页还会显示最近一次请求的时间。

- **快速查看拦截记录。** 点首页的「已拦截」或「已放行」直接查看对应请求。详情页支持搜索网址和命中规则，导出结果也会保留筛选条件和规则信息。
- **查看每次请求的处理依据。** 新记录显示命中的 HTTPS 路径规则、HTTP 图片规则或「默认放行」。按请求次数排序时，同一网址命中不同规则的记录会分开显示。旧记录会标明当时未保存规则。
- **自动刷新最新请求。** 停留在详情列表第一页顶部时，新请求会自动出现。向下滚动或翻页后，可点更新提示回到最新记录。
- **确认 HTTPS 路径规则是否已加载。** 点「拦截路径」或「放行路径」后，页面会显示 VPN 的加载状态，或提示检查代理范围和规则列表。加载后请重新请求该网址，历史记录保留原来的处理结果。

附件为未签名的 ARM64 HAP，安装前请自行签名。

### English

**Fixed an issue where Recent HTTP(S) requests on Home counted only the latest 60 requests.** If all 60 were allowed, the card showed zero blocks even when earlier requests had been blocked. Request counts and traffic now cover all retained records since the last clear. Home also shows the time of the latest request.

- **Find blocked requests.** Tap Blocked or Allowed on Home to open the corresponding list. Search by URL or matched rule. Exports respect the current filters and include rule information.
- **See why a request was allowed or blocked.** New records show the matching HTTPS path rule, HTTP image rule, or a default allow decision. Sorting by count keeps different rules separate for the same URL. Older records indicate when rule information was unavailable.
- **Follow new requests.** The list updates automatically at the top of the first page. While scrolling or browsing older pages, tap the update notice to return to the latest requests.
- **Check whether the VPN loaded an HTTPS path rule.** After you tap Block path or Allow path, the app shows the loading status or prompts you to check the proxy scope or rule list. Request the URL again after the rule loads. Earlier records keep their original results.

The attached ARM64 HAP is unsigned. Sign it before installation.

[0.2.1]: https://github.com/Tlntin/home-cloud-shield/compare/v0.2.0...v0.2.1
