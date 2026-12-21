# Android 1.1.0.33 恢复大师兄片源与发布记录（2026-12-21）

> **后续更正（2026-12-21）**：本页所说的“签名与既有版本一致”不成立。复核确认 1.1.0.33 使用早先的 `fa11be18…` 证书，而 1.1.0.26–1.1.0.30 使用 `9281b4df…` 证书；已安装 26–30 版的设备覆盖安装 1.1.0.33 会被 MIUI 拒绝（安装失败 -7，签名不同）。本包内的「大师兄」片源配置正确，但该 APK 不可作为 26–30 版的覆盖升级包。用户决定暂不重新打包，恢复要求见 [ANDROID-SIGNING-INCIDENT-20261221.md](ANDROID-SIGNING-INCIDENT-20261221.md)。

## 背景

用户反馈 Android 1.1.0.32 发布后没有「大师兄」片源。复查确认：32 的公开 APK 三个 ABI 的 `libapp.so` 均不含 `.local/original-defines.json` 的三组值，`hasPrimaryConfig=false`，退化为纯多源直连；「我的」页没有「大师兄优先」开关，首页右上显示「多源直连」。

原因：上一轮发布时误把公开发行版当作不带本地配置的多源直连构建，主动去掉了 `--dart-define-from-file=.local/original-defines.json`（还在 README 中写入了错误说法）。这违背了「大师兄为默认片源」的既有要求与构建约定（RELEASE-29/30 的 Android 构建命令均带该参数；`windows/release/build.ps1` 注释也写明 Android release build 同样带该参数）。本轮一并检查：1.1.0.30、1.1.0.31 的公开 APK 也不含 original-defines。

## 修复

- 更正 README 与发布约定：Android 和 Windows 正式包都必须带 `--dart-define-from-file=.local/original-defines.json` 构建；缺少该参数时 `hasPrimaryConfig=false`，会丢失大师兄片源。
- 仅将 Android 构建号 32→33：`android/version.properties` 的 `VERSION_CODE=33`、`lib/app_version.dart` 的 `androidAppVersionCode = 33`；Windows `1.1.0+28` 本就含 original-defines，不做改动。
- 构建命令：`flutter build apk --release --dart-define-from-file=.local/original-defines.json`（不带 `--no-pub`，避免上轮遗留的 `GeneratedPluginRegistrant.java` 缓存问题）。

## 结果

- 源码基线：`main` 的 `f5df600`（与 `c1deaf2` 的源码一致，仅文档与构建号变化）。
- APK：`dist/release-33/qingying-1.1.0-33-release.apk`，107,978,137 字节，SHA-256 `749a294d6e86700488af8b9e86f9a1c8055d670597254ecdcc60acc338c5f47f`；同名 `.sha256` 97 字节。
- GitHub Release：[`qingying-v1.1.0-33`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-33)，id `490754726`，标题「清影 Android 1.1.0.33」，tag 指向 `c213b6a11995088073e82a4db271652208d59d9d`，非草稿、非预发布，设为 Latest，发布于 `2026-12-21T05:43:32Z`。
- 发布后从 GitHub 重新下载 APK 与 `.sha256`（`build/verification/release-public-33/`）：APK 字节与本地归档一致，SHA-256 与 `.sha256` 及 API `digest` 一致；`.sha256` 文件 digest `67f38853b89d1a780c9a15e287e51a20b77e593e2e44cbc61fe753ff4fb006a7`。
- 已在缺陷版 1.1.0.32 的 Release 页面正文顶部加注：缺少「大师兄」片源，请改用 1.1.0.33 覆盖安装；32 的资产与标签未改动。

## 验证

- `flutter test --reporter expanded`：**228 项通过、2 项跳过**；`flutter analyze lib test integration_test`：`No issues found!`。
- `aapt dump badging`：`app.qingying.qingying`，versionName `1.1.0`，versionCode `33`，minSdk 24，targetSdk 36，native-code 含 arm64-v8a、armeabi-v7a、x86_64。
- `apksigner verify --verbose --print-certs`：v2 通过，1 个签名者，证书 SHA-256 `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae`。该证书只与更早的 20/21 版相同，**与 26–30 版的 `9281b4df…` 不同，属于签名错误**。`zipalign -c -P 16 -v 4`：`Verification successful`。
- 三个 ABI 的 `libapp.so` 均含 original-defines 三组值（`ORIGINAL_SIGN_MD5`、`ORIGINAL_APK_LENGTH`、`ORIGINAL_RSA_KEY_B64`）。
- 模拟器（Medium_Phone，Android 17 / API 37，x86_64，4 GB）：从已安装的 1.1.0.32 执行 `adb install -r` 覆盖安装成功（两者同为 `fa11be18…` 证书），`dumpsys package` 显示 versionCode=33、versionName=1.1.0；`am start -W` 冷启动 `Status: ok / COLD / TotalTime: 3159`。首页右上显示「大师兄 · 多源补充」，并加载到大师兄的推荐列表；「我的」页出现「大师兄优先」开关且默认开启（蓝色、滑块在右）。截图：`dist/release-33/android-release-33-home.png`、`dist/release-33/android-release-33-mine.png`。该模拟器覆盖成功不能证明可从 26–30 版升级；真机实测 26–30 版安装 1.1.0.33 报 -7 签名不同。
- 未做：未在真机上安装；未做真实片源在线播放验收；未重新运行 Android 集成测试（1.1.0.32 上已通过，本轮只改构建号与 define，不涉及应用逻辑）。
