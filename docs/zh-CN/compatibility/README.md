# Xray 兼容性与 rain-core 实验室

RainClash 是适用于 Android、Windows、macOS 和 Linux 的免费开源代理客户端。它搭载 rain-core，即具备客户端 Xray 兼容性和可复现互操作测试的 mihomo（Clash Meta）补丁内核。

## RainClash 内部运行什么

应用在固定版本的 mihomo 上应用编号补丁，构建 [rain-core](https://github.com/Hoxiee/rain-core)。内核保留 Clash 规则、代理组、DNS 与 TUN，同时增加 Xray 客户端功能。支持的 Xray JSON 和 sing-box JSON 字段会转换为内核配置；应用不运行这两个引擎，也不保证支持其完整配置语言。

服务器或订阅由你自行提供。RainClash 是客户端，不是订阅服务。[下载应用](https://rainclash.app/zh-CN/download/)后可阅读网站的快速开始。

## 按功能划分的兼容范围

| 功能 | 范围与证据 |
| --- | --- |
| VLESS REALITY 与 Vision | 已记录的在线测试包含 TCP、TLS、REALITY、ML-DSA-65 验证和 Vision。 |
| XHTTP | 自动化实验覆盖 XHTTP 和 TLS 上的 XHTTP；独立服务器测试覆盖 h2 模式、h3、download-settings 和客户端 h2 流控制。 |
| VLESS Mux.Cool 与 XUDP | 内核有真实 Xray 互操作测试。支持 Vision 配合仅 UDP 的 mux，拒绝 Vision 配合 TCP mux。 |
| ECH | 自动化实验包含 VLESS TLS。独立测试覆盖 config 与 DNS query-server；ECH 与 REALITY 同用时不起作用，原版 Xray 也是如此。 |
| finalmask 与分片 | 补丁系列包含 finalmask；独立测试记录了 VLESS 与 Trojan 的 fragment-opts。这不代表每种 finalmask 组合都经过验证。 |
| 其他代理协议 | 在线矩阵包括 VMess WS、Trojan TLS/WS、Shadowsocks 2022，以及针对 Hysteria2、TUIC、AnyTLS 的 sing-box 服务器。 |
| 配置导入 | 节点链接、Xray JSON 和 sing-box JSON 先通过 Dart 导入器，再进入 Core 的解析、应用和监听路径。支持的字段会转换，不支持或不安全的节点可能被跳过并报告。 |

## 实验室验证什么

[实验室源码与说明](https://github.com/Hoxiee/RainClash/tree/dev/tool/rain_lab)会生成临时密钥、证书和服务器配置，启动原版服务器，通过 RainClash 的 Dart 导入器转换测试语料，再经由内核 mixed 监听器传输数据。

在线用例必须同时满足以下条件才算通过：

1. TCP 返回 HTTP 200 和预期的 RAIN-ORIGIN-OK 响应体。
2. UDP 返回预期的 UDP-ECHO 数据报内容。

每个在线节点还有负向对照：仅将所选节点的服务器改为关闭的本地端口后，TCP 和 UDP 都必须失败。运行器要求精确的响应内容、成功的测试退出状态和最新的导入结果。

我们使用原版服务器验证兼容性声明，并公开结果与限制。对实验室本身的审计发现了应用中的真实错误：从 sing-box JSON 导入的 AnyTLS 可能让 UDP 直连，而 TCP 使用代理。导入器现已保留 UDP 支持。

[2026 年 12 月 5 日的记录](https://github.com/Hoxiee/RainClash/blob/dev/tool/rain_lab/RESULTS.md)中的 26 个在线用例、26 个阻断对照、五项链接拒绝断言和三项导入节点数量检查全部通过。审计还更正了 12 月 1 日报告中的四个多节点测试项：旧程序实际测试的是首个节点，而非指定节点。

矩阵仅验证本地回环上的短数据交换，不证明 TUN、DNS、证书验证（大多数 TLS 场景允许自签名证书）、持续吞吐量或实际发送 ECH。外部服务器审计属于历史观察，其临时配置不包含在自动化套件中。

## TLS 指纹与版本

随附的 rain-core 基于 mihomo v1.19.34，固定使用 metacubex/utls v1.9.0-alpha.1。下表是通过 `client-fingerprint` 选择的 TLS ClientHello 模板，不是 HTTP User-Agent，也不是已安装浏览器的版本。

| 配置名称 | ClientHello 模板 |
| --- | --- |
| `chrome` / `chrome155` | Chrome 155 |
| `firefox` / `firefox160` | Firefox 160 |
| `firefox156` | Firefox 156 |
| `chrome133` | Chrome 133 |
| `firefox148` | Firefox 148 |
| `chrome120` / `firefox120` | Chrome 120 / Firefox 120 |
| `safari` | Safari 26.3 |
| `safari16` | Safari 16.0 |
| `ios` | iOS 14 |
| `android` | Android 11 OkHttp |
| `edge` | Edge 85 |
| `360` / `qq` | 360 7.5 / QQ 11.1 |

本补丁系列中的 `firefox156` 与 `firefox160` 使用相同的 ClientHello 结构。支持 `hellochrome_155`、`hellofirefox_160` 及其 `_auto` 等 Xray 名称。`random` 在每个 Core 进程中选择一次 Chrome、Safari 或 Firefox；`randomized` 生成没有固定浏览器版本的模板。REALITY 可以根据 ML-KEM 策略调整 key share。这些名称不保证固定 JA3/JA4 值，也不代表与浏览器行为完全相同。

来源：[浏览器默认值补丁](https://github.com/Hoxiee/rain-core/blob/main/patches/xray/0044-default-browser-fingerprints.patch)、[Firefox 模板](https://github.com/Hoxiee/rain-core/blob/main/patches/xray/0043-tls-firefox160.patch)和[固定版本 uTLS 的配置映射](https://github.com/MetaCubeX/utls/blob/v1.9.0-alpha.1/u_common.go)。

## 导入安全与限制

拒绝的情况包括错误 REALITY 密钥、未启用 REALITY 安全模式却携带其参数、不支持的 QUIC/KCP 链接传输，以及错误 ECH 值。导入器报告跳过的节点和安全损失，不会悄悄把不安全的 REALITY 链接降级为普通 TLS。

- 导入成功证明转换可用；真实服务器测试证明被测传输能传递数据。
- Linux 内核实验不能证明 Android VPN 生命周期、桌面打包或每个平台的网络行为。
- XHTTP 客户端与服务器的模式需要匹配。某些不匹配在原版 Xray 中也会失败。
- Xray 的服务器角色、完整路由语言和任意配置不在兼容声明内。补丁系列不包含 mKCP 或服务端 finalmask。
- 实验结果不保证受限网络下的连通性、第三方服务可用性或特定速度。

RainClash 中的路由请参考 [RCX 自动路由](../auto-routing/README.md)和[站点锁定](../site-lock/README.md)。服务商可参考[接入指南](../providers/README.md)。

## 复现与审查

请在独立测试环境中准备 Go、Flutter、RainClash 源码以及实验室说明指定的服务器版本。设置 XRAY_BIN 和 SINGBOX_BIN，然后在应用仓库运行：

```sh
dart tool/prepare.dart
XRAY_BIN=/path/to/xray SINGBOX_BIN=/path/to/sing-box python3 tool/rain_lab/run.py all
```

命令创建本地测试监听器，并在结束后停止其服务器。实验室 README 提供逐步操作和清理命令。验证范围与补丁来源见[导入审计](https://github.com/Hoxiee/RainClash/blob/dev/tool/rain_lab/IMPORT_AUDIT.md)、[服务器审计](https://github.com/Hoxiee/RainClash/blob/dev/tool/rain_lab/PEER_AUDIT.md)和 [rain-core 致谢](https://github.com/Hoxiee/rain-core/blob/main/CREDITS.md)。
