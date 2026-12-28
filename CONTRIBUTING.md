# 参与 InkBot 开发

本指南适用于公开的 InkBot 客户端仓库。开始前请阅读[行为准则](CODE_OF_CONDUCT.md)、[架构说明](docs/ARCHITECTURE.md)和[项目许可](LICENSE)。涉及漏洞、账号或凭据时，先按[安全报告流程](SECURITY.md)处理。

## 选择验证路径

| 改动范围 | 最少应核对的行为 |
| --- | --- |
| 会话、资料库、网关协议 | 旧数据回读、断线重连、切换账号后清除旧状态 |
| 智能体、插件、提示词 | 明确目标档案、只读权限、提交前内容变化、回读及恢复 |
| 启动、外观、导航 | 深浅色、大字号、减弱动态效果、iPhone 和 iPad 分栏 |
| Windows | [本地构建、核心测试与桌面验收](windows/README.md) |

## Apple 客户端

从仓库根目录运行。先按[环境说明](README.md)准备 Xcode、XcodeGen 和 Swift 依赖。使用独立测试模拟器。重置账号的测试会清除本地登录状态，不要使用存有个人资料的模拟器。

```sh
xcrun simctl list devices available
```

将下方占位符替换为目标模拟器的 UDID。构建脚本会重新生成工程，并复制仓库中的依赖锁文件。

```sh
SIMULATOR_ID="<UDID>"
scripts/build.sh test "$SIMULATOR_ID"
python3 scripts/lint-check.py
python3 .github/scripts/leak_check.py
git diff --check
git diff --cached --check
```

单元测试与界面测试分开执行。界面测试在 Xcode 中选择 `InkBotUI` 方案，在测试导航器中运行 `OnboardingLocalizationTests` 或 `InkBotNavigationTests` 的相关用例。构建失败时先检查 `build/last-test.log` 和 Xcode 版本。

部分 `scripts/fixtures/` 脚本复用[仓库内的网关模拟服务](windows/ci/fixtures/README.md)。支持路径覆盖的脚本会读取 `HQN_FIXTURE_DIR` 或 `HQN_REF`。使用前检查目标脚本的路径解析和启动参数。可参考[断线与压缩场景](scripts/fixtures/lost-send-gateway-README.md)。

## 提交与复核

1. 从最新的 `main` 创建主题分支，保持一次提交围绕一个可验证的变更。修改工程配置时编辑 `project.yml`，再用 XcodeGen 生成工程。
2. 用虚构数据复现问题，写明触发条件、预期和实际结果。涉及界面的改动按[视觉规范](docs/InkBot-视觉设计规范.md)附上演示截图。引入图形或依赖时记录来源、许可及分发条件。
3. 复核暂存区和附件。自动扫描无法覆盖截图、录音、二进制内容和元数据。不要提交网关地址、真实消息、签名材料或个人配置。
4. 在合并说明中列出影响平台、兼容性、验证命令与结果、未验证项和恢复方式。更新相关操作指南。提交后可用 `python3 .github/scripts/leak_check.py origin/main` 复查分支新增行。
