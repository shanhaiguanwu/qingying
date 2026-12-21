# Windows 1.1.0.29 发布与验证记录（2026-12-21）

## 结果

- 源码基线：`main` 的 `045f8bbb45750aca611fa4958b6c669c397c3002`。本轮只把 Windows 构建号从 28 升为 29：`pubspec.yaml` 的 `version: 1.1.0+29`、`lib/app_version.dart` 的 `appVersionCode = 29`；Android 构建号独立从 33 升为 34。未修改应用逻辑。
- 安装程序：`dist/release-34-29/Qingying-1.1.0-windows-x64-setup.exe`，28,967,186 字节，SHA-256 `8db32d3e04c1b00089e9610dbb119a9339243c9b4e9acb8e3ba0527c5ee1cd93`；同目录 `SHA256SUMS.txt` 为 104 字节，内容为上述摘要加两空格和安装程序文件名；`THIRD-PARTY-NOTICES.txt` 为 1384 字节。
- 构建方式：使用 `windows/release/build.ps1 -Flutter .local/flutter-sdk/bin/flutter.bat -InnoSetup C:/Temp/InnoSetup7/ISCC.exe -VcRuntimeDirectory <VC143 CRT x64 目录>`；脚本内部以 `--release --dart-define-from-file=.local/original-defines.json` 构建 Windows 应用，将安装程序与校验/许可文件写入 `build/windows/installer/1.1.0/`，再把三份文件归档到 `dist/release-34-29/`。构建输出原始目录为 `build/windows/x64/runner/Release/`。
- GitHub Release：[`qingying-windows-v1.1.0-29`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-29)，id `491188823`，标题「清影 Windows 1.1.0.29」，tag 指向发布提交 `bbfd18a6bf5aa9e011f60961c9e03b844cb3fd46`，非草稿、非预发布，发布时间 `2026-12-21T12:39:04Z`，设为仓库 Latest。资产 `Qingying-1.1.0-windows-x64-setup.exe`（28,967,186 字节）、`SHA256SUMS.txt`（104 字节）、`THIRD-PARTY-NOTICES.txt`（1384 字节）均已上传；GitHub API 报告的 sha256 digest 与本地对应文件一致。

## 验证

- `flutter test`：228 项通过、2 项跳过；`flutter analyze lib test integration_test`：`No issues found!`。
- `build/windows/x64/runner/Release/qingying.exe` 的 `FileVersion` 与 `ProductVersion` 均为 `1.1.0+29`；安装程序的 `ProductVersion` 也为 `1.1.0+29`。
- `SHA256SUMS.txt` 与安装程序实际 SHA-256 一致。`Get-AuthenticodeSignature` 为 `NotSigned`（Windows 发行版未做 Authenticode 代码签名，与既有 Windows 发布一致）。
- `build/windows/x64/runner/Release/data/app.so`（9,421,704 字节）命中 `.local/original-defines.json` 的全部三组值（3/3）；未打印片源配置内容。安装后 `data/app.so` 与此文件 SHA-256 一致，确认打包内容包含「大师兄」本地混合片源配置。
- 隔离安装冒烟：静默安装到 `build/verification/windows-29-install-test/app`，Inno 日志确认 `Installation process succeeded`；安装后 `qingying.exe` 与 `data/app.so` 均与构建输出逐字节同摘要，卸载注册信息显示 `1.1.0+29`；安装程序按 `[Run]` 自动启动的测试进程 PID 30208 窗口标题为「清影」。停止该测试进程后运行测试目录的 `unins000.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART`，退出码 0，测试应用目录已删除。
- 验证前本机装有 Windows 1.1.0+26（`C:\Users\48163\AppData\Local\Programs\Qingying\`）。测试前备份了该卸载注册表键及桌面快捷方式；测试卸载后已导入原注册表备份并把快捷方式按原字节恢复。复核：注册表 DisplayVersion 回到 `1.1.0+26`、安装位置为原默认目录、原 `qingying.exe`/`unins000.exe` 仍在、桌面快捷方式目标为原安装路径且哈希与备份一致、测试创建的启动菜单快捷方式已移除、无遗留测试进程。**未覆盖或卸载用户原有 1.1.0+26。**

## 尚未验证

- 未在 Windows 上执行从旧版到 1.1.0.29 的原地覆盖升级，未走完整应用内自更新流程；未做真实片源在线播放或界面截图验收（片源配置已由包内二进制三组值命中确认）。
- 安装程序已作为 GitHub 正式版发布，但未做 Authenticode 代码签名，Windows SmartScreen 的首次运行提示取决于用户环境。

## 构建环境注记

- 使用仓库 `.local/pub-cache` 作为 `PUB_CACHE`，并通过既有插件目录联接解决 Windows 未启用 Developer Mode 时的 Flutter 插件注册；未提交 `.local`、安装包或构建缓存。
