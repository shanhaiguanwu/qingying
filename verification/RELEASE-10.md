# 清影 1.0.0（构建 10）正式 APK

日期：2026-10-23。用户同意使用新签名，卸载旧版后安装，要求保留 dev.9 功能与本次播放布局。

- 安装包：`../../qingying-1.0.0-10-release.apk`
- 应用名：清影；包名：`app.qingying.qingying`。
- versionName：`1.0.0`；versionCode：`10`。
- 大小：100,640,316 字节（约 96.0 MiB）。
- SHA256：`d6fd948c3214da426d6adb6b93727df2c36aca97b68e3ca4950b8a39973963da`。
- 新证书 SHA256：`9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`。
- 新证书：`CN=Qingying Release 2026, O=Qingying, C=CN`；RSA 3072。
- Android API 24 及以上；arm64-v8a、armeabi-v7a、x86_64。

用户提供的 dev.9 APK SHA256 与既有记录一致：`bd47e3d6ebb14a89cb08e74baec83712f6bb848cc5e1c0168aa0fa90a9bc7b50`。源码仍以 dev.9 提交 `b746ba1` 为基线，保留数据、领域、状态、平台服务代码及锁定的依赖版本；加入此前已完成的播放控件布局调整，见 [布局对齐记录](PLAYER-LAYOUT-ALIGNMENT.md)。本包使用正式包名，不启用 layoutPreview 属性。

本次根据用户扩大后的明确授权，使用既有 `prepare-original.py` 从用户提供的 base.apk 恢复原片源构建参数，包含原片源详情和播放解析所需材料；并非上一版缺少这些参数的布局预览包。参数只存入被 Git 忽略的 `.local/original-defines.json`；未在日志或文档公开其内容。

构建：Flutter 3.47.7 / Dart 3.13.5、JDK 21、Gradle 9.3.1、NDK 28.2.13676358。

```powershell
flutter build apk --release --build-name=1.0.0 --build-number=10 --dart-define-from-file=.local/original-defines.json
```

验证：

- 静态分析无问题；带完整构建参数的 62 项单元/控件测试全部通过。
- release 构建成功；apksigner 验签通过（v2）；zipalign 的 16 KiB 页对齐检查通过；ZIP 全部条目 CRC 通过。
- aapt 确认正式包名、名称、版本、最低系统版本、启动 Activity 与三种 ABI；未标记 debuggable。
- 三种 ABI 的 libapp.so 均包含预期原片源解析材料及签名参数；长度参数作为编译期整数输入，与提供的 base.apk 大小一致。首次尝试将整数作为 UTF-8 字符串查找无效，已修正检查方式。
- 正式配置中的 keystore 证书指纹与最终 APK 一致，且不同于 dev.9 的旧证书和本机 Android Debug 证书。
- 本次未在 Android 设备上重新执行安装、解码或真实上游服务验收；保留 dev.9 的既有功能，不把历史设备记录计为本包的新实机验收。

安装前先备份需要保留的设置、观看记录和下载。由于签名变更，必须卸载旧版清影后安装；以后使用本次签名构建的版本可继续覆盖升级。

## 签名备份

已在外层项目根目录生成 `qingying-signing-backup-20261023.zip`（4,784 字节），包含以下两个原文件、恢复说明和完整性清单。已验证 ZIP CRC、备份文件与原文件逐字节一致，以及签名证书指纹。备份包 SHA256：`d1d5b7cb17343c00742513d105df60d598153e42be895889b4308d1cbeaf22a3`；该 ZIP 已加入根目录 Git 忽略规则。

务必一起备份以下两个本地文件，密码已保存在配置文件中，无需手动记忆：

- `.local/qingying-release-20261023.jks`
- `.local/release-signing.properties`

上述文件被 Git 忽略，不要公开上传或粘贴配置内容。恢复到另一台电脑时，把它们放回项目根目录内的相同相对位置，后续构建继续使用这套签名，不能重新生成密钥替代。
