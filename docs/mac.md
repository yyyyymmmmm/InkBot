# InkBot 的 Mac Catalyst 构建

Mac 与 iOS 使用相同的 `InkBot` 方案。Mac 产品名为 `InkBot.app`。依赖和项目生成步骤见 [README](../README.md)。

## 本地构建

在具备 Mac Catalyst 开发证书及描述文件的 Mac 上，从项目根目录运行以下命令。构建脚本允许 Xcode 更新签名配置，存在本地签名环境文件时会读取它。请使用自己的开发团队和测试数据。

```sh
scripts/build-mac.sh build Debug
```

默认输出在 `build/dd-mac/Build/Products/Debug-maccatalyst/InkBot.app`，日志在 `build/last-mac-build.log`。把 `build` 参数改为 `run` 可在构建后打开应用。Debug 版使用独立的 Keychain 服务和退出标记，其他文件仍可能按应用标识共享。

## 发布范围

InkBot 0.2.0（构建 9）同时发布 iPhone / iPad 未签名 IPA 与 Apple 芯片 Mac 的 arm64 安装盘。Mac Catalyst 使用上述脚本构建，安装盘布局素材见 [scripts/dmg/README.md](../scripts/dmg/README.md)。本地 DMG 为 ad-hoc 签名、未公证；验证 Mac 时记录构建配置、应用标识和处理器架构，不能用 iOS 的编译结果代替 Mac 验收。

## 窗口与交互

- 窗口、侧栏、工作区栏及分栏布局分别见 `App/Mac/MacWindow.swift`、`MacSidebar.swift`、`MacWorkspaceBar.swift` 和 `App/Root/RootSplitController.swift`。
- 设置窗口、任务窗口、键盘快捷操作及快速打开见 `App/Mac`。验收时在两个窗口分别切换网关，检查焦点、菜单、返回路径、缩放、侧栏收起及恢复。
- 切换智能体后，核对「电脑 → 屏幕」的[桌面来源](design/computer-targets.md)。本机运行 InkBot 并不意味着远端智能体使用本机屏幕。核对网页时先区分[聊天旁的浏览器](browser-workspace.md)和[智能体的浏览器](browser-choice-decision.md)。
- `App/Mac/MacUpdater.swift` 在具备更新配置和内嵌 Sparkle 框架时加载更新器。独立分发需另外验证更新源、签名、公钥和升级后的数据回读。普通开发构建不提供发行包。
