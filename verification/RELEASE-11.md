# 清影 1.0.0（构建 11）

日期：2026-10-23。继承构建 10 的完整原片源参数及新正式签名，加入第二次播放布局复核中的修正，见 [PLAYER-LAYOUT-REVIEW.md](PLAYER-LAYOUT-REVIEW.md)。

- 文件：`../../qingying-1.0.0-11-release.apk`。
- 应用名：清影；包名：`app.qingying.qingying`。
- versionName `1.0.0`，versionCode `11`。
- 大小：100,640,452 字节（约 96.0 MiB）。
- SHA256：`0468753338ed8cf5a4c3df8f7bb252de19677d1a20b5cff69c23de1bbd27ffb9`。
- 证书 SHA256：`9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，与构建 10 和已备份的密钥一致；无需再卸载构建 10。
- Android API 24 及以上；arm64-v8a、armeabi-v7a、x86_64。

重点：长按临时 3× 提示改到顶部居中，背景不透明度从约 87% 降到约 26%；全屏选集/播放源拆为独立右侧滑入面板；选择剧集、排序、上一集及换源续播沿用已有播放流程。修正弹幕关闭时的设置/输入显隐、进度行留白和底栏倍速标签。其他主题颜色和控件风格沿用清影。

构建命令：

```powershell
flutter build apk --release --build-name=1.0.0 --build-number=11 --dart-define-from-file=.local/original-defines.json
```

静态分析无问题，68 项单元/控件测试通过；release 构建成功，apksigner 验签通过，zipalign 16 KiB 页对齐检查通过，ZIP 全部条目 CRC 通过；aapt 核对应用元数据，三种 ABI 均核对原片源必要字符串参数，构建整数输入核对来源 APK 大小。未在 Android 设备执行本次安装和集成测试，不声称已有原版运行截图或像素级一致验收。

后续继续使用 `.local/release-signing.properties` 与 `.local/qingying-release-20261023.jks`。根目录签名备份 ZIP 不变，仍可用于恢复。
