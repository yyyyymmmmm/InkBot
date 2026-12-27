# InkBot 色彩主题

在「设置 → 外观 → 主题」中点选卡片即可应用。自然、纸墨、灵感三组共 29 项，第一项为 InkBot 默认。左右滑动对话预览或点按箭头可以跨组切换主题。只切换分类时，当前主题保持不变。

右上角的月亮和太阳切换整个应用的明暗模式，原先跟随系统时会改为手动选择。返回「外观」可以重新打开「跟随系统」。单独换主题时保留原有明暗模式、字号和照片背景。

## 实现约定

- [统一主题表](HermesKit/Theme/InkBotTheme.swift)按稳定标识关联分类、标题字形、气泡圆角及两套明暗色值。每组六色依次为页面、正文、对方气泡、本人气泡、面板和主要操作。
- [语义色](HermesKit/Theme/InkBotPalettes.swift)独立计算链接、次级文字、控件和状态色。浅色参考补做夜间版本，深色参考补做白天版本，优先保证聊天可读性。
- [选择页](App/Settings/Theme/InkBotThemePicker.swift)使用真实气泡预览。[插画](App/Resources/Assets.xcassets/ThemeCovers)按标识打包，手机和平板的空对话在有空间时展示。已有聊天背景、输入草稿和操作入口优先。
- 保留原版图标、系统字体缩放和聊天内容布局。移动端会话标题可使用衬线、圆体或粗体。桌面布局沿用自身的圆角设置。

## 参考与分类

以下名称对应 Stringers 风格卡。每套围绕 InkBot 的会话场景重新配色和绘制封面。

### 自然

| 主题 | 参考风格 | 标识 |
|---|---|---|
| 晨光 | Native | `native` |
| 象牙潮汐 | Ivory Tide | `ivory-tide` |
| 鸢尾 | Iris Keepsake | `iris-keepsake` |
| 羽毛图鉴 | Moulted Vane | `moulted-vane` |
| 悬挂剪纸 | Aubergine Mobile | `aubergine-mobile` |
| 丁香舷窗 | Lilac Windowseat | `lilac-windowseat` |
| 瓷海风图 | Porcelain Squall | `porcelain-squall` |
| 高窗微光 | Clerestory Glow | `clerestory-glow` |
| 水线以下 | Bilge Cutaway | `bilge-cutaway` |

### 纸墨

| 主题 | 参考风格 | 标识 |
|---|---|---|
| 黄油手记 | Butter Hatch | `butter-hatch` |
| 石板放映厅 | Poster Slate | `poster-slate` |
| 白瓷卡组 | Porcelain Deck | `porcelain-deck` |
| 亚麻钴蓝 | Linen Cobalt | `linen-cobalt` |
| 布脊书架 | Buckram Headband | `buckram-headband` |
| 玻璃底片 | Glassplate Nova | `glassplate-nova` |
| 红毡琴键 | Bushing Cloth | `bushing-cloth` |
| 铁胆墨书 | Irongall Envoi | `irongall-envoi` |
| 票根俱乐部 | Stub Club | `stub-club` |

### 灵感

| 主题 | 参考风格 | 标识 |
|---|---|---|
| 演出现场 | Stompbox Gig | `stompbox-gig` |
| 破晓拼贴 | Daybreak Collage | `daybreak-collage` |
| 绒线计数 | Tuft Tally | `tuft-tally` |
| 剪贴对白 | Gummed Prattle | `gummed-prattle` |
| 九格拼布 | Feedsack Ninepatch | `feedsack-ninepatch` |
| 终点快照 | Photofinish Lanes | `photofinish-lanes` |
| 云杉地层 | Spruce Strata | `spruce-strata` |
| 珐琅折页 | Enamel Foldout | `enamel-foldout` |
| 冰薄荷 | Icemint Contour | `icemint-contour` |
| 流釉 | Bisque Drip | `bisque-drip` |
