# Windows 1.1.0.28 发布与验证记录（2026-12-21）

## 结果

- 源码：`main` 最新提交 `c1deaf24f4f23238b5084da66dc5865f01abedea`；`pubspec.yaml` 的 Windows `version` 从 `1.1.0+27` 升为 `1.1.0+28`，`lib/app_version.dart` 的 `appVersionCode` 升为 28；对外显示 `1.1.0.28`。
- 本版包含最新 `main` 的全部改动（播放页“标记广告”本地记录、HLS 广告过滤更新等）；安装包为本地混合版，包含「大师兄」片源。
- 安装程序：`dist/release-32-28/Qingying-1.1.0-windows-x64-setup.exe`，28,966,549 字节，SHA-256 `8de4543522e940372ed64e92821b93636743b46f7244fdb3ab508ac0df34edc8`；`SHA256SUMS.txt` 104 字节；`THIRD-PARTY-NOTICES.txt` 1384 字节。
- 构建命令：`pwsh -NoProfile -File .\windows\release\build.ps1 -Flutter D:\flutter\bin\flutter.bat -InnoSetup <Inno Setup 7.1.1 ISCC.exe> -VcRuntimeDirectory <VC143 CRT x64 目录>`；脚本内部调用 `flutter build windows --release --dart-define-from-file=.local/original-defines.json`。
- GitHub Release：[`qingying-windows-v1.1.0-28`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-28)，id `490669909`，标题「清影 Windows 1.1.0.28」，tag 指向 `df78ef3970a59bcc419b3321391562a3086176d7`，非草稿、非预发布。发布后从 GitHub 重新下载安装程序、`SHA256SUMS.txt` 与 `THIRD-PARTY-NOTICES.txt`：安装程序字节与本地一致，摘要与 `SHA256SUMS.txt` 及 API `digest` 一致。

## 验证

- `flutter test --reporter expanded`（版本号提升后）：228 项通过、2 项跳过。
- `build/windows/x64/runner/Release/qingying.exe` 的 `FileVersion`/`ProductVersion` 均为 `1.1.0+28`；安装程序 `ProductVersion` 为 `1.1.0+28`；`Get-AuthenticodeSignature` 为 `NotSigned`（预期，未代码签名）。
- `data/app.so` 含 `.local/original-defines.json` 的三组值（确认「大师兄」片源配置已打入）及“标记广告”字符串。
- 静默安装到 `build/verification/windows-28-install-test/app` 退出 0；安装后 `qingying.exe` 版本 `1.1.0+28`，启动后窗口标题「清影」、进程响应正常；桌面快捷方式「清影」指向该测试目录；静默卸载退出 0，安装目录与快捷方式均已清理。
- **发布资产复核（2026-12-21）**：从 GitHub Release `qingying-windows-v1.1.0-28` 重新下载 `Qingying-1.1.0-windows-x64-setup.exe`（SHA-256 `8de4543522e940372ed64e92821b93636743b46f7244fdb3ab508ac0df34edc8`，与本地归档一致），用该下载的安装程序静默安装到 `build/verification/windows-28-recheck/app`。安装后 `data/app.so`（9,421,704 字节，SHA-256 `3b7145bbf116d274006cb39ef735d675cd0245106f3d83c5920c02861d77e518`）与构建目录 `build/windows/x64/runner/Release/data/app.so` 哈希完全一致；在该安装文件的二进制中直接检索，确认包含 `ORIGINAL_SIGN_MD5`、`ORIGINAL_APK_LENGTH`、`ORIGINAL_RSA_KEY_B64` 三组 original-defines 对应的值（三组均命中），以及「大师兄优先」「大师兄 · 多源补充」「标记广告」文案。据此确认 Windows 1.1.0.28 发布包内已打入「大师兄」片源配置（`hasPrimaryConfig=true`，`usePrimary` 默认 true）。安装后的 `qingying.exe` `FileVersion`/`ProductVersion` 为 `1.1.0+28`，启动窗口标题「清影」；验证后静默卸载退出 0，安装目录与快捷方式已清理。
- 未在 Windows 上走完整应用内自升级流程；测试机未安装旧版，未做从 1.1.0.27 旧目录覆盖安装；未对 Windows 版界面做人工截图验收（片源在包内由上述二进制检索与哈希一致性确认）。
