# Android 1.1.0.34 签名修复本地构建与验证记录（2026-12-21）

## 结果

- 源码基线：`main` 的 `045f8bbb45750aca611fa4958b6c669c397c3002`。本轮只把 Android 构建号从 33 升为 34：`android/version.properties` 的 `VERSION_CODE=34`、`lib/app_version.dart` 的 `androidAppVersionCode = 34`；`VERSION_NAME` 与 `androidAppVersionName` 保持 `1.1.0`。未修改应用逻辑。
- 签名配置：构建前用 keytool 核对 `.local/qingying-release-20261023.jks` 的证书 SHA-256 为 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`.local/release-signing.properties` 的 `storeFile` 指向该密钥。未改动密钥或密码配置，未输出私密内容。
- 本地归档：`dist/release-34-29/qingying-1.1.0-34-release.apk`，107,978,137 字节，SHA-256 `75ea0db4831932f3183a8ff9085d229722cdd90412302ced9e55386a147915c0`；同名 `.sha256` 为 97 字节的新格式清单。GitHub 资产按约定的文件名应为 `qingying-1.1.0-34-release.apk` 与 `qingying-1.1.0-34-release.apk.sha256`，建议标签为 `qingying-v1.1.0-34`。
- **本轮只做本地构建**：未创建 git tag，未上传文件到 GitHub，未改写现有 Release；GitHub 当前最新仍是 1.1.0.33，已安装 26–30 版的用户在其正式发布前仍应继续使用 1.1.0.30。
- 构建命令：`flutter build apk --release --dart-define-from-file=.local/original-defines.json`（使用仓库内 `.local/flutter-sdk`，未使用 `--split-per-abi` 或 `PUBLIC_BUILD=true`）。产物来自 `build/app/outputs/flutter-apk/app-release.apk`，复制到上述本地归档目录。

## 验证

- `flutter test`（升版后运行）：228 项通过、2 项跳过；`flutter analyze lib test integration_test`：`No issues found!`。
- `aapt dump badging`：包名 `app.qingying.qingying`，versionName `1.1.0`，versionCode `34`，minSdk 24，targetSdk 36，native-code 为 `arm64-v8a`、`armeabi-v7a`、`x86_64`（universal APK）。
- `apksigner verify --verbose --print-certs`：`Verifies`，v2 签名通过，证书 SHA-256 为 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，与 2026-10-23 固定正式证书及 1.1.0.26–30 的证书一致；不是 31–33 使用过的旧证书 `fa11be18…`。
- `zipalign -c -P 16 -v 4`：`Verification successful`。
- 解包检查三个 ABI 的 `libapp.so`：`arm64-v8a`、`armeabi-v7a`、`x86_64` 均命中 `.local/original-defines.json` 的三组值（3/3）；未打印片源配置内容。说明正式包携带「大师兄」本地混合片源配置，而不是空片源公开版。

## 尚未验证

- 未在真机或模拟器上安装/覆盖升级本包（本轮 `adb devices` 无在线设备），也未重新运行 Android 集成测试或做真实片源在线播放验收。
- 待本包上传正式 Release 后，安装 26–30 版的设备应可直接覆盖升级（证书与包名相同）；已安装 31–33 旧证书版本的设备需先卸载一次再安装 1.1.0.34。上传前不能将 1.1.0.34 描述为 GitHub 已发布版本。

## 构建环境注记

- 首次构建误用了 C 盘的默认 pub 缓存，而工程在 D 盘，导致 `package_info_plus` / `shared_preferences_android` 的 Kotlin 增量缓存闭合时报“different roots”。随后设置 `PUB_CACHE` 为仓库的 `.local/pub-cache`、按既有方式建立 Windows 插件目录联接并重新解析依赖，只清理这两个生成插件的 `build/*/kotlin` 增量缓存、停止 Gradle 守护进程后重试成功。未改动依赖锁定文件或签名配置。
