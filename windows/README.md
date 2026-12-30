# InkBot Windows 开发指南

产品行为以[三端统一标准](../docs/design/native-clients.md)为准，保留 WinUI 原生交互。

本页说明同一仓库中的 Windows 工程。Apple 客户端版本见 [CHANGELOG](../CHANGELOG.md)。Windows 发布包及更新源需要独立验收。

## 构建桌面应用

在 Windows 上准备 PowerShell 7、.NET 9 SDK 和 Windows SDK。以下命令从仓库根目录运行。脚本会替换同架构的已有构建目录和 ZIP，请先保存需要保留的产物。

```powershell
pwsh windows/scripts/build.ps1 -Arch x64
```

构建 ARM64 时将 `x64` 改为 `arm64`。脚本先执行核心方案的非 E2E 测试，再发布自包含的 Release 应用。成功后可运行 `windows/build/InkBot-x64/InkBot.exe`，分发候选位于 `windows/build/InkBot-x64.zip`。本地数据目录沿用兼容标识。

若只需验证核心逻辑，运行以下命令。

```powershell
dotnet test windows/InkBot.sln --filter "Category!=E2E"
```

## 可选的打包检查

以下步骤对已构建的目录生成未签名 MSIX，并解包核对内容。它不会安装应用或更改证书信任。

```powershell
pwsh windows/scripts/pack-msix.ps1 -Publish windows/build/InkBot-x64 -Arch x64
```

输出位于 `windows/build/msix/InkBot-x64-unsigned.msix`。安装前须另外完成签名及目标设备的安装验证。发布前核实安装脚本、更新检查和下载地址是否指向预期的发行仓库。

## 验收范围

- 客户端插件管理页应能识别 InkBot 插件。Apple 客户端的提示词部署界面不属于本次 Windows 验收范围。
- 本地网关使用[隔离测试数据](ci/fixtures/README.md)。核对[输入框自适应](tests/direct-composer/README.md)、[讲述人焦点](ci/narrator-chat/README.md)及[通知静默状态](ci/toast-quiet.md)时，分别记录自动检查与真实桌面观察结果。
- 引入数学渲染资源时核对[第三方来源与许可](src/Hermes.Math/THIRD-PARTY.md)。保留项目[贡献规范](../CONTRIBUTING.md)和[安全报告要求](../SECURITY.md)。
