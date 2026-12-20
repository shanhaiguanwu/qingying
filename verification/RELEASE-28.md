# Android 1.1.0.28 发布与验证记录（2026-12-20）

## 结果

- Android `android/version.properties`：`VERSION_NAME=1.1.0`、`VERSION_CODE=28`；`lib/app_version.dart` 的 `androidAppVersionCode` 同步为 28。对外版本显示统一为点分数字 **`1.1.0.28`**，不再使用「（第 N 版）」括号说明；该规则记入 [RELEASE-UPDATES.md](RELEASE-UPDATES.md)。
- 修复「大师兄」片源消失：1.1.0.26、1.1.0.27 的本地重建漏掉 `--dart-define-from-file=.local/original-defines.json`，`hasPrimaryConfig=false`，`createProvider(directSource)` 退化为纯 DirectCatalog。1.1.0.25 的 `libapp.so` 包含三组 original-defines 值，26/27 不包含；1.1.0.28 以带该参数的命令构建，确认 `libapp.so` 包含三组值，设置页显示「大师兄优先」开关且已打开。
- 更新校验升级：改读 GitHub Releases API（过滤草稿、预发布及缺本平台资产），按构建号取最高稳定版；保留 GitHub asset 的 `sha256:` 摘要与大小，并在读取 `.sha256`、下载完成时分别比对；每次检查前重新从 `PackageManager` 读取当前版本并刷新显示；版本标签显示改为 `1.1.0.28`。
- APK：`dist/qingying-1.1.0-28-release.apk`，107,945,309 字节，SHA-256 `0363dfd312021b9ab1c449348f5e30541bea49a8526cc83e3c15abe486c35bdb`；同名 `.sha256` 95 字节。
- GitHub Release：[`qingying-v1.1.0-28`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-28)，id `489957167`，发布 `2026-12-20T11:28:56Z`，target `14dba233f8f4dd49ceb7668d0832c0bea7e6b6d8`，设为 Latest；附件 `qingying-1.1.0-28-release.apk`（API digest `sha256:0363dfd312021b9ab1c449348f5e30541bea49a8526cc83e3c15abe486c35bdb`）与 `qingying-1.1.0-28-release.apk.sha256`（95 字节）。

## 验证

- `flutter analyze`：无问题。`flutter test`：213 项通过、2 项跳过。
- `aapt dump badging`：`app.qingying.qingying`，versionName=`1.1.0`，versionCode=`28`，minSdk 24，targetSdk 36，native-code 含 arm64-v8a、armeabi-v7a、x86_64。
- `apksigner verify --verbose --print-certs`：v2 通过，1 个签名者，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`（固定值）。`zipalign -c -P 16 -v 4`：Verification successful。
- `classes.dex` 992,668 字节、1141 个类，含 `Lio/flutter/plugins/GeneratedPluginRegistrant;`；`lib/arm64-v8a/libapp.so` 含 original-defines 的三组值。
- 真机 `2ce4377b`（Xiaomi 24129PN74C / Android 17）：`adb install -r` 覆盖安装成功，`versionCode=28`、`versionName=1.1.0`、APK SHA-256 与上一致；`am start -W` 冷启动 `Status: ok / COLD / TotalTime: 149`，首页正常；「我的 → 大师兄优先」为打开状态；「我的 → 更新」显示「已是最新版本 1.1.0.28」。截图见 `docs/归档/检查记录/2026-12-20-手机无法打开-ADB/after-28-*`。
- 发布后 GitHub API 的资产 digest 与本地文件一致（记录见下）。未在真机重跑完整播放、下载或应用内自升级流程；未跑 Android 集成测试。

## 背景：27 版异常的恢复

- 18:13 的本地重建 27 包（107,683,165 字节，SHA-256 `85ade34c…`）缺 `GeneratedPluginRegistrant`，手机上黑屏无法打开；18:23 该包还覆盖了 GitHub 27 版附件（原 17:20 正式包为 107,699,549 字节，SHA-256 `d22065c9…`，`dist/qingying-1.1.0-27-release.apk`）。
- 已把 GitHub 27 版附件回填为原 `dist` 正式包 `d22065c9…` 并把 `.sha256` 一并恢复；27 Release 正文中的 SHA-256 与新回填附件一致。根目录 `qingying-1.1.0-27-release.apk` 仍是 85ade 坏包，不要使用。
- 完整 ADB 排查见 `docs/归档/检查记录/2026-12-20-手机无法打开-ADB/README.md`。
