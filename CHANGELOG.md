# InkBot 版本记录

按客户端版本记录用户可见的变化。网关插件使用[独立版本清单](https://github.com/yyyyymmmmm/hermes-plugins/blob/main/InkBot/catalog.json)。

## [1.0.8](https://github.com/yyyyymmmmm/InkBot/releases/tag/v1.0.8) · 2026-12-16

构建 5 · iPhone 与 iPad · [完整更新说明](docs/updates/2026-12-16.md)

### 新增

- Apple 客户端统一管理四个 InkBot 插件、技能与提示词。支持选择档案、检查状态、预览差异和恢复受管理的内容。
- 智能体详情和实时画面可查看共享屏幕的来源。兼容按账号分组的 Hermes Cloud 机器清单。

### 改进

- 默认使用「羽迹」图标和「羽迹蓝」主题。保留原对话图标，支持自定义智能体头像。
- 调整欢迎页和连接页的过渡、设置页间距及缩放预览。定时任务分组、排序与详情统一使用任务状态。
- Windows 更新插件管理和搜索入口，移除 GBrain 设置入口。

### 升级提示

旧测试包使用相同版本号。请用文件名中的应用提交 `c291fcd` 和 SHA-256 摘要确认构建。此版本需要自行签名，未开启 InkBot APNs。详见[安装指南](docs/getting-started.md)。
