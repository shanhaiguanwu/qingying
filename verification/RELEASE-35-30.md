# Android 1.1.0.35 与 Windows 1.1.0.30 发布与验证记录（2026-12-21）

> **后续（2026-12-21 夜）：** 发现旧数据库若 `user_version=3` 且 `ad_markers` 表已存在，v4 迁移会重复建表并启动失败。已由 [RELEASE-36-31.md](RELEASE-36-31.md) 的 Android 1.1.0.36 / Windows 1.1.0.31 修复。Windows 30 无法启动时直接运行 31 安装程序覆盖即可，无需删除数据库。

## 结果

- 发布基线：`main` 的 `c9c8f5f`（检查更新入口、Android 提前验签及手机排查记录）；发布提交 `64a39a862da5219cdb672393058a62df32ab36eb` 只提升构建号（`pubspec.yaml` 的 `1.1.0+29 → +30`、`lib/app_version.dart` 的 29→30 与 34→35、`android/version.properties` 的 34→35）。两个正式 tag 都指向该提交。
- 为保证二进制对应已推送的提交，本次从 `64a39a8` 建立独立干净工作树构建，只复制构建所需的本地配置；主工作区原有的 `.gitignore`、`windows/.gitignore`、`windows/runner/desktop_bridge.cpp` 三个未提交改动保留原样，**未进入本次提交、构建或 Release**。
- 构建前用 keytool 核对 `.local/qingying-release-20261023.jks` 的证书 SHA-256 为固定值 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；未输出或改动密钥、密码与片源配置内容。
- Android：[`qingying-v1.1.0-35`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-35)，Release id `491355250`，标题「清影 Android 1.1.0.35」，发布时间 `2026-12-21T14:44:47Z`，非草稿、非预发布。归档 `dist/release-35-30/qingying-1.1.0-35-release.apk`：107,978,221 字节，SHA-256 `0a1ea9de55e8a0f0cdcfbeb99294b2e4063eb364a8b0ae5f51600277ff694bc0`；同名 `.sha256` 97 字节。资产 `qingying-1.1.0-35-release.apk` 与 `qingying-1.1.0-35-release.apk.sha256` 均已上传。
- Windows：[`qingying-windows-v1.1.0-30`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-30)，Release id `491356158`，标题「清影 Windows 1.1.0.30」，发布时间 `2026-12-21T14:44:54Z`，非草稿、非预发布，设为仓库 Latest。归档 `dist/release-35-30/Qingying-1.1.0-windows-x64-setup.exe`：28,968,127 字节，SHA-256 `1febb6af641bedd7e50aa0ed170036974a37c0f4dbcfec85fcb675bdcc174f40`；同目录 `SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节，三份资产均已上传。
- 上传后读取 GitHub Release/API 元数据：所有资产 `state=uploaded`，API 报告的 sha256 digest 与本地五个资产的实测摘要逐项一致；README、GitHub Release 正文和归档摘要一致。尝试从 GitHub 回下载 APK 做二次字节比对时，草稿资产 CDN 持续为 0 字节（约 4 分钟）后取消；因此本轮完成的是 API digest 与本地实测摘要交叉核对，未完成大资产的回下载比对。随后正式发布，GitHub Latest 为 Windows 1.1.0.30。

## 构建与验证

- 干净工作树运行 `flutter test`：**236 项通过、2 项跳过**；`flutter analyze lib test integration_test`：`No issues found!`。本轮未重跑 Android 集成测试。
- Android 使用 `flutter build apk --release --dart-define-from-file=.local/original-defines.json`，未加 `--split-per-abi` 或 `PUBLIC_BUILD=true`。`aapt2 dump badging`：包名 `app.qingying.qingying`、versionName `1.1.0`、versionCode `35`、minSdk 24、targetSdk 36、native-code `arm64-v8a`、`armeabi-v7a`、`x86_64`（universal）。`apksigner verify --print-certs`：V2 通过，1 个签名者，证书 SHA-256 为固定正式证书 `9281b4df…`；`zipalign -c -P 16 -v 4`：`Verification successful`。
- 解包检查三个 ABI 的 `libapp.so`：ZIP CRC 正常，均包含 `.local/original-defines.json` 的 RSA 密钥与签名摘要字符串；原片源 APK 的长度/签名参数也与本地官方 4.5.1 fixture 对得上，未打印敏感值。该检查只打印条目名和通过/失败，不输出参数。
- Windows 使用 `windows/release/build.ps1 -Flutter <local flutter.bat> -InnoSetup C:\Temp\InnoSetup7\ISCC.exe -VcRuntimeDirectory <VC143 CRT x64>`；脚本执行 release 构建并传入 `.local/original-defines.json`。`build/windows/x64/runner/Release/qingying.exe` 的 FileVersion/ProductVersion 均为 `1.1.0+30`，安装程序 ProductVersion 为 `1.1.0+30`；安装程序 `SHA256SUMS.txt` 与实际文件一致。安装程序和 `qingying.exe` 的 Authenticode 均为 `NotSigned`（沿用未代码签名的 Windows 发行方式）。
- Windows `data/app.so`（9,421,704 字节）包含本地原始片源的 RSA 密钥与签名摘要字符串，原片源 APK 长度一致，确认不是空片源公开版；未输出定义值。

## 尚未验证

- **未做 Windows 安装程序实装/覆盖升级或启动冒烟**，也未跑完整应用内自更新；仅验证安装包、版本资源、哈希、非代码签名状态及内嵌片源配置。Windows 本机原装 `1.1.0+26` 与现有快捷方式未被本次操作改动。
- 发布完成前已尝试用 ADB 把 Android 35 覆盖到当前手机，但设备在此前断开（`adb devices` 为空），安装未执行；因此手机仍为 1.1.0.34，未真实运行含新入口和提前验签的发布构建。新代码的单元/界面测试、Debug 清理缓存/证书拒绝验证及此前模拟器结果见[检查更新入口与提前验签](../docs/归档/对话记录/2026-12-21-检查更新入口与提前验签.md)。
- 本轮未做真实片源在线播放验收。

## 构建环境注记

- 因使用独立工作树，首次测试/AOT 原生资源准备与 CMake 下载访问 GitHub 超时。复用主工作区中先前正式构建使用过的本地缓存：4 个 `media_kit_libs_android_video` JAR 按插件声明的 MD5 逐项核验，sqlite3 的 Windows DLL 与 Android arm/arm64/x64 库，以及 libmpv 的 SHA-256 和 ANGLE 的 MD5 均匹配后才继续；未修改第三方依赖源码或锁文件。
- 使用仓库 `.local/pub-cache` 作为 `PUB_CACHE`。独立构建目录构建完成后清理，不携带本地密钥/片源配置进入提交或安装包。
