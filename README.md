# InkBot

InkBot 是 Hermes Agent 的原生客户端。你可以在手机上继续会话、切换智能体、管理定时任务，并从资料库找回对话产物。模型、任务和工具由所连接的服务提供。

[下载最新版](https://github.com/yyyyymmmmm/InkBot/releases/latest) · [安装与连接](docs/getting-started.md) · [版本记录](CHANGELOG.md) · [文档中心](docs/README.md)

## 选择使用方式

| 目标 | 从这里开始 |
| --- | --- |
| 在 iPhone 或 iPad 试用 | 下载未签名 IPA 和校验文件，核对摘要后自行签名。要求 iOS 或 iPadOS 26 及以上 |
| 在 Mac 试用 | 下载 arm64 安装盘和校验文件，本地 ad-hoc 签名、未公证。要求 macOS 26 及以上 |
| 连接已有服务 | 打开「连接指南」，扫描 Hermes 连接二维码或手动填写网关地址，按提示登录 |
| 让智能体使用扩展 | 在支持管理操作的 Hermes 连接中打开「设置 → 工具与扩展 → 扩展与更新」，[核对目标与权限](docs/extensions.md) |
| 从源码构建 | 按[开发与验收](InkBot-开发与验收.md)生成 Apple 工程，或查看 [Mac](docs/mac.md) 和 [Windows](windows/) 目录 |

当前源码为 v0.2.0（构建 9），面向 iPhone、iPad 与 Mac。可下载的未签名 IPA 和 Mac 安装盘以发布页附件为准。Windows 仍需在 Windows 上构建。

## 从源码启动

在安装了 Xcode 和 XcodeGen 的 Mac 上，使用仓库锁定的 Swift 包版本。当前构建环境为 Xcode 27.3，自动化工作流要求 27.2 或更高版本。

```sh
xcodegen generate
mkdir -p InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
open InkBot.xcodeproj
```

选择 `InkBot` 方案和模拟器。新增目录或资源后重新生成工程。保留 Windows 源码目录，Apple 构建也读取其中的 `ConversationGuidance.txt`。偏好键及存储标识保留兼容值。默认构建使用 `native` 身份，涉及推送、共享容器及扩展时请逐项核实签名与能力。

## 维护与反馈

- [架构](docs/ARCHITECTURE.md) · [视觉规范](docs/InkBot-视觉设计规范.md) · [贡献与测试](CONTRIBUTING.md) · [发布流程](docs/releasing.md)
- [安全反馈](SECURITY.md) · [行为准则](CODE_OF_CONDUCT.md) · [网站说明](website/README.md)

## 来源与许可

InkBot 基于 [Hermes HQ](https://github.com/mrcharlesiv/hermes-hq-app) 二次开发，独立维护。感谢上游项目、[Hermes Agent](https://github.com/NousResearch/hermes-agent) 及各依赖项目的贡献者。

[GNU GPL v3](LICENSE) · [上游名称和图标声明](TRADEMARKS.md) · [第三方组件](App/Resources/Licenses/licenses.json) · [Lucide](App/Resources/Lucide-LICENSE.txt) · [OneDay](App/Resources/OneDay-LICENSE.txt) · [图形来源](docs/third-party/README.md)
