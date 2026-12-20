# Android 1.1.0.30 发布与验证记录（2026-12-20）

## 结果

- `android/version.properties`：`VERSION_NAME=1.1.0`、`VERSION_CODE=30`；`lib/app_version.dart` 的 `androidAppVersionCode` 同步为 30。对外显示 `1.1.0.30`。
- 本版改动：直连源清理与超时修复（`resourceSites` 只留 lzzyapi.com 量子与 apibfzy.com 暴风，删除失效备用地址及西瓜资源；connect 2s/receive 12s/send 2s，总 deadline 12s，host 并发，失败退避 5/10/20/40 秒，全查询 grace 1.2/1.5s）。详见 [DIRECT-CATALOG-FIX.md](DIRECT-CATALOG-FIX.md)。
- APK：`dist/qingying-1.1.0-30-release.apk`，107,961,693 字节，SHA-256 `dadef72e17ac85c0aae97b7e83c829c7ad65f6283323c25a55165a9a8b46d6a8`；同名 `.sha256` 95 字节。
- 构建命令：`flutter build apk --release --dart-define-from-file=.local/original-defines.json`（保留大师兄片源）。
- GitHub Release：[`qingying-v1.1.0-30`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-30)，id `490092215`，发布 `2026-12-20T14:25:03Z`，target `8d290c135b7108a810b0d0e0acf02bf16864645d`，标题「清影 Android 1.1.0.30」，已设为 Latest。

## 验证

- `flutter analyze`：无问题。`flutter test`：219 项通过、2 项跳过。
- `aapt dump badging`：`app.qingying.qingying`、versionName=1.1.0、versionCode=30、minSdk24、targetSdk36。
- `apksigner verify --verbose --print-certs`：v2 通过，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16 -v 4` 通过；`libapp.so` 含 original-defines 且已不含 4 个失效域名。
- 本轮 ADB 设备不在线，未做真机安装启动验证。
