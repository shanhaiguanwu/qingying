# Windows 1.1.0.25 发布与验证记录（2026-12-20）

## 结果

- `pubspec.yaml` 的 Windows `version` 从 `1.1.0+24` 升为 `1.1.0+25`，`lib/app_version.dart` 的 `appVersionCode` 升为 25；对外显示 `1.1.0.25`。
- 本版同步 Android 1.1.0.29 的「继续观看按进度后台补帧」及删除观看记录同步删帧。
- 安装程序：`dist/Qingying-1.1.0-windows-x64-setup.exe`，28,963,404 字节，SHA-256 `dab16a3ef255b6ca6517bc7b93da968db60802035a2ca1b246388d721ff86ee4`；`SHA256SUMS.txt` 104 字节；`THIRD-PARTY-NOTICES.txt` 1384 字节。
- GitHub Release：[`qingying-windows-v1.1.0-25`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-25)，id `490059787`，发布 `2026-12-20T13:43:38Z`，target `8b307b3fbbe2eb375979e945bb5add453b0582bb`，标题「清影 Windows 1.1.0.25」。

## 验证

- `flutter analyze`：无问题。`flutter test`：218 项通过、2 项跳过。
- `build/windows/x64/runner/Release/qingying.exe` 与安装程序 ProductVersion 均为 `1.1.0+25`；`Get-AuthenticodeSignature` 为 `NotSigned`（预期）；`data/app.so` 含 original-defines。
- 静默安装到 `build/verification/windows-25-install-test/app` 退出 0；安装后 `qingying.exe` `FileVersion`/`ProductVersion` 均为 `1.1.0+25`，启动 5 秒未退出且窗口标题「清影」；静默卸载退出 0（仅剩空目录已清理）。
- 桌面快捷方式：`windows/release/Qingying.iss` 的 `[Icons]` 有 `{autodesktop}\清影`（提交 `fcb1d93`）；重装 1.1.0.25 到原默认目录后 `C:\Users\48163\Desktop\清影.lnk` 已恢复，指向 `C:\Users\48163\AppData\Local\Programs\Qingying\qingying.exe`。
- 未在 Windows 上走完整应用内自升级流程。
