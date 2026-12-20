# Windows 1.1.0.24 发布与验证记录（2026-12-20）

## 结果

- `pubspec.yaml` 的 Windows `version` 从 `1.1.0+23` 升为 `1.1.0+24`，`lib/app_version.dart` 的 `appVersionCode` 升为 24；`appVersionName` 保持 `1.1.0`。对外显示按新规则为 **1.1.0.24**。
- 修复「大师兄」片源：`windows/release/build.ps1` 原来以 `--dart-define=PUBLIC_BUILD=true` 构建，`enableOriginalSource=false`，Windows 版没有「大师兄」片源。现改为必带 `--dart-define-from-file=.local/original-defines.json` 并删除 `PUBLIC_BUILD=true`；文件缺失直接报错。构建后的 `data/app.so` 确认含 original-defines 三组值，和 Android 1.1.0.28 一致。
- 安装程序：`dist/Qingying-1.1.0-windows-x64-setup.exe`，28,959,821 字节，SHA-256 `505de8a10dc4577ac4aa75a6eaa5530871ae319ead1081659c555d3c49790d70`；`SHA256SUMS.txt` 104 字节；`THIRD-PARTY-NOTICES.txt` 1384 字节。构建输出原文件在 `build/windows/installer/1.1.0/`。
- GitHub Release：[`qingying-windows-v1.1.0-24`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-24)，id `489994618`，发布 `2026-12-20T12:18:06Z`，target `0a93a699ecff4a7be9bf30d19dbbd4be68a172db`，标题「清影 Windows 1.1.0.24」，设为 Latest；上传安装程序（API digest `sha256:505de8a10dc4577ac4aa75a6eaa5530871ae319ead1081659c555d3c49790d70`）、`SHA256SUMS.txt`、`THIRD-PARTY-NOTICES.txt`。安装程序未做代码签名（与历史 Windows 版一致）。

## 验证

- `flutter analyze` 无问题；`flutter test` 213 项通过、2 项跳过。
- `build/windows/x64/runner/Release/qingying.exe` 与安装程序的 `FileVersion`/`ProductVersion` 均为 `1.1.0+24`；`Get-AuthenticodeSignature` 为 `NotSigned`（预期）。
- 静默安装到 `build/verification/windows-24-install-test/app` 退出 0；安装后版本 `1.1.0+24`，启动 5 秒未退出且窗口标题「清影」；静默卸载退出 0，卸载后仅剩空目录并已清理。
- 构建前从 `.local/win-110/build/windows/x64` 复制 SHA-256 匹配的 `mpv-dev-x86_64-20261021-git-0b7ed67.7z` 与 `ANGLE.7z` 到 `build/windows/x64`，避免重建时的网络下载超时。
- 未在 Windows 上走完应用内下载→校验→运行安装程序的整条自升级流程；本轮验证为安装程序静默安装/启动/卸载与构建产物内容检查。
