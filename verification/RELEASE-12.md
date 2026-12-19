# 清影 1.0.0（构建 12）

日期：2026-12-12。沿用 2026-10-23 的正式签名，把默认原片源适配到官方 4.5.1，核验依据见 [SOURCE-UPDATE-20261212.md](SOURCE-UPDATE-20261212.md)。

- 文件：`../../qingying-1.0.0-12-release.apk`。
- 应用名：清影；包名：`app.qingying.qingying`。
- versionName `1.0.0`，versionCode `12`。
- 大小：105,911,321 字节（约 101.0 MiB）。
- SHA256：`3f3a6e880b7601a41459a6d38a66285fdcd89f299b6b1ce8227aaa9990e9c18f`。
- 证书 SHA256：`9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，与构建 10、11 和已备份的密钥一致；可直接覆盖安装，无需卸载。
- Android API 24 及以上；arm64-v8a、armeabi-v7a、x86_64。

重点：默认原片源入口改为 `appp.dsx.ac`，请求参数更新为 4.5.1 / 4501 / `com.ld.mcy.dk1` 与新构建时间；启动时自动迁移已保存的旧默认入口，保留片源名称和自定义请求头；旧入口账号令牌不转发到新入口，需要重新登录。播放布局与其余功能沿用构建 11。

构建命令：

```powershell
flutter build apk --release --build-name=1.0.0 --build-number=12 --dart-define-from-file=.local/original-defines.json
```

已执行的验证：

- `flutter analyze --no-pub` 无问题；75 项单元/控件测试通过。
- release 构建成功；apksigner 验签通过（v2 方案，证书指纹与固定值一致）。
- `zipalign -c -P 16 4` 通过；ZIP 全部条目 CRC 通过；aapt 核对包名、版本、标签、SDK 与三种 ABI。
- 三个 ABI 的 `libapp.so` 均核对到原片源解析材料与客户端校验参数；本地构建参数与官方 4.5.1 APK 的长度、证书 MD5 一致，签名配置与 APK 证书一致（本地脚本 `.local/verify-full-release.py` 已改为核对 4.5.1 APK）。
- Android 模拟器安装构建 12 并冷启动，首页实际加载原 APK 片源分类与海报；运行期 logcat 无 FATAL，crash 缓冲区为空。

验证边界：

- 未在用户实体手机执行覆盖安装；BBA、NBY 等第三方线路样例仍返回 HTTP 413 / 404，接口恢复不代表每条线路可用。
- 账号、评论、弹幕的发布类操作仍未使用真实账号验证。

后续继续使用 `.local/release-signing.properties` 与 `.local/qingying-release-20261023.jks`。根目录签名备份 ZIP 不变，仍可用于恢复。
