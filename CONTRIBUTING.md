# 参与 InkBot 开发

先阅读[行为准则](CODE_OF_CONDUCT.md)、[架构说明](docs/ARCHITECTURE.md)和[项目许可](LICENSE)。提交问题时注明平台、版本、复现步骤、预期和实际结果。每次变更说明影响范围、兼容性、已执行的测试和未验证的场景。

## 本地验证

使用 `xcrun simctl list devices available` 选择独立测试模拟器。打开 Xcode 时先按 [README](README.md) 生成工程，避免保留已删除的源文件引用。

```sh
scripts/build.sh test "$SIMULATOR_ID"
python3 scripts/lint-check.py
python3 .github/scripts/leak_check.py
```

界面测试使用 `HermesHQNativeUI` 方案。欢迎页可运行 `OnboardingLocalizationTests`，主要导航可运行 `InkBotNavigationTests` 中的演示用例。依赖网关的用例使用 `scripts/fixtures/` 中的本地服务。请勿在已登录个人账号的模拟器上运行重置账号的测试。

处理旧协议、缓存键、URL Scheme 或跨设备同步数据时，补充旧数据回读和账户切换测试。新增依赖或图形时记录来源及许可。涉及界面的提交附上演示数据截图，按[视觉规范](docs/InkBot-视觉设计规范.md)检查字号、深浅色和辅助功能。

## 隐私与反馈

只使用虚构的内容、账号、主机和路径。提交前检查附件、截图、日志及元数据，自动检查无法覆盖所有内容。敏感问题按[安全反馈流程](SECURITY.md)私下报告。

本地网关测试默认加载仓库内 `windows/ci/fixtures` 的基础脚本。已有独立测试目录时可指定 `HQN_FIXTURE_DIR`，或将 `HQN_REF` 设为包含 `scripts` 的参考工程目录。运行端到端脚本前请传入独立测试模拟器的 UDID。部分脚本也接受 `HQ_SIM`。
