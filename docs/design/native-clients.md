# 一套产品标准，三个原生客户端

共用的是操作结果、状态含义、权限边界、文案含义和品牌识别。iOS 使用 SwiftUI / UIKit，Mac 用同一 Apple 工程的 Catalyst 目标，Windows 用 WinUI 3。手机用触控和半屏面板，桌面支持键盘、指针和可调整窗口；不强求相同的控件尺寸。连接哪个网关和在哪台机器执行是两件事，切客户端不迁移权限。

## 可重复验收的场景

| 用户操作 | 三端共同结果 | Apple 源码参照 | Windows 对齐范围 |
|---|---|---|---|
| 发消息、再打开会话 | 保留正文和附件，运行进度不增加未读，不把工具过程当作新消息 | App/Chat、App/Sessions | 需分别验收历史和实时路径 |
| 同时运行计划、助手、后台 | 输入框上方一个居中入口，展开看分工；原思考和工具行独立 | App/Chat/Activity/WorkCapsule.swift | 首批对齐收起态；详情沿用原生面板 |
| 通话连接、重连、挂断 | 就绪前禁说但可挂断，首次就绪提示一次，重连保留静音 | App/Chat/Voice/TalkController.swift | 需核对音频采集与提示音时序 |
| 登录后切换网络 | 仅同实例受信线路复用登录，单线路不要求第二地址 | HermesKit/Net/GatewayRoutes.swift | 未对齐自动安全选路，禁止明文降级 |
| 扩展与更新 | 推荐配置仅补缺项，不覆盖个人内容；可选线路单独授权，保存不等于生效 | App/Capabilities/InkBotDeploymentView.swift | 推荐配置与可选线路需另行移植 |

## Windows 桌面设计基准

按 [Fluent 2](https://fluent2.microsoft.design/) 的层级和 WinUI 系统主题组织界面。参考 Teams 的[常用分组](https://support.microsoft.com/en-us/office/show-or-hide-teams-and-channels-9d999159-4fc3-4f6a-acf0-02d786484734)和[快捷键](https://support.microsoft.com/en-us/office/keyboard-shortcuts-for-microsoft-teams-2e8e2a70-e8d8-4a19-949b-4c36dd5292d2)，不照搬全部功能。以下是验收目标，不代表已有版本全部实现。

- 宽窗左侧会话、右侧对话，详情按需打开；窄窗优先保留当前对话和草稿。收藏、未读和搜索在列表处理，不占用正文区域。
- 依照 [Windows 键盘规范](https://learn.microsoft.com/en-us/windows/apps/design/input/keyboard-interactions)，Tab 可达，焦点可见；回车或空格展开胶囊，Esc 收起并返回入口，不取消后台任务。悬停操作应有键盘等价路径。
- 依照 [WinUI 进度控件规范](https://learn.microsoft.com/en-us/windows/apps/design/controls/progress-controls)，已知完成数用确定进度环，未知时长的后台工作用非阻塞横条。整个按钮负责交互，进度控件只显示状态。高对比度下也要能靠数字和文字分辨状态。
- 每次改桌面界面，在变更说明列出参考产品、具体交互、InkBot 的取舍和验证截图；先对比同一窗口宽度和缩放比例，不用手机截图直接推算桌面间距。

## 工作胶囊基准

- 计划有 3 项，2 项完成：蓝环和 2/3；取消项不算完成。历史计划不能当作本轮进度。
- 再加入 3 个运行助手：显示两个像素头像和 +1，不含主助手；按实例去重，读屏报完整人数。助手退出不能自动结束主回复。
- 只剩后台：仍居中，青绿色横条，单项显示动作，多项显示数量。没有可信的整体进度时不显示百分比。断线或条目消失不能宣称成功。
- 空状态不留占位。失败、待审批和历史详情保持可达。展开、收起都不取消任务。窄窗口可缩短摘要，完整文字供辅助技术读取。减少动态效果时状态仍可辨认。

## 共享资源工作流

1. 修改 `design/native.json`。默认尺寸在 Apple 使用 pt，在 Windows 使用 DIP；有意不同的值写成 `apple` / `windows` 对，间距可以直接引用基础等级。图标分别映射到 SF Symbols 与 Segoe Fluent Icons，不共用字体文件。颜色为 sRGB 十六进制，平台辅助功能优先。
2. 运行 `python3 scripts/native_design.py --write`。生成的 `App/Theme/NativeDesign.generated.swift` 和 `HermesKit/Activity/ActivityPolicy.generated.swift` 同时进入 iOS 和 Catalyst；Windows 的 `windows/src/Hermes.Core/Settings/NativeDesign.g.cs` 由 .NET SDK 自动收录。新增 Swift 文件后运行 `xcodegen generate`。将源和产物一起交付，不手改生成文件。
3. `python3 scripts/native_design.py --check` 只读检查缺失和过期产物。仓库静态检查还核对消费端是否引用共享配置。Windows 发行工作流也在构建前检查产物。编译和更新客户端后变化才会生效。

首批包括工作胶囊尺寸、助手上限和配色、状态色、部分图标和间距、进度动效时长、后台计数格式、待办工具名及完成停留时间。不将平台专属控件、全部文案、布局或网络鉴权视作已共享。客户端权限及安全检查不能由设计配置控制。

## 变更要求

修改任一用户路径，同时检查三端；在变更说明按平台记录「已实现 / 有差异及原因 / 不适用」，附对应源码、构建和操作证据。未验证不能写为一致。工作胶囊基础尺寸、颜色和头像上限由 `scripts/check-native-capsule.py` 比对，随 `scripts/lint-check.py` 执行；静态检查不代替真机验收。发布前按同一组输入分别检查窄窗、大字、深浅色、减少动态效果、读屏和桌面键盘焦点。
