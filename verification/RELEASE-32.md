# Android 1.1.0.32 发布与验证记录（2026-12-21）

> **后续更正（2026-12-21）**：本页 Android 1.1.0.32 包漏传 `--dart-define-from-file=.local/original-defines.json`，`hasPrimaryConfig=false`，「大师兄」片源缺失，设置页没有「大师兄优先」开关。这是发布错误；Android 1.1.0.33 已带该参数重新构建并恢复大师兄为默认片源，详见 [RELEASE-33.md](RELEASE-33.md)。Windows 1.1.0.28 安装包不受影响（已含 original-defines）。

## 结果

- 源码：`main` 最新提交 `c1deaf24f4f23238b5084da66dc5865f01abedea`（`main = origin/main`）。本轮在其上仅将 `android/version.properties` 的 `VERSION_CODE` 从 31 升为 32、`lib/app_version.dart` 的 `androidAppVersionCode` 同步为 32，并同步 Windows 版本与发布文档，未改动应用逻辑。
- 本版内容：包含最新 `main` 的播放页“标记广告”本地记录、HLS 广告过滤规则更新（编号短卷与独立短广告卷隔离）等全部改动。构建时未传 `--dart-define-from-file`（漏传 original-defines，缺陷），也未传 `PUBLIC_BUILD`。
- APK：`dist/release-32-28/qingying-1.1.0-32-release.apk`，107,732,377 字节，SHA-256 `d58b43ba1603517e9c9b28e6caed8510486ac0a6f99bc8302352628667181696`；同名 `.sha256` 97 字节。
- 构建命令：`flutter build apk --release`。
- GitHub Release：[`qingying-v1.1.0-32`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-32)，id `490670776`，标题「清影 Android 1.1.0.32」，tag 指向 `df78ef3970a59bcc419b3321391562a3086176d7`，非草稿、非预发布，设为 Latest。发布后从 GitHub 重新下载 APK 与 `.sha256`：APK 字节与本地一致，摘要与 `.sha256` 及 API `digest` 一致。

## 验证

- `flutter test --reporter expanded`（版本号提升前后各一次）：均为 **228 项通过、2 项跳过**。跳过的 2 项均与本地原片源配置有关：`test/public_build_test.dart` 在 `enableOriginalSource` 为真时跳过，`test/session_test.dart` 的混合片源测试在 `hasPrimaryConfig` 为假时跳过。
- `flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart`：通过（1 项）。
- `flutter analyze lib test integration_test`：`No issues found!`。全量 `flutter analyze` 会对 `docs/归档/检查记录/` 下 5 个历史 Dart 抽检脚本报 29 条 warning/info（2 个 `unused_import`、其余为 `print`、命名等风格提示），均为既有归档脚本，非应用源码，本轮未改动。
- Android 集成测试：`flutter test integration_test/app_test.dart -d emulator-5554` 在 Medium_Phone（Android 17 / API 37，x86_64，4 GB 内存）上 **2 项全部通过**（真实目录/在线播放/收藏/历史/原生离线缓存；HLS 与 AES 离线播放及 DLNA 请求），耗时约 31 秒。测试使用 `verification/fixture-server.cjs`（18765）与 `verification/hls-server.cjs`（18766）本地夹具。
- APK 元数据（`aapt dump badging`）：`app.qingying.qingying`，versionName `1.1.0`，versionCode `32`，minSdk 24，targetSdk 36，native-code 含 arm64-v8a、armeabi-v7a、x86_64。
- 签名（`apksigner verify --verbose --print-certs`）：v2 通过，1 个签名者，证书 SHA-256 `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae`。该证书只与更早的 20/21 版相同，**与 26–30 版的 `9281b4df…` 不同，属于签名错误**；已安装 26–30 版的设备无法覆盖安装。见 [ANDROID-SIGNING-INCIDENT-20261221.md](ANDROID-SIGNING-INCIDENT-20261221.md)。`zipalign -c -P 16 -v 4`：`Verification successful`。
- 三个 ABI 的 `libapp.so` 均含“标记广告”/`markAd` 字符串，但**不含** `.local/original-defines.json` 的三组值——这是缺陷：`hasPrimaryConfig=false`，退化为纯多源直连，缺失「大师兄」片源。已由 1.1.0.33 修复。
- 模拟器实测：`adb install -r` 成功；`am start -W` 冷启动 `Status: ok / COLD / TotalTime: 2065`，`topResumedActivity` 为 `app.qingying.qingying/.MainActivity`，进程存活；首页真实目录正常加载，“我的 → 更新”显示“已是最新版本 1.1.0.32”。截图：`dist/release-32-28/android-release-home.png`、`android-release-mine.png`、`android-release-mine-bottom.png`。
- 未做：未在真机上覆盖安装旧版，未走完整应用内下载安装升级流程，未做真实片源在线播放验收。

## 构建过程说明

- 首次用 `flutter build apk --release --no-pub` 失败于 `compileReleaseJavaWithJavac`：生成的 `GeneratedPluginRegistrant.java` 仍注册了 `dev.flutter.plugins.integration_test.IntegrationTestPlugin`，但该插件未进入 release 依赖。改用不带 `--no-pub` 的 `flutter build apk --release` 重新生成注册文件后构建成功，属于本机构建缓存状态，无需改项目源码。
- 另一次带 `--dart-define-from-file=.local/original-defines.json` 的尝试在构建完成前被主动取消，未归档；正式包只来自无该参数的构建。该决定是错误的，1.1.0.33 已改为带参数构建。
