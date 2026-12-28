# Apple 客户端发布流程

本流程用于公开仓库的 iPhone 和 iPad 未签名 IPA，以及 Apple 芯片 Mac 的 arm64 安装盘（本地 ad-hoc 签名、未公证）。Mac 安装盘布局素材见 [scripts/dmg](../scripts/dmg/README.md)；Windows 和网关插件分别构建、验证与发布。

## 确定版本

1. 核对 `project.yml` 中的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`，以及远端现有标签。已经发布的标签保持不变，后续修订发布新版本。
2. 更新版本记录、安装要求、已知限制和验证结果。用 `git diff --check` 和 `python3 .github/scripts/leak_check.py` 检查待发布内容，单独复核图形与元数据。
3. 从已合入主分支的干净源码构建。记录提交、工具链、依赖锁和签名模式。若文档稍后合并，核对最终标签与应用提交之间的差异仅涉及文档。

## 构建与打包

以下命令在干净的项目根目录执行。不要复用旧的 Payload 目录。生成的文件留在临时目录，避免将二进制提交到 Git。

```sh
set -eu
stage="$(mktemp -d)"
xcodegen generate
mkdir -p InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved InkBot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
xcodebuild -project InkBot.xcodeproj -scheme InkBot \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$stage/dd" -onlyUsePackageVersionsFromResolvedFile \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' DEVELOPMENT_TEAM='' ARCHS=arm64 build
app="$stage/Payload/InkBot.app"
mkdir -p "$stage/Payload"
ditto --norsrc --noextattr "$stage/dd/Build/Products/Release-iphoneos/InkBot.app" "$app"
plutil -p "$app/Info.plist"
lipo -archs "$app/InkBot"
printf '%s\n' "$stage"
```

核对显示名、版本、最低系统、`iphoneos`、`arm64` 和设备族 1、2。检查主程序、内嵌框架和扩展的签名，移除打包副本中仍存在的签名。确认没有描述文件、签名目录、调试包或测试数据。签名检查通过后执行以下命令。

```sh
version="$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$app/Info.plist")"
file="InkBot-$version-$build-$(git rev-parse --short=7 HEAD)-Unsigned.ipa"
(cd "$stage" && zip -qry -X "$file" Payload && unzip -tq "$file" && shasum -a 256 "$file" > "$file.sha256" && shasum -a 256 -c "$file.sha256")
```

## 发布与回退

- 确认目标仓库、访问范围和标签指向。先准备 Release 草稿，同时上传 IPA、Mac DMG 及各自的校验文件。发布说明写清签名要求、已测平台、未验证范围和失败的自动化任务。
- 发布后核对远端标签、提交、资产名称、大小与摘要。归档源码由 GitHub 按标签生成，不能用源码压缩包安装应用。
- 需要回退时，保留当前构建与诊断记录，核对上一版签名身份和本地数据兼容性，先在测试设备验证。客户端回退不恢复网关插件或用户档案。
