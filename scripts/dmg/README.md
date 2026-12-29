# Mac 安装盘（DMG）墨白布局

构建 9 起使用的安装窗口布局：浅色波浪背景、左侧 InkBot、右侧 Applications、中间箭头与「将 InkBot 拖到「应用程序」」说明。

- `layout.py`：在已挂载的可写卷（卷名必须是 `InkBot`）写入 `.background/background.tiff`、`Applications` 软链和 `.DS_Store` 图标位置。图标位置 (162, 131) 与 (517, 131)，图标 128，画布 680×378。依赖 `pip install ds-store mac-alias`。
- `background.tiff`：680×378 背景原图，含波浪、箭头和中文说明。

## 出包步骤

1. 用 `hdiutil convert` 把现有 DMG 转成可写（UDRW）副本，挂到 `/Volumes/InkBot`。
2. 替换 `InkBot.app` 为已签名的目标版本。
3. 运行 `python3 layout.py /Volumes/InkBot` 写入初始布局。
4. 用仓库里的 `inkbot-dmg-finder-bind.applescript` 在 Finder 里对这个可写卷显式设置一次背景：`open /Volumes/InkBot` 后运行 `osascript scripts/dmg/inkbot-dmg-finder-bind.applescript`。Finder 会把当前卷内背景文件的可解析别名写回 `.DS_Store`；只复制旧 `.DS_Store` 或只跑 layout.py 时，换卷后背景不会显示（白底）。
5. 关闭窗口，卸载卷，用 `hdiutil convert -format UDZO` 封成只读 DMG。
6. 重新挂载并打开 Finder 核对：背景、箭头、说明文字都显示才算通过；再用 `codesign --verify --deep --strict` 核对应用签名。

校验值和构建版本要一起核对，避免把白底版本当成品发出。
