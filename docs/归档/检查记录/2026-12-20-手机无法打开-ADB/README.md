# 2026-12-20 手机版无法打开 — ADB 排查记录

设备：adb `2ce4377b`，Xiaomi 24129PN74C（dada），Android 17 / SDK 37，安全补丁 2026-11-01。

## 结论

手机原先安装的 27 版 APK 是 18:13 本地重打的包（107,683,165 字节，SHA-256 `85ade34cfc8a878cd1fd8a53810a047c8608eb2e781c76701b0c27a425897248`，与根目录 `qingying-1.1.0-27-release.apk` 一致，不是 `dist/qingying-1.1.0-27-release.apk` 的正式包 `d22065c9…f086d8b`）。它缺少 `io.flutter.plugins.GeneratedPluginRegistrant` 类，启动时进程已创建、MainActivity 已获焦点，但始终不绘制首帧。

直接证据（`18-36-logcat-pid23922.txt`）：

- 18:36:08.941 `I/flutter (23922)`：`Using the Impeller rendering backend (Vulkan).`
- 18:36:08.950 `E/GeneratedPluginsRegister(23922)`：`java.lang.ClassNotFoundException: io.flutter.plugins.GeneratedPluginRegistrant`
- 18:36:12.972 `W/BlackFrozenScreenMonitor`：`Draw timeout ... duration=4006ms`
- 18:36:18.857 `W/ActivityTaskManager`：`Launch timeout has expired, giving up wake lock!`
- `am start -W` 返回 `Status: timeout`，`WaitTime: 10059`；`dumpsys gfxinfo app.qingying.qingying` 返回 `Failure while dumping the app`。

对照：`dist/qingying-1.1.0-27-release.apk`（107,699,549 字节，SHA-256 `d22065c9…f086d8b`）与重建后的正常 27 版均含 1141 个类、含 `GeneratedPluginRegistrant`；坏包 `classes.dex` 只有 951,332 字节、1099 个类（较正常少 44 个）。正常包的 `classes.dex` 992,668 字节。坏包与正常包其余条目一致，差在 R8 输出缺少插件注册起点；这是 R8 可删除未被引用的注册类导致一系列相关类消失。

`android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java` 是 `.gitignore` 忽略的 Flutter 生成文件（33 行，2884 字节）；修复前该目录为空。执行 `flutter pub get` 后生成（18:43:50 创建），再 `flutter build apk --release` 后类数回到 1141 并包含该类。18:13 包为何在缺少该生成文件的源码树上构建，无法从现有日志还原命令；本轮可复现、可确认的是生成文件缺失与产物类缺失一致。

## 验证

- 将 `dist/qingying-1.1.0-27-release.apk` 装回：`am start -W` 返回 `Status: ok / LaunchState: COLD / TotalTime: 161`，截图 `after-dist27/screen.png` 进入首页。→ 线上原 17:20 的 27 正式包本身正常。
- 重新 `flutter pub get` 后重建 27 包：107,699,549 字节，SHA-256 `d6f7bf6d09af88e3ab91e8365e42ab7f03c89754a189f24ccce9ba31d5370040`；`apksigner` v2 通过，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，`zipalign -c -P 16 -v 4` 通过。装到同一手机后冷启动 `Status: ok / COLD / TotalTime: 150`，截图 `after-rebuild27/screen.png` 到首页。与 `dist` 27 的内容差异只有 3 个 `libdartjni.so` 的 CRC（同大小）。
- `flutter analyze` 无问题；`flutter test` 211 项通过、2 项跳过（一次全量命中既有 `hls_ads_test` 的临时文件重命名偶发失败，单独重跑通过）。

## 文件

`18-36-logcat-pid23922.txt`、`screen.png`（黑屏）、`after-dist27/screen.png`、`after-rebuild27/screen.png`；`dex25/classes.dex`、`dex27/classes.dex`；`rebuild-27-*.log`。
