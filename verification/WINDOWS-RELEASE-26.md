# Windows 1.1.0.26 发布与验证记录（2026-12-20）

## 结果

- `pubspec.yaml` 的 Windows `version` 从 `1.1.0+25` 升为 `1.1.0+26`，`lib/app_version.dart` 的 `appVersionCode` 升为 26；对外显示 `1.1.0.26`。
- 本版同步 Android 1.1.0.30 的直连源清理与超时修复。
- 安装程序：`dist/Qingying-1.1.0-windows-x64-setup.exe`，28,963,317 字节，SHA-256 `320ec5f1e3716bacda30716ab28f4a428bb34ca94b3a62a10ccd86c4754848fc`；`SHA256SUMS.txt` 104 字节；`THIRD-PARTY-NOTICES.txt` 1384 字节。
- GitHub Release：[`qingying-windows-v1.1.0-26`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-26)，id `490091793`，发布 `2026-12-20T14:23:23Z`，target `8d290c135b7108a810b0d0e0acf02bf16864645d`，标题「清影 Windows 1.1.0.26」。

## 验证

- `flutter analyze`：无问题。`flutter test`：219 项通过、2 项跳过。
- `build/windows/x64/runner/Release/qingying.exe` 与安装程序 ProductVersion 均为 `1.1.0+26`；`Get-AuthenticodeSignature` 为 `NotSigned`（预期）；`data/app.so` 含 original-defines 且已不含 4 个失效域名。
- 从 Windows 1.1.0.25 原默认目录覆盖安装退出 0；安装后 `qingying.exe` `FileVersion`/`ProductVersion` 为 `1.1.0+26`，桌面 `清影.lnk` 指向默认目录，启动的窗口标题「清影」。
- 未在 Windows 上走完整应用内自升级流程。
