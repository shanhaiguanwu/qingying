# Windows 1.1.0+22 发布与验证记录（2026-12-20）

## 结果

- 源码：`main` 提交 `76788bc` 后，将 `pubspec.yaml` 的 `version` 与 `lib/app_version.dart` 的 `appVersionCode` 同步升为 `1.1.0+22`；版本提交 `fbb75e10dad6408f0d37cd1adfc453490bf9f70a`。
- 安装程序：`build/windows/installer/1.1.0/Qingying-1.1.0-windows-x64-setup.exe`，28,914,579 字节，SHA-256 `420b90f5dc001e91ecddb5cf491b5fec285c5ef448a8d05875b5baea5fdbbe58`。
- `SHA256SUMS.txt`：104 字节，内容为 `<上述摘要>  Qingying-1.1.0-windows-x64-setup.exe`；`THIRD-PARTY-NOTICES.txt`：1384 字节。本地副本在 `dist/`。
- GitHub Release：`qingying-windows-v1.1.0-22`，标题「清影 Windows 1.1.0（第 22 版）」，非草稿、非预发布。
- 安装程序未进行代码签名（与 Windows 1.0.0 发行说明一致）。

## 验证

- `flutter analyze`：无问题。`flutter test --no-pub --reporter expanded`：206 项通过、2 项跳过（版本号从 21 升 22 后，`test/update_ui_test.dart` 两处硬编码“当前版本 1.1.0（21）”改为 `appVersionName`/`appVersionCode`，重跑全量通过）。
- `build/windows/x64/runner/Release/qingying.exe` 的 `FileVersion`/`ProductVersion`：`1.1.0+22`；安装程序 `ProductVersion`：`1.1.0+22`。
- 静默安装到 `build/verification/windows-22-install-test/app` 退出 0，安装后 `qingying.exe` 版本 `1.1.0+22`；启动 3 秒未提前退出；静默卸载退出 0。
- `Get-AuthenticodeSignature`：`NotSigned`（预期，无代码签名）。

## 构建说明

旧 `build/windows` 是 2026-10-25 遗留的 CMake 缓存（指向旧路径），已移入 `build/verification/windows-old-build-cache-20261220/`。第一次配置因下载 `mpv-dev-x86_64-20261021-git-0b7ed67.7z` 超时中断并把 `CMAKE_INSTALL_PREFIX` 留成 `C:/Program Files/qingying`；从 `.local/win-110` 复制 SHA-256 匹配的 mpv 和 ANGLE 归档、并把该前缀恢复为 `$<TARGET_FILE_DIR:qingying>` 后，`build.ps1` 成功生成安装程序。Inno Setup 7 从原 `.publish` 路径复制 `Setup.e32` 报 Access Denied，复制整个 InnoSetup 目录到 `C:\Temp\InnoSetup7` 后编译成功。
