# InkBot 架构

## 工程和入口

Apple 客户端使用 Swift 6、UIKit 与 SwiftUI。用根目录的 `project.yml` 和 XcodeGen 生成工程，依赖版本见 `Package.resolved`。环境和运行步骤见 [README](../README.md)。应用目标默认使用 MainActor 隔离，扩展有各自的编译设置。检查并发边界时以具体声明和目标设置为准。

- `App/AppDelegate.swift` 负责应用和场景入口，`App/AppModel.swift` 协调账户及业务状态。已登录场景由 `App/Root/MainTabController.swift` 组织，分栏由 `RootSplitController.swift` 处理。多窗口操作应在触发操作的窗口内完成。
- `App/Onboarding/OnboardingFlow.swift` 管理欢迎、连接指引和登录步骤。新增网关从表单开始。`App/SignIn` 负责登录界面，`HermesKit/Net` 处理网络和账户访问。
- `App/Root/InkBotHeader.swift`、`InkBotDrawer.swift` 和 `App/Theme` 提供共用导航与样式。手机界面按[视觉规范](InkBot-视觉设计规范.md)验收，Mac 的窗口、侧栏和菜单见 [Mac 开发说明](mac.md)。

## 四个主要入口

| 入口 | 实现 | 需要保持的行为 |
| --- | --- | --- |
| 会话 | `App/Sessions`、`App/Chat` | 筛选会话与选择新会话的智能体彼此独立。聊天表格倒置，索引 0 对应底部最新消息。改动行高、流式内容或键盘时验证滚动位置。 |
| 智能体 | `App/Bots`、`App/BotInfo` | 选择、配置、历史会话和新建聊天需要保留所属网关及账户。 |
| 任务 | `App/Pages/InkBotTasksController.swift` | 分别检查计划、执行结果、待办及看板的数据来源、错误和空状态。 |
| 资料库 | `App/Pages/Artifacts` | 文件、图片、链接和固定记录需要保留来源。转入聊天时核对目标智能体和草稿。 |

## 通信与数据

`HermesKit/Net`、`Gateways`、`OpenClaw` 包含不同网关的连接和适配逻辑。`HermesKit/Store`、`Drafts`、`Offline` 分别涉及状态、草稿和离线恢复。变更协议或本地持久化时，应验证账户隔离、已有记录回读、断线重连和切换网关。旧插件的识别表见 `HermesKit/Plugins/HQPlugins.swift`。过滤退役的推荐项不应卸载服务器上的插件。

[协议参考](spec/)保留上游数据格式、版本差异、测试场景和兼容依据。文中的旧产品名、历史目录、里程碑和验收数字只描述对应版本。当前入口及构建以本仓库代码、工程配置和[开发与验收](../InkBot-开发与验收.md)为准。网关能力对照见 [Hermes 兼容清单](hermes-upstream-parity.md)。

## 构建身份和扩展

默认使用 `native`。`HQ_ORIGINAL=YES` 生成的配置引入 `project-original.yml`，为旧身份嵌入相关扩展。核对 `App/Identity`、Keychain、App Group、URL Scheme 和关联域名后再改变分发身份。保留工程及模块名 `HermesHQNative`、历史偏好键和协议字段。

通知与分享涉及 `Shared`、`ShareKit`、`ShareExtension`、`App/Share` 和对应权限配置。系统快捷指令见 `App/Intents` 和 `HermesKit/Intents`。验证无前台窗口时的路由、账户选择及重复提交。Windows 是独立工程，Apple 目标也会读取 `windows/src/Hermes.Core/Chat/ConversationGuidance.txt`。

## Home Screen tasks widget

The `original` build includes `TalkActivityWidget/TasksWidget.swift` in the existing
`HermesHQTalkActivity` extension. The native build and Mac use the in-app task list.
`TasksWidgetWriter.enabled` checks availability.

The app and extension share the task index and task views through `HomeWidgetsKit/WidgetVault.swift` and the
existing Keychain access group. The app handles task completion, routes task links through `WidgetRouter`
and refreshes task data through `WidgetRefresh`. The extension never contacts the gateway directly.

## Library pins and shortcuts

`ArtifactPins` syncs the saved file, image or link by account, profile and path. The library lists pinned items first in each applicable category, including older records whose original conversation has left the recent index.
Unpinning removes a reference. The underlying item and its source conversation remain unchanged.

Quick Actions has its own list, gallery and routes. It skips obsolete dashboard actions and routines
containing those steps. Retaining their serialized form prevents unrelated edits from erasing them on other clients.
