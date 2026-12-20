# Android 1.1.0+27 发布与验证记录（2026-12-20）

## 结果

- 在 `fbe6ff1` 之后，将 `android/version.properties` 的 `VERSION_CODE` 从 26 升为 27，`lib/app_version.dart` 的 `androidAppVersionCode` 从 26 升为 27；`VERSION_NAME`/`androidAppVersionName` 保持 `1.1.0`。Windows 保持 `1.1.0+23`，未改。
- APK：`dist/qingying-1.1.0-27-release.apk`，107,699,549 字节，SHA-256 `d22065c9d0fb583e3acca31973d2819c3c1f232a87e3397d0d798ba86f086d8b`；同名 `.sha256` 95 字节，内容为 `<上述摘要>  qingying-1.1.0-27-release.apk`。
- 构建输出原文件：`build/app/outputs/flutter-apk/app-release.apk`。
- GitHub Release：[qingying-v1.1.0-27](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-27)（id 489883877），标签指向 `47065a1`，非草稿、非预发布、已设为 Latest；两个资产均 uploaded，digest 与本地一致。

## 验证

- `flutter analyze`：无问题。`flutter test --no-pub --reporter expanded`：211 项通过、2 项跳过。
- `aapt dump badging`：`app.qingying.qingying`，`versionName=1.1.0`，`versionCode=27`，minSdk 24，targetSdk 36，native-code `arm64-v8a` `armeabi-v7a` `x86_64`。
- `apksigner verify --verbose --print-certs`：v2 通过，1 个签名者，证书 `CN=Qingying Release 2026, O=Qingying, C=CN`，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，与 2026-10-23 固定签名一致。
- `zipalign -c -P 16 -v 4`：`Verification successful`。
- 未在设备上安装测试。
