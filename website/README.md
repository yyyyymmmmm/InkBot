# InkBot 官网

双击 `index.html` 即可查看。部署时将 `index.html`、`site.css`、`site.js` 和 `assets/` 放到同一个静态站点目录。所有图片使用相对路径，无构建步骤、外部字体、统计脚本或网关请求。浏览器只在本地记住外观选择。

## 内容依据

本页对应 Apple 客户端提交 `59c2840`，未配置公开安装包地址。「开始使用」提供连接指南、离线示例和本地构建说明。接入正式下载地址时请核对发布身份、分发权限和图形授权。

- 会话、智能体、任务、资料库对应 `HermesKit/Settings/TabOrder.swift` 中的默认顺序。分别参考 `App/Sessions/SessionsHeaderView.swift`、`App/Bots/BotsViewController.swift`、`App/Pages/InkBotTasksController.swift` 和 `App/Pages/Artifacts/ArtifactsViewController.swift`。
- 「体验示例」复现 `App/Onboarding/WelcomeView.swift` 的 DemoTask，在浏览器本地展示固定待办和勾选状态。登录和配对步骤参考 `App/SignIn/SignInView.swift`。网关能力和权限决定真实可用的功能。
- `assets/chat-wing.png` 取自 `App/Resources/Assets.xcassets/AppIcon-ChatWing.appiconset/icon-1024.png`，对应 `App/Settings/AppIcon/AppIconChoice.swift` 的「对话」。松绿是官网配色，客户端截图用 `HermesKit/Theme/InkBotPalettes.swift` 的「纸张」主题。
- 八张界面图来自上述提交的独立 iPhone 17 Pro 模拟器，使用简体中文、浅色和深色。采用 `App/Debug/AllGatewaysDemo.swift` 的演示数据，截图经 WebP 压缩并移除元数据。设备外框和灵动岛由网页绘制。应用代码许可及图形声明见仓库根目录的 LICENSE、README 和 TRADEMARKS。
- 复拍时在独立模拟器按 `UITests/InkBotNavigationTests.swift` 的启动方式使用以下参数。将 light 换为 dark 可采集深色图。依次点按四个底栏入口并等待列表稳定后截图。

```text
-HQDemoAllGateways YES -InkBotDemoSessions YES -InkBotListPreview YES
-HQDebugSessionsRunning demo-chat-1 -HQDebugSessionsPreview YES
-HQDebugSkin paper -hqn.theme.skin paper -InkBotWorkReview YES
-HQDebugAppearance light -AppleLanguages (zh-Hans) -AppleLocale zh_CN
```

## 背景图

`assets/landscape.webp` 由内置 image_gen 工具为官网生成并转为 WebP，使用了以下提示词。

> Create an exceptionally elegant 2:1 wide panoramic background painting. An exquisitely detailed contemporary Chinese ink-wash shanshui landscape on delicate ivory white xuan paper. High-key, quiet, poetic and luminous. Deep pine-green at the nearest edge, malachite and pale jade-green watercolor mountains fading into drifting veils of milky white mist, with a pale glassy still river along the bottom. Use ONLY a range of greens from dark pine green (#094939) to muted juniper and jade green (#91c4a3) to pale warm green gray and soft ivory white. Paint a low rich pine-green ridge with delicate fine pine tree silhouettes and rich wet-into-wet brush textures in the extreme bottom LEFT corner tapering down into mist towards the center. On the far RIGHT EDGE a taller, majestic series of steep, textured moss-green mountains rising from pale mist, with fine exquisite details and a few windswept pine trees. A small poetic grouping of five tiny dark green birds flying in a loose upward arc near the very center of the canvas at 50 percent horizontal width, 42 percent height. One tiny single wooden boat seen from far away on the pale water near the bottom center. Very asymmetric and minimalist, abundant white negative space. Crucial layout: leave the entire upper 60 percent and the middle LEFT of the canvas almost entirely EMPTY ivory white with a faint hint of pale mint sky wash. Keep the landscape concentrated across the lowest quarter of the canvas, except on the far right where it can climb to the middle. Mist diffuses the edges, strikingly beautiful depth with layers of distant peaks, a feeling of freedom and serenity. Artisan museum-quality watercolor illustration, fine granular green pigment, natural strokes, no digital gradients. Edge to edge artwork alone, no blues, no writing, calligraphy, no seals, no typography, no border, no devices, logos or UI.
