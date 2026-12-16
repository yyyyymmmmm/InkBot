# InkBot Windows 开发指南

本页对应客户端 v1.0.8（构建 5）的源码快照。版本号用于定位 Apple 客户端和同一提交中的 Windows 工程。Windows 发布包及更新源需要独立验收。

## 构建桌面应用

在 Windows 上准备 PowerShell 7、.NET 9 SDK 和 Windows SDK。以下命令从仓库根目录运行。脚本会替换同架构的已有构建目录和 ZIP，请先保存需要保留的产物。

```powershell
pwsh windows/scripts/build.ps1 -Arch x64
```

构建 ARM64 时将 `x64` 改为 `arm64`。脚本先执行核心方案的非 E2E 测试，再发布自包含的 Release 应用。成功后可运行 `windows/build/HermesHQ-x64/HermesHQ.exe`，分发候选位于 `windows/build/HermesHQ-x64.zip`。工程和文件名沿用上游兼容标识。

若只需验证核心逻辑，运行以下命令。

```powershell
dotnet test windows/HermesHQ.sln --filter "Category!=E2E"
```

## 可选的打包检查

以下步骤对已构建的目录生成未签名 MSIX，并解包核对内容。它不会安装应用或更改证书信任。

```powershell
pwsh windows/scripts/pack-msix.ps1 -Publish windows/build/HermesHQ-x64 -Arch x64
```

输出位于 `windows/build/msix/HermesHQ-x64-unsigned.msix`。安装前须另外完成签名及目标设备的安装验证。发布前核实安装脚本、更新检查和下载地址是否指向预期的发行仓库。

## 验收范围

- 客户端插件管理页应能识别 InkBot 插件。Apple 客户端的提示词部署界面不属于本次 Windows 验收范围。
- 本地网关使用[隔离测试数据](ci/fixtures/README.md)。核对[输入框自适应](tests/direct-composer/README.md)、[讲述人焦点](ci/narrator-chat/README.md)及[通知静默状态](ci/toast-quiet.md)时，分别记录自动检查与真实桌面观察结果。
- 引入数学渲染资源时核对[第三方来源与许可](src/Hermes.Math/THIRD-PARTY.md)。保留项目[贡献规范](../CONTRIBUTING.md)和[安全报告要求](../SECURITY.md)。
