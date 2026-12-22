# Android 1.1.0.38 与 Windows 1.1.0.33 发布记录（2026-12-22）

## 同步内容

- 本地先快进同步 GitHub `main` 的 `41722a9`（跨平台统一 HLS 下载计划）和 `c1cc1fb`（清晰度与画质规划文档）；发布提交为 `cfcec0e0fdd9a8a2af7b388a2b5504cedf3c734a`，仅将 Android 构建号 37→38、Windows 32→33。
- `41722a9`：新增共享 `lib/data/hls_manifest.dart` 与 Android `HlsPlanDownloader.kt`；下载计划包含媒清单、变体、AES、初始化和字节范围信息；桌面下载器复用共享模型。支持 Android HLS 计划恢复、跳过分片续传和损坏分片重取。
- `c1cc1fb` 仅新增清晰度/渲染画质规划及验收文档，文档明确为**待实施**；本版不包含手选清晰度或 mpv 画质档位功能。

## 发布物

- Android：[`qingying-v1.1.0-38`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-38)，Release id `492798689`，发布于 `2026-12-22T12:25:31Z`，非草稿、非预发布。`dist/release-38-33/qingying-1.1.0-38-release.apk`：108,338,997 字节，SHA-256 `1e504f88602e2814cd665c86c922127089d660a08592f50793f4d1afdb13bee7`；附同名 `.sha256`。
- Windows：[`qingying-windows-v1.1.0-33`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-33)，Release id `492800120`，发布于 `2026-12-22T12:25:46Z`，非草稿、非预发布，为仓库 Latest。`dist/release-38-33/Qingying-1.1.0-windows-x64-setup.exe`：28,996,833 字节，SHA-256 `54088f636c468c97e1b2e1f174173abc8407a399503c8c229bb0ea6c090ad96f`；另附 `SHA256SUMS.txt`（104 字节）和 `THIRD-PARTY-NOTICES.txt`（1,384 字节）。
- 两个 tag 均指向 `cfcec0e0fdd9a8a2af7b388a2b5504cedf3c734a`。上传后 GitHub API 回读：五个资产 `state=uploaded`，大小和 sha256 digest 与本地一致；Windows Release 为 Latest。

## 验证

- 同步后主工作区：`flutter analyze lib test integration_test` 无问题，`flutter test` **275 项通过、2 项跳过**。干净发布提交 `cfcec0e` 上重复全量分析/测试，同样通过。
- 新 HLS 专项：`test/hls_manifest_test.dart` + `test/desktop_downloads_test.dart` 共 **9 项通过**，覆盖变体清单/加密与字节范围/下载计划 JSON 往返、Windows AES 缓存、失败后续传、损坏分片重取和任务恢复。
- Android 16 / API 36 独立模拟器：同步后的 `integration_test/app_test.dart` 三项全部通过（20 秒）：普通在线/离线缓存，HLS/AES 点播缓存完成，Android HLS 下载计划恢复并重新获取损坏分片。首次运行因 AVD 默认 320×640 视口导致点击测试列表未命中；设置 1080×1920/420dpi 正常手机视口后全量复跑三项通过，失败环境记录未掩盖。
- Android 正式 APK 校验：`aapt2` 确认 `app.qingying.qingying`、versionName `1.1.0`、versionCode `38`、minSdk 24、targetSdk 36，`arm64-v8a`/`armeabi-v7a`/`x86_64`；`apksigner` V2 通过，证书 SHA-256 为固定指纹 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16` 退出 0；`verify-full-release.py` 通过三个 ABI 的本地片源参数、签名配置及 ZIP CRC 校验。正式 APK 已覆盖安装到模拟器，`versionCode=38`，`app.qingying.qingying/.MainActivity` 正常前台，无 `FATAL EXCEPTION`，首页真实片源可见。
- Windows 33：安装程序与 `qingying.exe` ProductVersion `1.1.0+33`，均 `NotSigned`（沿用未代码签名发布）；`data/app.so` 的本地源参数检查 2/2 通过。本机从 1.1.0.32 静默原地升级退出 0，注册表 DisplayVersion 变为 `1.1.0+33`；安装后的 `qingying.exe` 与干净构建同摘要（`3d1709a6392acf27a8be72f0b46d6cf4ed0dfc9a219688a8f3a4f697946aa197`），启动窗口「清影」且 Responding；升级前后数据库备份，升级后 `user_version=4`、`integrity_check=ok`，收藏/历史/广告标记计数保持 0。

## 限制

- 未在实体 Android 手机执行 37→38 覆盖升级；Android 验证使用 API 36 独立模拟器。Windows 执行了 32→33 本机升级与启动，但没有执行卸载（避免移除用户安装），也没有做真实片源在线下载全流程的额外人工验收。
- 全新 `flutter test` 在主工作区先运行通过；之后在干净发布提交上再次全量执行通过。没有新增未通过的代码测试。清晰度手选、CAS/FSR 画质档位是待实施规划，不属于本版验收范围。

## 证据

- [HLS 同步与 38/33 发布检查记录](../docs/归档/检查记录/2026-12-22-HLS下载同步与38-33发布/)
- [发布更新记录](RELEASE-UPDATES.md)
