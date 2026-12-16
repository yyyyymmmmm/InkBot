# InkBot 官网

直接打开 `index.html` 查看。部署时将 `index.html`、`site.css`、`site.js` 和 `assets/` 放在同一目录。静态页面不需要构建工具、远程字体或网关。网站只在本地记住日夜外观，两个交互示例在关闭时清空。未配置公开安装包链接。

## 版本和内容来源

本地站点演示素材取自历史提交 `fc32a95`。当前 [v1.0.8 客户端](../docs/getting-started.md) 的应用提交为 `c291fcd`，默认图标和主题已调整为「羽迹」和「羽迹蓝」。站点代码遵循项目许可，参见仓库根目录的 LICENSE、README 和 TRADEMARKS。

- `App/Settings/AppIcon/AppIconChoice.swift` 和 `App/Resources/Assets.xcassets` 在历史版本中提供默认「对话」图标以及 15 个预览。图标从 AppIcon 和 IconThumb 系列导出。绿色头像来自 InkCompanions 的墨点圆形身体与眼睛图层。
- `HermesKit/Theme/Skin.swift` 与 `HermesKit/Theme/InkBotPalettes.swift` 在演示版本中定义默认松烟绿及 9 套主题。网页预览使用配色种子，客户端还会按环境做对比度处理。站点切换配色和图标不会更改应用设置。
- 首屏左右为真实演示截图，中央为网页绘制的会议待办示例。示例沿用历史版本 `App/Onboarding/WelcomeView.swift` 的 DemoTask。本地发送动画取材于 `App/Chat/ComposerPlaneFlight.swift`。
- 资料库示例参考 `App/Pages/Artifacts/ArtifactsViewController.swift` 的 InkBotFileRequest、ArtifactDraftTarget 和 openLibraryDraft。可选择两个示例文件、切换智能体、编辑要求并检查草稿。网页不读取设备文件，不调用模型，不自动发送。
- 会话、智能体和定时任务参考 `App/Sessions/SessionsHeaderView.swift`、`App/Bots/BotsViewController.swift` 和 `App/Pages/InkBotTasksController.swift`。连接与配对参考 `App/SignIn/SignInView.swift`。可用功能取决于网关能力、插件和权限。

## 复拍方法

在独立 iPhone 17 Pro 模拟器中运行 `fc32a95` 的 Debug 版，保留默认松烟绿。参照 `UITests/InkBotNavigationTests.swift` 使用下列参数和 `App/Debug/AllGatewaysDemo.swift` 演示数据。依次点击会话、智能体、任务、资料库，等待内容加载后用 XCTest 采集应用截图。将 light 改成 dark 重复一次。八张 WebP 均为 1206 × 2622，已移除元数据。

```text
-InkBotDemoAllGateways YES -InkBotDemoSessions YES -InkBotListPreview YES
-InkBotDebugSessionsRunning demo-chat-1 -InkBotDebugSessionsPreview YES
-InkBotWorkReview YES -InkBotDebugAppearance light
-AppleLanguages (zh-Hans) -AppleLocale zh_CN
```

## 美术资源

日夜插画由内置 image_gen 生成并转为 WebP。导航与界面图形由页面内的 SVG 绘制。下方记录最终生成提示词。

### assets/morning.webp

> Original ultra-wide landscape, aspect ratio 2:1, a premium art-directed digital matte painting for a modern consumer technology brand. A bright breezy alpine spring morning, a fresh seafoam-mint blue sky and dreamy green meadows on either side of a vast valley of pine forest. Playful and serene. Cinematic atmospheric light, sophisticated painterly illustration, subtle hand-painted gouache texture, premium Japanese animation background art, elegant natural brushwork and sparkling sunlit details, NOT photorealistic or flat vector. Edge to edge background artwork only.
VERY IMPORTANT COMPOSITION. The sky fills the top 65% of the canvas. The entire middle 60% horizontally of this sky is EMPTY, clean, pale luminous, near white mint at the center and horizon, light robin's egg blue sky at the upper corners. Beautiful fluffy white sunlit summer cumulus clouds and fine streaks of high wind-swept white cloud massing ONLY on the extreme left and right edges around 40–55 percent down. A few tiny soaring swifts in the distance. The whole image should feel crisp, fresh, airy and bathed in sunshine.
LOWER PART: a chain of rolling layered emerald mountains and faraway hazy turquoise peaks peeking out on both sides only at 60% down, with deep pine green forests of exquisite conifers following the curves of the hills on the left and the right. Brilliant warm lime and grassy green velvet hills sweep from bottom LEFT and RIGHT down to the lower middle. A narrow curving buff trail winds over the sunlit left meadow. One tiny pale ivory country cabin with muted orange roof and a few clustered pine trees on the far RIGHT grassy hill near the right edge of the canvas. A few delicate white and yellow wildflowers in lush dark grass right at the bottom edges. Dramatic depth through atmospheric layers. Composition like looking through a window into an inviting world. Keep the upper middle extremely open for product typography added later. No text or letters anywhere, no people, no phones, no UI, no products, no logos, no airplanes, no graphical embellishments or borders.

### assets/night.webp

以晨景原图为输入。

> Create the deep night mode counterpart of this exact illustrated background. Preserve the original wide panoramic aspect ratio and precise layout and painting and all the land and silhouettes, trees, path, house and wildflowers. Change ONLY time of day and lighting. Deep dark blue-green night sky, dark pine teal blue at center behind where white lettering will be added later, a scattering of beautiful subtle tiny twinkling stars with faint Milky Way and a delicate small slender crescent moon at around x 14%, y 28%. Midnight skies, soft turquoise horizon glow, moonlit mist and indigo shadows, with little golden lights from the cabin windows and a few cozy amber fireflies in the foreground. Maintain the premium painterly artwork's detail. The center of the night sky is clean and dark so that the white text added later will be legible. No text, no typography, no UI, no borders, no people, no products.
