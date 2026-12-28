# InkBot 架构

适用于 InkBot 0.2.0（构建 9）的 Apple 客户端。Windows 共用部分业务协议，界面与打包路径独立。用户操作指南与版本说明见[文档中心](README.md)。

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

`HermesKit/Net` 和 `HermesKit/Gateways` 管理 Hermes 网关连接、多网关切换与账号恢复。`HermesKit/Store`、`Drafts`、`Offline` 分别涉及状态、草稿和离线恢复。变更协议或本地持久化时，应验证账户隔离、已有记录回读、断线重连和切换网关。旧插件的识别表见 `HermesKit/Plugins/InkBotPlugins.swift`。过滤退役的推荐项不应卸载服务器上的插件。

[协议参考](spec/)保留上游数据格式、版本差异、测试场景和兼容依据。文中的旧产品名、历史目录、里程碑和验收数字只描述对应版本。当前入口及构建以本仓库代码、工程配置和[开发与验收](../InkBot-开发与验收.md)为准。网关能力对照见 [Hermes 兼容清单](hermes-upstream-parity.md)。

## 扩展管理与执行环境

「设置 → 工具与扩展 → 扩展与更新」按账号与智能体核对当前环境。调试时先确认故障发生在客户端、插件加载还是档案写入阶段。

| 现象 | 首先检查 | 判断依据 |
| --- | --- | --- |
| 插件已安装但不可用 | [插件检查与操作](../App/Capabilities/InkBotPluginDeployment.swift) | 分别核对安装版本、启用状态、服务回读和旧版冲突。版本较新不能证明服务已加载 |
| 技能或模板无法部署 | [部署页](../App/Capabilities/InkBotDeploymentView.swift) | 读取目标档案的部署清单。随包提供的只读资料无写入入口 |
| 提示词预览后保存失败 | [变更预览](../App/Capabilities/InkBotPromptDeploymentView.swift) | 检查当前账号、客户端与档案，重新读取差异。提交结果不明确时先回读，避免重复写入 |
| 看不到实际屏幕来源 | [屏幕来源说明](design/computer-targets.md) | 先核对桌面状态。浏览器会话、SSH 命令环境和共享屏幕可能来自不同设备 |

[GatewayAuth](../HermesKit/Net/GatewayAuth.swift) 为每个账号单独探测手机互联和主动提醒。处理旧路径时，只有新版状态接口返回 404 才保留旧路径。拒绝访问、超时或返回登录网页时应调查连接原因。浏览器和屏幕分别由 [BrowserWire](../HermesKit/Browser/BrowserWire.swift) 和 [MacScreenHealth](../HermesKit/Screen/MacScreenHealth.swift) 处理兼容。

## 构建身份和扩展

工程使用 `project.yml` 的单一构建身份，上游的 native/original 双身份配置已退役；`project-appstore.yml` 仅用于 App Store 分发。核对 `App/Identity`、Keychain、App Group、URL Scheme 和关联域名后再改变分发身份。保留工程及模块名 `InkBot`、历史偏好键和协议字段。

通知与分享涉及 `Shared`、`ShareKit`、`ShareExtension`、`App/Share` 和对应权限配置。系统快捷指令见 `App/Intents` 和 `HermesKit/Intents`。验证无前台窗口时的路由、账户选择及重复提交。Windows 是独立工程，Apple 目标也会读取 `windows/src/Hermes.Core/Chat/ConversationGuidance.txt`。

## 任务小组件与资料库固定

旧身份构建在 `InkBotTalkActivity` 中包含 `TalkActivityWidget/TasksWidget.swift`。默认构建和 Mac 使用应用内任务列表。由 `TasksWidgetWriter.enabled` 判断可用性。小组件通过 `HomeWidgetsKit/WidgetVault.swift` 和共享钥匙串读取任务索引及视图。应用负责完成任务、处理 `WidgetRouter` 路由并通过 `WidgetRefresh` 刷新数据。小组件不直接连接网关。

`ArtifactPins` 按账号、智能体和路径同步固定的文件、图片或链接。资料库在匹配的分类中优先显示固定项，即使来源会话已不在最近列表中。取消固定只移除引用，保留源文件和会话。

快捷操作独立管理列表、图库和路由。客户端跳过已退役的仪表盘动作及包含这些动作的流程，保留其序列化记录，避免编辑其他内容时影响旧客户端。
