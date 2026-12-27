# Hermes 网关接口层（Gateway API）

所有 Hermes 网关的接口名、REST 路径、已迁移字段名和能力判断都收在 `HermesKit/Gateway/`；功能代码只调用这一层的
类型化方法或 `client.hermesCapabilities`，不再自己拼接口字符串。上游版本变化记录见
[上游兼容台账](hermes-upstream-parity.md)，数据模型见 [架构](ARCHITECTURE.md)。

## 目录与职责

| 文件 | 放什么 | 不放什么 |
| --- | --- | --- |
| `HermesKit/Gateway/HermesMethods.swift` | `HermesMethod`（RPC 方法名常量）、`HermesPath`（REST 路径构造）、`HermesField`（已迁移域的线上字段名） | 业务逻辑 |
| `HermesKit/Gateway/HermesCapabilities.swift` | `HermesCapabilities`：网关能力从握手解析一次，`Feature` 枚举与旧→新规则 | 各功能自己的判断 |
| `HermesKit/Gateway/ProjectsAPI.swift` | 项目域类型化调用：`projectsTree`、`projectSessionsPage`、`createProject`、`renameProject`、`deleteProject` | 原始字符串 |
| `HermesKit/Gateway/SessionsAPI.swift` | 会话域类型化调用与 `ProjectMembershipEdit`（assigned / detached / auto 及 `fields`、`wire`） | 原始字符串 |
| `HermesKit/Gateway/CapabilitiesAPI.swift` | 能力域类型化调用：skills、MCP 服务（含 OAuth）、toolsets/actions、plugins、config、logs、env | 原始字符串 |
| `HermesKit/Gateway/GroupsAPI.swift` | 托管房间（`groups.*`）与群聊会话（`session.resume/create`、`prompt.submit`、`session.interrupt`）、`config.get/set` | 原始字符串 |
| `HermesKit/Gateway/BotsAPI.swift` | 机器人账号域：`profiles.list/create/configure/set_asset/get_asset`、`session.list/title`、`setup.runtime_check` | 原始字符串 |
| `HermesKit/Gateway/ActivityAPI.swift` | 子智能体/委托/会话控制（`subagent.*`、`delegation.status`、`agents.list`、`session.control`）与服务器请求（审批/澄清/保险库） | 原始字符串 |
| `HermesKit/Gateway/ChatScreenAPI.swift` | 工作区文件（`workspace.*`）、MCP 目录、聊天提交/中断与活跃会话、屏幕状态/租约（`display.*`） | 原始字符串 |
| `HermesKit/Gateway/MessagingShareAPI.swift` | `messaging.*`、配对、`webhooks.*`、命令中心、维护动作与分享通道的接口形状（ShareKit 不能依赖 HermesKit，`ShareSender.swift` 内保留同值的模块内常量为唯一例外） | 原始字符串 |
| `HermesKit/Gateway/SettingsAuthAPI.swift` | 设置域（配置/模型/委托/OAuth/凭据池/自定义供应商，`settings*`）与登录域（`/api/auth/*`、`/api/status`、`/auth/*`、`vault.update`） | 原始字符串 |
| `HermesKit/Gateway/ChatCoreAPI.swift` | Chat/Activity/Store/Attachments：会话控制、prompt 与队列、附件/文件、profile 资产、GitHub/Linear、UI 偏好等 | 原始字符串 |
| `HermesKit/Gateway/AppPagesAPI.swift` | App 页面与 Pages/Plugins/Proactivity：vault/billing、进程、外来会话、inbox、压缩/重置、cron、更新与插件路由 | 原始字符串 |
| `HermesKit/Gateway/VoiceScreenNetAPI.swift` | Voice/Screen/Net/Cloud/Composio：语音与 memo、屏幕插件/截图、会话创建/跳转、网关地址与登录探测、Composio 与 Cloud 路由 | 原始字符串 |

**接口字符串只在 `HermesKit/Gateway/` 出现。** 由 `scripts/gateway-lint.py` 强制执行（接入 `lint-check.py`）。

## 能力矩阵

`HermesCapabilities.Feature`，通过 `client.hermesCapabilities` 查询：

| 能力 | 判定来源 | 最早支持 | 旧网关（< 1.0.0）的行为 |
| --- | --- | --- | --- |
| `sessionAuthority` | `gateway.ready.session_authority == true` | Hermes `v1.0.0` | 允许旧版 `session.workspace.move`、REST + socket 回退 |
| `projectMembership` | 随 `sessionAuthority` 一起为真（1.0.0 引入） | Hermes `v1.0.0` | 项目 = 目录：按 `cwd` 推断归属，移动即换目录 |
| `projectSessionsPaging` | `client.capabilities.project_sessions_paging` / `client.hello` | Hermes `v1.0.0` | 调用 `projects.tree` 时不带分页参数 |

## 项目成员规则（两种模型共用）

- **读**：会话行 `project_id` 非空 → 按 id 匹配已保存项目；`""` → 已移出（Home），目录推断不得把它放回项目；
  `nil`（旧网关未发该字段或从未设置）→ 按 `cwd` 最长前缀推断。入口：`SessionProjects.key(projectId:cwd:profile:projectsByProfile:)`、
  `SessionStore.projectKeyFor(cwd:profile:projectId:)`。
- **写（1.0.0+）**：`PATCH /api/sessions/{id}` 带 `project_membership`：移入已保存项目 `{state:"assigned", project_id:"p_…"}`；
  移出 `{state:"detached"}`。这只是成员元数据，聊天的工作目录不变（网关仅在目录消失时才改目录）。
  走 `SessionStore.move(_:to:)` / `removeFromProject(_:)`，载荷由 `ProjectMembershipEdit` 生成。
- **写（1.0.0+，自动发现的文件夹项目 `isAuto`）**：这类条目没有保存的项目 ID，不能赋 `project_id`，且 1.0+ 拒绝
  旧 `session.workspace.move`；改用带版本栅栏的 `session.mutate {operation:"workspace", payload:{cwd}}`
  （`expected_revision` + `expected_generation` 取自 `GET /api/sessions/{id}/mutation-snapshot`，`revision_conflict` /
  `stale_generation` 时用回执里的新 revision 重发一次）。若该会话原有显式成员关系（`""` 或某个 `p_…`），随后发
  `project_membership {state:"auto"}` 让目录规则接管。实现：`SessionStore+Actions.moveWorkspaceOnAuthority(_:to:)`。
- **写（< 1.0.0）**：保留 `session.workspace.move {cwd, session_key, profile}`；不提供“移出项目”（无成员关系可清除）。

## 已迁移 / 尚未迁移

- 已迁移（第 1 批，项目/会话）：`projects.*`（tree / project_sessions / create / update / delete）、
  `session.workspace.move`、`project_membership` 与 `project_id` 字段、`/api/sessions/search` 路径，以及
  `ModelMutation.isAuthority`、项目归属/移动相关判断（统一走 `hermesCapabilities`）。
- 已迁移（第 2 批，能力/配置）：`CapabilitiesStore` 与 `CapabilitiesStore+More` 中的 skills、MCP、toolsets/actions、
  plugins、config、logs、env 调用全部改为 `CapabilitiesAPI` 类型化方法或 `HermesPath` 常量，文件内已无 `/api/`
  或 RPC 字面量；`Rest` 私有 helper 仅保留为 `CapabilitiesAPI` 之下的通用转发。
- 已迁移（第 3 批）：Groups、Bots、Activity、Chat/Screen/MCP、Messaging/Share、Settings/Auth 六个域，分别落在
  `GroupsAPI.swift`、`BotsAPI.swift`、`ActivityAPI.swift`、`ChatScreenAPI.swift`、`MessagingShareAPI.swift`、
  `SettingsAuthAPI.swift`。ShareKit 是独立模块（不链接 HermesKit），`ShareSender.swift` 内保留一份同值的模块内常量
  作为唯一例外。
- 已迁移（第 4 批，收尾）：Chat/Activity/Store/Attachments（`ChatCoreAPI.swift`）、App 页面与 Pages/Plugins/Proactivity
  （`AppPagesAPI.swift`）、Voice/Screen/Net/Cloud/Composio（`VoiceScreenNetAPI.swift`）。
- 迁移完成：`scripts/gateway-lint-baseline.json` 现为 **0 个文件、0 处**；`HermesKit/Gateway/` 之外不再有任何
  `.call("domain.method")` 或 `"/api/…"` 字面量（ShareKit 的模块内同值常量是唯一例外）。

## 新增或修改一个接口

1. 在 `HermesMethods.swift` 加方法名/路径常量（字段名放 `HermesField`）。
2. 在对应领域文件（如 `ProjectsAPI.swift`、`SessionsAPI.swift`、`CapabilitiesAPI.swift`）加类型化方法，参数拼装、`profile` 注入、超时写在这里。
3. 若涉及新旧网关差异，把规则写进 `HermesCapabilities`，业务只问 `client.hermesCapabilities`。
4. 在 `Tests/` 加/改用例（至少覆盖旧网关与新网关两种响应）；涉及兼容台账时更新 `docs/hermes-upstream-parity.md`。
5. 迁移旧调用后运行 `python3 scripts/gateway-lint.py --update-baseline` 把基线收紧；不要为通过检查而调高其它文件的额度。

## 守卫

- `scripts/gateway-lint.py`：
  - 棘轮：`HermesKit/Gateway/` 之外的 `.call("domain.method")` 与任意 `"/api/…"` 字面量按文件计数对基线，只能减少不能增加；
  - 硬规则：`projects.*`、`session.workspace.move`、`project_membership`、`project_id` 字面量出现在目录外即失败。
- 已接入 `scripts/lint-check.py`（与 12 条静态规则、scale-check 等一起跑），CI 与本地一致。

## 验证边界

- 本层改动通过 `swiftc -parse`、`lint-check.py`（含 gateway-lint）。行为断言见 `Tests/SessionActionsTests.swift`
  中的 `explicitProjectMembershipWinsOverFolderAndDetachGoesHome` 与 `authorityMovesByProjectMembershipAndDetachesToHome`。
- 真实 Hermes 1.0.6 网关（本机，一次性票直连）已实测：`PATCH project_membership {assigned,p_…}` → 行 `project_id` 变为该项目；
  `{detached}` → 行 `project_id` 为 `""`；WS `session.mutate {operation:"workspace", payload:{cwd}}` → 成功并更新行 `cwd`
  到目标目录。测完的临时会话已通过 `session.mutate {operation:"delete"}` 删除，列表中无残留。
- 未在 0.x 旧网关实机上验证（旧路径仅由单测覆盖）。
- 单测（模拟器 InkCleanQA，iOS 27.3，系统语言中文）：`InkBotTests/SessionActionsTests` **37/37 通过**，新增
  `explicitProjectMembershipWinsOverFolderAndDetachGoesHome`、`authorityMovesByProjectMembershipAndDetachesToHome`、
  `authorityMovesAutoProjectByWorkspaceMutation`。
  同时把 3 条依赖英文系统语言的既有断言改为与代码一致的 `String(localized:)` 比较，未放宽语义。

### Composer connection hint (optional)

On a published Hermes session-authority WebSocket, the active default-profile chat may send
`plugin.inkbot-bridge.composer.preflight` with the empty object `{}`. No draft, session ID, profile,
or model input is sent. This optional hint goes directly to the owner process. There is no REST
fallback, authentication refresh, replay, configuration invalidation, or periodic ping.

Appearance, focus, and user edits coalesce for 180 ms. Send and disappearance cancel the work.
Only dispatch consumes the per-connection 30 s cooldown shared by all chats. A `supported: true`
reply can report `accepted: false` when warm or busy. Neither value promises a ready connection.
Unknown methods or unsupported replies suppress further attempts for an hour, transient errors
for two minutes. A new input event is required after cooldown. Prompt submission never waits.
