# InkBot 的 Mac Catalyst 构建

Mac 与 iOS 使用相同的 `HermesHQNative` 方案。Mac 产品名为 `InkBot.app`。依赖和项目生成步骤见 [README](../README.md)。

## 本地构建

在具备 Mac Catalyst 开发证书及描述文件的 Mac 上，从项目根目录运行以下命令。构建脚本允许 Xcode 更新签名配置，存在本地签名环境文件时会读取它。请使用自己的开发团队和测试数据。

```sh
scripts/build-mac.sh build Debug
```

默认输出在 `build/dd-mac/Build/Products/Debug-maccatalyst/InkBot.app`，日志在 `build/last-mac-build.log`。把 `build` 参数改为 `run` 可在构建后打开应用。仅在需要验证旧身份且具备相应权限时设置 `HQ_IDENTITY=original`，其输出目录为 `build/dd-mac-original`。Debug 版使用独立的 Keychain 服务和退出标记，其他文件仍可能按应用标识共享。

## 窗口与交互

- 窗口、侧栏、工作区栏及分栏布局分别见 `App/Mac/MacWindow.swift`、`MacSidebar.swift`、`MacWorkspaceBar.swift` 和 `App/Root/RootSplitController.swift`。
- 设置窗口、任务窗口、键盘快捷操作及快速打开见 `App/Mac`。验收时在两个窗口分别切换网关，检查焦点、菜单、返回路径、缩放、侧栏收起及恢复。
- `App/Mac/MacUpdater.swift` 在具备更新配置和内嵌 Sparkle 框架时加载更新器。独立分发需另外验证更新源、签名、公钥和升级后的数据回读。普通开发构建不提供发行包。
