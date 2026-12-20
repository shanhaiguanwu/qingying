# Android 1.1.0.29 发布与验证记录（2026-12-20）

## 结果

- `android/version.properties`：`VERSION_NAME=1.1.0`、`VERSION_CODE=29`；`lib/app_version.dart` 的 `androidAppVersionCode` 同步为 29。对外显示 `1.1.0.29`。
- 本版功能：首页「继续观看」没有缓存帧时，按观看记录的 `line/episode/positionMs` 后台补抓该进度的一帧（只限有观看记录的视频）；删除观看记录/清空历史同步删除帧。实现见 `lib/data/watch_frame_backfill.dart`，说明见 [WATCH-FRAME-BACKFILL.md](WATCH-FRAME-BACKFILL.md)。
- APK：`dist/qingying-1.1.0-29-release.apk`，107,961,693 字节，SHA-256 `52bd47f871804564d679b5e4126be1035696f2d02c10c5a07d604999974514c9`；同名 `.sha256` 95 字节。
- 构建命令：`flutter build apk --release --dart-define-from-file=.local/original-defines.json`（保留大师兄片源）。
- GitHub Release：[`qingying-v1.1.0-29`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-29)，id `490060198`，发布 `2026-12-20T13:45:20Z`，target `8b307b3fbbe2eb375979e945bb5add453b0582bb`，标题「清影 Android 1.1.0.29」，已设为 Latest。

## 验证

- `flutter analyze`：无问题。`flutter test`：218 项通过、2 项跳过。
- `aapt dump badging`：`app.qingying.qingying`、versionName=1.1.0、versionCode=29、minSdk24、targetSdk36。
- `apksigner verify --verbose --print-certs`：v2 通过，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16 -v 4` 通过；`libapp.so` 含 original-defines，`classes.dex` 992,668 字节、1141 类且含 GeneratedPluginRegistrant。
- 本轮 ADB 设备不在线，未做真机安装启动验证。
