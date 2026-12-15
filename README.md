# InkBot

InkBot 是连接 Hermes Agent 和 OpenClaw 网关的原生客户端。会话用于跟进对话，智能体用于选择工作对象，任务用于查看计划和处理进度，资料库用于查找会话中的文件、图片和链接。可用功能取决于网关能力、插件和账户权限。

## 在 Apple 平台运行

使用 Swift 6、XcodeGen 和 Xcode。最低系统为 iOS 26，支持 iPhone、iPad 和 Mac Catalyst。当前开发环境使用 Xcode 27.3。

在项目根目录执行以下命令。

```sh
xcodegen generate
mkdir -p HermesHQNative.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved HermesHQNative.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
open HermesHQNative.xcodeproj
```

选择 `HermesHQNative` 方案和模拟器。目录或资源变动后重新生成工程。首次使用可从欢迎页体验离线示例。Debug 构建默认打开登录表单，首次启动时可设置启动参数 `-HQDebugWelcome YES` 直达欢迎页，连接真实服务时使用自己的网关地址或设备配对码。

- [架构与目录](docs/ARCHITECTURE.md) · [开发与验收](InkBot-开发与验收.md) · [视觉设计规范](docs/InkBot-视觉设计规范.md)
- [Mac 开发说明](docs/mac.md) · [贡献与测试](CONTRIBUTING.md) · [安全问题反馈](SECURITY.md)

## 平台与构建身份

仓库还包含 Windows 工程。在 Windows 上安装 .NET 9 和 Windows SDK，从仓库根目录运行 `pwsh windows/scripts/build.ps1`。桌面应用方案为 `windows/HermesHQ.Windows.sln`，核心库和测试方案为 `windows/HermesHQ.sln`。当前 Windows 兼容安装器及更新检查仍指向上游发布源，独立发行前应单独配置并验证。Apple 工程也需要 `windows/src/Hermes.Core/Chat/ConversationGuidance.txt`。

工程名、协议、深层链接、偏好键与存储标识保留兼容值。默认 Apple 构建为 `native`。分享、推送及小组件等扩展的嵌入配置见 [project-original.yml](project-original.yml)。真机和独立分发前需按实际团队核对应用标识、签名、关联域、扩展、更新来源及数据迁移。

## 来源和许可

InkBot 基于 [Hermes HQ](https://github.com/mrcharlesiv/hermes-hq-app) 二次开发。感谢原项目、[Hermes Agent](https://github.com/NousResearch/hermes-agent) 及其他开源项目的作者和贡献者。InkBot 独立维护。

- [GNU GPL v3](LICENSE) 与 [上游名称及图标声明](TRADEMARKS.md)
- [第三方组件许可](App/Resources/Licenses/licenses.json)、[Lucide](App/Resources/Lucide-LICENSE.txt)、[OneDay](App/Resources/OneDay-LICENSE.txt)
- [图形来源](docs/third-party/) 与 [OneDay 品牌说明](https://github.com/yyyyymmmmm/oneday-app/blob/e11e1061b20c61c6a620879a411c54cb1dbe8c1d/BRAND.md)。分发前单独核实品牌图形使用授权。
