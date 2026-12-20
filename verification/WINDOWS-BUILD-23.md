# Windows 1.1.0+23 本地构建记录（2026-12-20）

## 结果

- 在 `e2779a4`（片源配置导出 / 导入）之后，将 `pubspec.yaml` 的 `version` 从 `1.1.0+22` 升为 `1.1.0+23`，`lib/app_version.dart` 的 `appVersionCode` 从 22 升为 23。Android 保持 `1.1.0 (26)`，未改。
- 安装程序：`build/windows/installer/1.1.0/Qingying-1.1.0-windows-x64-setup.exe`，28,924,443 字节，SHA-256 `017f9ca9ff3d4f45cf0f9fe83a7216e1343ad7af211308f92ce6803752589fc7`。
- `SHA256SUMS.txt` 104 字节，内容为 `<上述摘要>  Qingying-1.1.0-windows-x64-setup.exe`；`THIRD-PARTY-NOTICES.txt` 1384 字节。本地归档副本在 `dist/`。
- 安装程序未进行代码签名（与 Windows 1.0.0 发行说明一致）。本次为本地构建，**未上传 GitHub Release / 未创建 tag**。

## 验证

- `flutter analyze`：无问题。`flutter test --no-pub --reporter expanded`：211 项通过、2 项跳过。
- `build/windows/x64/runner/Release/qingying.exe` 的 `FileVersion`/`ProductVersion` 均为 `1.1.0+23`；安装程序 `ProductVersion` 为 `1.1.0+23`。
- 静默安装到 `build/verification/windows-23-install-test/app` 退出 0，安装后的 `qingying.exe` 版本为 `1.1.0+23`，启动 3 秒未提前退出，静默卸载退出 0。
