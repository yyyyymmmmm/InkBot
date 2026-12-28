<div align="center">

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" alt="InkBot" width="88" />

# InkBot

**Hermes Agent 的原生客户端 · iPhone、iPad、Mac 与 Windows**

[![Build and test](https://github.com/yyyyymmmmm/InkBot/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/yyyyymmmmm/InkBot/actions/workflows/build.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0-green)](https://github.com/yyyyymmmmm/InkBot/releases/latest)
[![License](https://img.shields.io/github/license/yyyyymmmmm/InkBot)](LICENSE)
![Platforms](https://img.shields.io/badge/platforms-iOS%2026%2B%20%7C%20iPadOS%2026%2B%20%7C%20macOS%2026%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6.0-orange)

在 iPhone、iPad 与 Mac 上继续会话、切换智能体、管理定时任务，并从资料库找回对话产物。模型、任务和工具由你连接的 Hermes Agent 服务提供。

[下载最新版](https://github.com/yyyyymmmmm/InkBot/releases/latest) · [安装与连接](docs/getting-started.md) · [文档中心](docs/README.md) · [参与贡献](CONTRIBUTING.md)

</div>

<p align="center">
  <img src="website/assets/sessions-light.webp" width="200" alt="会话列表">
  <img src="website/assets/jobs-light.webp" width="200" alt="定时任务">
  <img src="website/assets/artifacts-light.webp" width="200" alt="资料库">
  <img src="website/assets/bots-light.webp" width="200" alt="智能体">
</p>
<p align="center"><sub>会话列表 · 定时任务 · 资料库 · 智能体</sub></p>

## 功能

- **多端会话**：在 iPhone、iPad 与 Mac 上继续同一个 Hermes 会话；支持流式回复、停止生成、附件和语音输入。
- **智能体与模型**：选择智能体和模型，查看订阅余量；工具、权限和配置由已连接的 Hermes 服务管理。
- **任务与资料**：定时任务、目标与待办、资料库和对话产物集中查看。
- **扩展与设备**：在应用内安装、更新和核对扩展；按授权使用设备提醒、日历、通知和电话能力。
- **外观与无障碍**：28 套主题、浅色/深色模式和桌面外观；适配动态字体、VoiceOver、降低动态效果、降低透明度与粗体文本。

## 下载

最新版本为 **[v0.2.0（构建 9）](https://github.com/yyyyymmmmm/InkBot/releases/latest)**。

| 平台 | 获取方式 | 要求 |
| --- | --- | --- |
| iPhone / iPad | 从最新 Release 下载未签名 IPA 和 `.sha256`，核对摘要后自行签名 | iOS 或 iPadOS 26 及以上 |
| Mac（Apple 芯片） | 从最新 Release 下载 arm64 DMG 和 `.sha256`；本地 ad-hoc 签名、未公证 | macOS 26 及以上 |
| Windows | 从源码构建；参见 [Windows 开发指南](windows/README.md) | .NET 9 SDK、Windows SDK、PowerShell 7 |

IPA 未签名，不能直接安装；Mac DMG 首次打开需按系统提示确认。安装步骤、签名和常见问题见 [安装与连接](docs/getting-started.md)。

## 从源码构建

需要 macOS、Xcode 27.2 或更高版本（当前开发环境为 27.3）和 XcodeGen。首次使用先执行 `brew install xcodegen`。

```sh
git clone https://github.com/yyyyymmmmm/InkBot.git
cd InkBot
xcodegen generate
mkdir -p InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
open InkBot.xcodeproj
```

也可以直接用脚本构建或测试；脚本会生成工程、选择可用的 iPhone 模拟器并把产物放在 `build/dd`：

```sh
scripts/build.sh build
scripts/build.sh test
```

新增目录或资源后重新运行 `xcodegen generate`。Apple 客户端也会读取 `windows/src/Hermes.Core/Chat/ConversationGuidance.txt`，请保留该目录。更改签名、推送、共享容器或扩展前，请阅读 [架构说明](docs/ARCHITECTURE.md) 和 [Mac 开发说明](docs/mac.md)。

提交前运行静态检查：

```sh
python3 scripts/lint-check.py
python3 scripts/check-ipad.py
```

完整验收清单见 [开发与验收指南](InkBot-开发与验收.md)。

## 仓库结构

| 目录 | 内容 |
| --- | --- |
| `App/` | Apple 客户端界面、扩展接入与调试钩子 |
| `HermesKit/` | 网关协议、会话、模型、主题与语音等共享逻辑 |
| `Shared/`、`ShareKit/`、`ShareExtension/` | 共享代码与系统分享扩展 |
| `LiveKit/`、`TalkActivityKit/`、`HomeWidgetsKit/`、`NotificationService/` | 实时活动、小组件与通知扩展 |
| `Tests/`、`UITests/`、`TestSupport/` | 单元测试、界面测试与测试支持 |
| `windows/` | Windows 客户端与 Windows CI |
| `website/` | 项目官网静态站点 |
| `docs/` | 使用、架构、视觉规范与历史协议规格 |
| `scripts/` | 构建、打包、静态检查与端到端测试工具 |
| `Packages/`、`Vendor/` | 本地 Swift 包与第三方源码 |

## 文档

- [文档中心](docs/README.md) — 全部使用、维护和设计文档
- [安装与连接](docs/getting-started.md) · [扩展与更新](docs/extensions.md) · [Mac 开发](docs/mac.md) · [Windows 开发](windows/README.md)
- [架构](docs/ARCHITECTURE.md) · [视觉设计规范](docs/InkBot-视觉设计规范.md) · [发布流程](docs/releasing.md) · [版本记录](CHANGELOG.md)

## 参与贡献与安全反馈

欢迎提交问题和改进。开始前请阅读 [贡献指南](CONTRIBUTING.md) 和 [行为准则](CODE_OF_CONDUCT.md)，并确保 `scripts/lint-check.py` 与 `.github/scripts/leak_check.py` 通过。不要在提交、日志或截图中写入凭据、个人账号或真实聊天内容。

发现安全问题请按 [安全反馈流程](SECURITY.md) 私下报告，不要先公开 Issue。

## 许可与致谢

InkBot 基于 [Hermes HQ](https://github.com/mrcharlesiv/hermes-hq-app) 二次开发并独立维护。感谢上游项目、[Hermes Agent](https://github.com/NousResearch/hermes-agent) 及各依赖项目的贡献者。

[GNU GPL v3](LICENSE) · [名称与图标政策](TRADEMARKS.md) · [第三方组件](App/Resources/Licenses/licenses.json) · [Lucide](App/Resources/Lucide-LICENSE.txt) · [OneDay](App/Resources/OneDay-LICENSE.txt) · [图形来源](docs/third-party/README.md)
