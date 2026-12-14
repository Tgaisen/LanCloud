# LanCloud（蓝云）

蓝奏云第三方 Flutter 客户端，面向 Android、Windows 和 Linux Preview。

<div align="center">
<img src="assets/images/screenshots/screenshot_1.png" width="47%" alt="home_fold" />&nbsp;
<img src="assets/images/screenshots/screenshot_2.png" width="47%" alt="settings_fold_two_pane" />
<br/>
<img src="assets/images/screenshots/screenshot_3.png" width="22.5%" alt="home" />&nbsp;
<img src="assets/images/screenshots/screenshot_4.png" width="22.5%" alt="drive" />&nbsp;
<img src="assets/images/screenshots/screenshot_5.png" width="22.5%" alt="transfers" />&nbsp;
<img src="assets/images/screenshots/screenshot_6.png" width="22.5%" alt="update" />
</div>

## 功能

- 网盘管理、分享链接解析、多账号与收藏
- 上传、下载、断点续传和传输队列
- 本地备份、WebDAV 自动备份与恢复
- MD3 自适应界面、动态取色、少动效与无障碍支持
- Android 分享接收与深链，Windows 文件拖放，Linux 桌面集成

## 平台

| 平台 | 状态 | 信息 |
| --- | --- | --- |
| Android | ✅ | Android 7+ |
| Windows | ✅ | Windows 10 1809+；解压便携版后使用；网页功能需要 WebView2 |
| Linux | ✅ | Ubuntu 24.04+、Debian 13+、Fedora 43/44；Preview 阶段，功能未经完整验证 |
| HarmonyOS NEXT | ❌ | 暂缓，等待 Flutter OpenHarmony 社区适配 Flutter 3.50 |
| iOS、macOS 等其他平台 | ❌ | 暂无规划 |

下载入口见
[Releases](https://github.com/Tgaisen/LanCloud/releases)。Windows 内嵌网页功能需要
[WebView2 运行时](https://developer.microsoft.com/zh-cn/microsoft-edge/webview2/)。细节见
[平台说明](docs/PLATFORM_COMPATIBILITY.md)。

## 开发

日常开发统一使用 `tools\agent.cmd`，可用动词和构建选项见
`tools\agent.cmd help`。工具链、修改规则和交付要求细节见
[AGENTS.md](AGENTS.md)，模块入口见 [架构地图](docs/ARCHITECTURE.md)，升级约束
见 [Flutter 文档](docs/FLUTTER_3_50_UPGRADE.md)。

Android 签名指纹与发布步骤见 [CI_RELEASE.md](docs/CI_RELEASE.md)。当前 release
证书的公钥指纹为：

```text
70:BD:4A:A8:53:22:FE:26:E6:72:02:FA:C3:17:29:BD:E1:F8:54:FA:1B:D2:FD:52:C8:8F:FC:AA:02:ED:B5:BB
```

## 开源与致谢

本项目由 DeepSeek 与 Codex 辅助开发和验证。

<div>
<img src="assets/images/deepseek_generated_by_ai.jpg" width=100></img>
<br><br>
</div>

本项目以 Apache License 2.0 开源。
接口研究参考了 [LanZouCloud-API](https://github.com/zaxtyson/LanZouCloud-API)、
[lanzouyun-disk](https://github.com/chenhb23/lanzouyun-disk) 和
[lanzouplus](https://github.com/nekobyran/lanzouplus)；协议细节见
[PROTOCOL.md](docs/PROTOCOL.md)。

## 免责声明

本应用是非官方第三方客户端，与蓝奏云官方无关联，也未获官方授权。应用按“现状”
提供，不提供任何担保；账号受限、数据丢失、上传或下载失败等使用风险由使用者承担。
请勿用于商业用途或大规模分发。
