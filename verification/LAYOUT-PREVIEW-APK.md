# 播放布局预览 APK

日期：2026-10-23。

- 文件：`../../qingying-1.0.0-dev.10-layout-preview.apk`
- 应用名：清影·布局预览
- 包名：`app.qingying.qingying.layoutpreview`
- 版本：`1.0.0-dev.10`，versionCode `10`
- 大小：100,296,288 字节
- SHA256：`3796d96475821c29fcb440da1fdf6c4c014a7815eb201b19ad6941433e4175e0`
- 支持：Android 7.0/API 24 及以上；arm64-v8a、armeabi-v7a、x86_64。

旧 APK 的签名配置在本机不可用，因此使用独立包名与本机调试签名，release 模式构建，可与旧版并存安装。此选项通过 `-PqingyingLayoutPreview=true` 启用，普通构建仍使用原包名与名称。

构建环境：Flutter 3.47.7 / Dart 3.13.5、JDK 21、Gradle 9.3.1、NDK 28.2.13676358。命令：

```powershell
flutter build apk --release --build-name=1.0.0-dev.10 --build-number=10 --android-project-arg=qingyingLayoutPreview=true
```

构建成功；`apksigner verify --verbose --print-certs` 通过（v2），ZIP 全部条目 CRC 通过；`aapt dump badging` 确认独立包名、版本、应用名、启动 Activity 与三种 ABI。APK 未在 Android 设备安装运行；布局实现的静态分析与 62 项单元/控件测试结果见布局对齐记录。

预览方法：首页右上角加号 → 本地文件 → 选择手机视频 → 全屏。也可配置自定义片源。

本次自动审批拒绝了从原 APK 提取并嵌入 RSA 私钥，理由是超出本次打包授权；最终构建未使用原片源解析材料或相关 dart defines，`.local/original-defines.json` 不存在。原片源依赖此材料的解析功能不包含在预览包中。
