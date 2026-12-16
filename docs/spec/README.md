# 历史设计与协议索引

这里保留早期设计取舍、协议示例和测试依据。旧页面名称、规划设备、接口草案与验收目标只反映当时的设计。当前版本请以[文档中心](../README.md)、目标服务器返回的能力及实际源码为准。

## 连接、会话与消息

当前参考 · [连接与使用](../getting-started.md)

- [01 · Transport, connection and authentication](01-transport-auth.md)
- [02 — Bots list, Sessions list, and robot heads](02-bots-sessions.md)
- [03 — Opening a chat and its history](03-chat-history.md)
- [04 — Send a message, stream the reply, Stop](04-send-stream-stop.md)
- [1x — Attachments: photos and files](1x-attachments.md)
- [1x · Questions: approvals, bot questions and password prompts (stream "questions")](1x-questions.md)
- [3x · Bots list leftovers (run m9, stream `botslist`)](3x-botslist.md)
- [3x — Sessions: Filter & Sort, bot chips, pending line, Session Info, reconnect probe](3x-sessions.md)
- [3x — Group chats (m9 stream "groups")](3x-groups.md)
- [3x Threads in a bot's chat](3x-threads.md)
- [3x — Chat transcript extras (m9 stream "transcript")](3x-transcript.md)
- [3x — Composer, commands and queue extras (m9 stream "composer")](3x-composer.md)
- [3x — Photo heads](3x-photoheads.md)

## 工具、任务与设备

当前参考 · [扩展与权限](../extensions.md)

- [1x — Activity: subagents, goal and task chips, tool-call styles, reasoning](1x-activity.md)
- [1x · Pages: Jobs, Kanban, Artifacts (and the tabs that reach them)](1x-pages.md)
- [3x · Capabilities: Tools, Connectors (MCP), Plugins and Connect Apps](3x-capabilities.md)
- [3x — Jobs editor (m9 stream `jobs`)](3x-jobs.md)
- [3x — More tab pages and navigation chrome (m9 stream `morepages`)](3x-morepages.md)
- [3x — Presence: a bot's browser and screen use, outside the viewer](3x-presence.md)
- [3x — Bot Screen (m9 stream `screen`)](3x-screen.md)
- [3x — Shopping: product cards, the product page, Notify Me and the order card](3x-shopping.md)
- [Terminal](terminal.md)

## 语音与通话

当前参考 · [通话机制](../phone-calls.md)

- [1x — Voice memos (record, send, play)](1x-voice.md)
- [3x — GPT-Live voice engine](3x-gpt-live.md)
- [3x — Grok Live voice engine](3x-grok-live.md)
- [3x — Live Words: words as you speak, in voice memos and Talk](3x-live-words.md)
- [3x — Talk: live voice, Read Aloud, dictation and voice settings (m9 stream `talk`)](3x-talk.md)
- [3x Talk in the background (Live Activity)](3x-talk-background.md)

## 界面与平台

当前参考 · [视觉规范](../InkBot-视觉设计规范.md)

- [06 — Native feel and design (milestone 1)](06-native-feel-and-design.md)
- [1x — Menus: Model menu, favourite models, commands sheet, chat ⋯, message hold menus](1x-menus.md)
- [3x — Accessibility pass (m9 stream `a11y`)](3x-a11y.md)
- [3x — Theme skins, Desktop Look, High Contrast, UI Scale and the desktop theme installer (stream `desktoplook`, run m9)](3x-desktoplook.md)
- [3x · iPad layout and hardware keyboard (stream `ipad`, run m9)](3x-ipad.md)
- [InkBot 交互参考](design.md)
- [iPhone Duo (stream `duo`, 2026-11-03)](duo.md)
- [Menu & Settings Row Uniformity](menu-uniformity.md)

## 配置、诊断与系统集成

当前参考 · [开发与验收](../../InkBot-开发与验收.md)

- [1x — Settings, gateways, bot editing, Skills and Connectors](1x-settings.md)
- [3x — Diagnostics, performance logs and shell services (m9 stream `diagnostics`)](3x-diagnostics.md)
- [3x — Siri, Shortcuts, Action Button and Home Screen quick actions](3x-intents.md)
- [3x — Offline screen, launch screen and reconnect behaviour (m9 stream `offline`)](3x-offline.md)
- [接入、登录与网关兼容参考](3x-onboarding.md)
- [3x · Settings, haptics and notification leftovers (m9 stream "settings")](3x-settings.md)
- [3x — Share extension ("Hermes HQ" in other apps' share sheets)](3x-share.md)
