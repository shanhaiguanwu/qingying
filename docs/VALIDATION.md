# 验证记录

> 本文是按时间倒序整理的发布与验收历史。当前发布版本、构建命令和限制以根目录 README 为准。Android 1.1.0.31–33 的签名连续性问题见 [`verification/ANDROID-SIGNING-INCIDENT-20261221.md`](../verification/ANDROID-SIGNING-INCIDENT-20261221.md)。

## Android 1.1.0.43 与 Windows 1.1.0.38 发布基线（2026-12-31）

- 发布提交：`a8ee5088fe56fc024df7096590decb9addcca2de`（标签 `qingying-v1.1.0-43` / `qingying-windows-v1.1.0-38`；功能提交 `febc66e`，验收集成测试提交 `315d3d5`）。补强新设备冷启动与弱网下的片单加载和封面重试，并新增统一网络报错类型分类与“我的 → 片源测速与诊断”一键脱敏诊断复制。
- 验证：升版后 `flutter analyze --no-pub lib test integration_test` 无问题，`flutter test --no-pub` **389 项通过、2 项跳过**，`PUBLIC_BUILD=true` 公开空片源构建测试通过。
- Android 正式包：`dist/release-43-38/qingying-1.1.0-43-release.apk`，108,574,022 字节，SHA-256 `a77f227890ccf284059e2f5161a2b5f312d8daefa43256ac754791b4f9ca2a89`；包名 `app.qingying.qingying`、versionCode `43`、versionName `1.1.0`、universal 三 ABI（`arm64-v8a` / `armeabi-v7a` / `x86_64`）；v2 签名通过且沿用固定 2026-10-23 证书 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16 4` 通过；三个 ABI 的 `libapp.so` 本地混合片源参数 4/4 完整命中；GitHub Release id `504987090`，双资产 API 摘要核验一致。
- Windows 正式包：`dist/release-43-38/Qingying-1.1.0-windows-x64-setup.exe`，29,038,971 字节，SHA-256 `7de6a10a4fa244706a15c11466895e3a9564eff4fac876f950757f91761acce6`；主程序与安装程序 `ProductVersion 1.1.0+38`、未代码签名；`data/app.so` 本地混合片源参数 4/4 完整命中；GitHub Release id `504988496`（Latest），三资产 API 摘要核验一致。

## Android 1.1.0.42 与 Windows 1.1.0.37 发布基线（2026-12-30）

- 发布提交：`20e8959c9c9ab6fac213f45c27a59100488da82b`（标签 `qingying-v1.1.0-42` / `qingying-windows-v1.1.0-37`）。合并了可选播放线路探测及独家5候选恢复、收尾适配与盲审返修（`10578ca`、`d577c9b`、`bc4d255`）；编译期开关 `LINE_PROBE` 默认关闭。
- Android 正式包：`dist/release-42-37/qingying-1.1.0-42-release.apk`，108,557,638 字节，SHA-256 `843b3038b32a6f0cb4a9b95312c9eb6bf70a77bee3795b2dc0da9b06b1a26d26`；versionCode `42`、沿用固定正式签名证书。
- Windows 正式包：`dist/release-42-37/Qingying-1.1.0-windows-x64-setup.exe`，29,028,173 字节，SHA-256 `1141159aee08354271b9d12a66f041fac090342d8ee737a7642cc81e50f391eb`；versionCode `37`。
- 2026-12-30 续跑补测（基于 `231dedd`）：Windows 与 Android 模拟器完成画质联动回归（默认 + `LINE_PROBE=true`）、T01 贯穿、K02 45 秒 TTL 实机复验、120 秒持续稳定性（最大停滞 `526ms`/`544ms`，0 错误）与 L07 资源压力（10 进退 + 20 恢复，0 异常）；Windows 完成真实公网独家5脱敏抽查（5 片 / 4 样本：2 真解码通过，2 解析失败自动隐藏，同片对照正常）；Android 真机（Xiaomi `24129PN74C`，SM8750，Android 17 / API 37）完成并存包实测 **21/22 通过**（含直接抓帧 `frame=true`、释放 `7–52ms`、GPU 画质联动 6/6、恢复中心与跨源恢复 10/10、T01、K02、L07），仅 120 秒真机 HLS 稳定性在 `95.6s`/`112.1s` 出现 `libmpv` 位置回跳待抓日志定因。详见 [实施状态与验收记录](PLAYBACK_LINE_PROBE_STATUS.md) 及 [Windows 验收记录](../verification/LINE-PROBE-WINDOWS.md)。

## Android 1.1.0.39–41 与 Windows 1.1.0.34–36 发布摘要（2026-12-27–28）

- **Android 1.1.0.41 / Windows 1.1.0.36**（`a2deb93`，2026-12-28）：修复 Android 退出时播放器释放竞态与恢复提示超时（`adb604f`），新增本地目录候选地址回退并补齐片源更新测试（`e8df4c2`）。
- **Android 1.1.0.40 / Windows 1.1.0.35**（`e9771ca`，2026-12-27）：统一全屏清晰度/着色器/倍速右侧抽屉与边缘进度条样式（`ad1ffa7`），修复 mpv 渲染画质档位及 CAS/FSR GPU shader 真实生效问题（`14dc1ab`）。
- **Android 1.1.0.39 / Windows 1.1.0.34**（`e384c97`，2026-12-27）：合入 HLS 清晰度手选与可回退画质档位（`4184d3a`、`0913849`）、代码审查 P1/P2 隐患收口（`adf2842`），并完成响应式 Zinc 播放页重设计与无边框交互控件改版（`05ebba1`–`896bc84`）。

## Android 1.1.0.38 与 Windows 1.1.0.33 发布验证（2026-12-22）

- 本地快进同步 GitHub `main` 的 `41722a9`（统一 HLS 下载计划）和 `c1cc1fb`（待实施的视频质量规划文档）；发布提交 `cfcec0e0fdd9a8a2af7b388a2b5504cedf3c734a`。Android Release `qingying-v1.1.0-38` id `492798689`；Windows Release `qingying-windows-v1.1.0-33` id `492800120`（Latest）；两 tag 指向发布提交，五个资产 API digest 与本地一致。
- Android 正式包：`qingying-1.1.0-38-release.apk`，108,338,997 字节，SHA-256 `1e504f88602e2814cd665c86c922127089d660a08592f50793f4d1afdb13bee7`；versionCode 38、minSdk24/target36、三 ABI；固定正式证书 V2 签名、16KB 对齐与本地片源参数校验通过；模拟器安装冷启动正常。
- Windows 正式包：`Qingying-1.1.0-windows-x64-setup.exe`，28,996,833 字节，SHA-256 `54088f636c468c97e1b2e1f174173abc8407a399503c8c229bb0ea6c090ad96f`；ProductVersion 1.1.0+33、未代码签名；本机 32→33 覆盖升级成功，启动响应正常，数据库 `user_version=4`、`integrity_check=ok`。
- 干净发布提交上 analyze 无问题，`flutter test` 275 通过/2 跳过；HLS 专项 9 通过；Android 16/API36 模拟器 `app_test.dart` 三项通过（普通播放入口、HLS/AES 下载、HLS 下载计划恢复及损坏分片重取）。详见 [RELEASE-38-33.md](../verification/RELEASE-38-33.md)及[HLS 同步检查记录](../docs/归档/检查记录/2026-12-22-HLS下载同步与38-33发布/)。

## Android 1.1.0.37 与 Windows 1.1.0.32 发布验证（2026-12-22）

- 干净发布提交 `72d31ff211be60c6ef22214e3f3b70fe1514f3c0`；功能收尾提交 `12d70e5`。两端 tag 均指向发布提交，Android Release id `491538821`、Windows Release id `491539973`（Windows 为 Latest）。GitHub API 回读五个资产 size 与 SHA-256 digest 均与本地一致。
- Android 正式包：`qingying-1.1.0-37-release.apk`，108,306,229 字节，SHA-256 `11a5040bfb8fce7279b3022003d2b7944e768ffb22a1146e76686846d6948418`。包名 `app.qingying.qingying`、versionCode `37`、versionName `1.1.0`、minSdk 24、targetSdk 36，universal 三 ABI。v2 签名证书固定指纹 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，`zipalign -c -P 16` 通过，三个 ABI 的 `libapp.so` 内嵌本地源参数校验通过。正式 APK 已在 Android 16/API 36 模拟器安装冷启动，真实片源首页可见、无 FATAL。
- Windows 正式包：`Qingying-1.1.0-windows-x64-setup.exe`，28,990,213 字节，SHA-256 `8b13a23e6b40210f3a307d30243d8b6fbb306526220463a1cea4bccb703d0564`；主程序与安装程序 ProductVersion `1.1.0+32`、未代码签名。本机从 1.1.0.31 静默覆盖升级成功；安装后 exe 与构建产物同摘要，主窗口「清影」响应正常；数据库 `user_version=4`、`integrity_check=ok`，业务计数保持（原库为 0）。
- 干净发布提交 `flutter analyze lib test integration_test` 无 issue，`flutter test` 270 项通过/2 项跳过。Android 16/API 36 模拟器恢复专项与相关回归 14 项通过。正式包在线/异常场景测试使用 Debug 集成构建；未做实体手机覆盖升级或实体电视测试。
- 未闭合：两个旧账号互动集成用例失败；Windows Debug 集成测试提前结束。详见 [RELEASE-37-32.md](../verification/RELEASE-37-32.md)、[最终验收报告](../verification/PLAYBACK-RECOVERY-ACCEPTANCE-20261222.md)及[检查记录](../docs/归档/检查记录/2026-12-22-播放恢复中心完整验收与双端发布/)。

## Android 1.1.0.34 与 Windows 1.1.0.29 发布验证（2026-12-21）

- 源代码基于 `main` = `045f8bbb45750aca611fa4958b6c669c397c3002`，发布提交 `bbfd18a6bf5aa9e011f60961c9e03b844cb3fd46` 已推送至 GitHub `main`。本轮只提升双端构建号并更新记录/发布说明，未改应用逻辑。Android [Release `491187585`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-34) 与 Windows [Release `491188823`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-29) 的 tag 都指向发布提交，非草稿、非预发布；随后发布的 Windows 29 是仓库当前 Latest，Android 平台最新为 34。
- Android 构建号 33→34：`android/version.properties`、`lib/app_version.dart` 的 `androidAppVersionCode`。构建命令带 `--dart-define-from-file=.local/original-defines.json`。`dist/release-34-29/qingying-1.1.0-34-release.apk`：107,978,137 字节，SHA-256 `75ea0db4831932f3183a8ff9085d229722cdd90412302ced9e55386a147915c0`；包名 `app.qingying.qingying`、versionCode 34、versionName 1.1.0，含 arm64-v8a / armeabi-v7a / x86_64；v2 签名通过，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd` 与固定正式证书一致；`zipalign -c -P 16` 通过；三个 ABI 的 `libapp.so` 均含 original-defines 三组值（3/3）。
- Windows 构建号 28→29：`pubspec.yaml` 的 `1.1.0+29`、`lib/app_version.dart` 的 `appVersionCode=29`。`dist/release-34-29/Qingying-1.1.0-windows-x64-setup.exe`：28,967,186 字节，SHA-256 `8db32d3e04c1b00089e9610dbb119a9339243c9b4e9acb8e3ba0527c5ee1cd93`；可执行文件 `FileVersion`/`ProductVersion` 为 1.1.0+29（安装程序 ProductVersion 同）；`data/app.so` 含 original-defines 三组值（3/3）；`SHA256SUMS.txt` 与安装程序一致；安装程序未做 Authenticode 代码签名（`NotSigned`，与既有 Windows 发布一致）。在隔离目录静默安装成功并启动（窗口标题「清影」），安装后的 `qingying.exe` 与 `data/app.so` 均与构建输出同摘要；静默卸载退出 0 并清理测试目录。验证后已恢复验证前本机原装 Windows 1.1.0+26 的卸载注册信息和桌面快捷方式。
- 最终 `flutter test`：228 项通过、2 项跳过；`flutter analyze lib test integration_test`：`No issues found!`。
- GitHub 发布回读：API 确认两个 Release 的资产 `state=uploaded`，APK、Android `.sha256`、Windows 安装程序、`SHA256SUMS.txt`、`THIRD-PARTY-NOTICES.txt` 五个资产的 sha256 digest 均与本地对应文件重新计算的结果一致。尝试重新下载大资产时网络速度很慢，已停止，仅使用官方 API 摘要作上传核验。
- Android 1.1.0.34 的签名与 26–30 一致，已安装 26–30 的用户可直接覆盖升级并保留数据；31–33 需先卸载一次（会清除应用本地数据）再安装 34。本轮未做 Android 真机/模拟器安装升级、完整集成测试或真实片源在线播放验收；未做 Windows 从旧版覆盖升级及完整应用内自更新验证。详见 [ANDROID-BUILD-34.md](../verification/ANDROID-BUILD-34.md) 与 [WINDOWS-BUILD-29.md](../verification/WINDOWS-BUILD-29.md)。


## Android 1.1.0.33 恢复大师兄片源（2026-12-21）

- 问题：Android 1.1.0.32 的公开 APK 漏传 `--dart-define-from-file=.local/original-defines.json`，`hasPrimaryConfig=false`，退化为纯多源直连，缺少「大师兄」片源。检查确认 1.1.0.30、1.1.0.31 的公开 APK 也同样不含 original-defines；从 1.1.0.33 起修复。
- 修复：Android 构建号 32→33（`android/version.properties`、`lib/app_version.dart`），用 `flutter build apk --release --dart-define-from-file=.local/original-defines.json` 重新构建。`flutter test --reporter expanded` 228 项通过、2 项跳过；`flutter analyze lib test integration_test` 无问题。
- `dist/release-33/qingying-1.1.0-33-release.apk`：107,978,137 字节，SHA-256 `749a294d6e86700488af8b9e86f9a1c8055d670597254ecdcc60acc338c5f47f`；三个 ABI 的 `libapp.so` 均含 original-defines 三组值；v2 签名证书指纹与既有版本一致，`zipalign -c -P 16` 通过。
- 模拟器从 1.1.0.32 覆盖安装（`adb install -r`，versionCode 33）成功，冷启动 TotalTime 3159 ms；首页右上显示「大师兄 · 多源补充」，「我的」页出现「大师兄优先」开关且默认开启。截图：`dist/release-33/android-release-33-home.png`、`android-release-33-mine.png`。
- **签名问题（同日发现）**：1.1.0.33 的证书为 `fa11be18…`（旧密钥），而 1.1.0.26–1.1.0.30 为 `9281b4df…`；已安装 26–30 版的手机覆盖安装 1.1.0.33 报 MIUI 安装失败 -7“与已安装应用签名不同”。需找回 2026-10-23 的 `qingying-release-20261023.jks` 后以正确证书重新构建；用户决定暂不重新打包，先提交代码与记录。详见 [ANDROID-SIGNING-INCIDENT-20261221.md](../verification/ANDROID-SIGNING-INCIDENT-20261221.md)。
- 详见 [RELEASE-33.md](../verification/RELEASE-33.md)。

## Android 1.1.0.32 与 Windows 1.1.0.28 发布验证（2026-12-21）

- 源码：`main` 最新提交 `c1deaf2`（在 `171fb0a` 的标记广告提交之上仅改文档）。本轮仅提升构建号：Android 31→32、Windows 27→28，并同步发布文档，未改应用逻辑。
- `flutter test --reporter expanded`（升版前后各一次）：**228 项通过、2 项跳过**；`flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart` 通过；`flutter analyze lib test integration_test` 无问题。全量 `flutter analyze` 仅对 `docs/归档/检查记录/` 下 5 个历史 Dart 抽检脚本报 29 条既有 warning/info，非应用源码。
- Android 集成测试 `integration_test/app_test.dart` 在 Medium_Phone（Android 17 / API 37，x86_64）2 项全部通过。
- Android `qingying-1.1.0-32-release.apk`：107,732,377 字节，SHA-256 `d58b43ba1603517e9c9b28e6caed8510486ac0a6f99bc8302352628667181696`；构建时漏传 original-defines，缺失大师兄片源（**缺陷，已由 1.1.0.33 修复**）；versionCode 32、versionName 1.1.0；v2 签名证书指纹与既有版本一致，`zipalign -c -P 16` 通过；模拟器安装、冷启动（TotalTime 2065 ms）正常，“我的 → 更新”显示“已是最新版本 1.1.0.32”。
- Windows `Qingying-1.1.0-windows-x64-setup.exe`：28,966,549 字节，SHA-256 `8de4543522e940372ed64e92821b93636743b46f7244fdb3ab508ac0df34edc8`；`SHA256SUMS.txt` 104 字节；`FileVersion`/`ProductVersion` 为 `1.1.0+28`；含 original-defines；未代码签名；静默安装/启动/卸载通过。
- 详见 [RELEASE-32.md](../verification/RELEASE-32.md) 与 [WINDOWS-RELEASE-28.md](../verification/WINDOWS-RELEASE-28.md)。

## Android 1.1.0.31 与 Windows 1.1.0.27 发布验证（2026-12-21）

- 源码提交：`171fb0a`。新增播放页“标记广告”按钮，记录当前播放时间、片源、影片、线路、集数和视频总时长到本地 SQLite。
- Android Release：[第 31 版](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-31)，APK SHA-256 `41f0fe5524cb1bf8831f6172f19cfcd3dc129a50819aab55802e29a4d757b5b4`。
- Windows Release：[第 27 版](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-27)，安装程序 SHA-256 `508abfc1d24d06bd2a6abf671135c5e5c4ecda8155dd54372d5113a0b0129657`。
- `flutter analyze` 相关文件无问题。完整 `flutter test` 为 **228 项通过、2 项跳过**。标记广告数据库迁移、播放器控件和持久化测试通过。
- Android 签名证书与既有版本一致，16 KB 对齐检查通过。Windows 安装程序未代码签名。


## 直连源低延迟候选筛选（2026-12-20）

- 从公开 LibreTV 点播源（81 条）和 MacCMS 列表中粗筛 42 个 `code:1` 候选；详情页 5 轮中位：金鹰 0.16s、森林 0.50s、最大 0.57s、闪电 0.82s（当前量子 1.38s、暴风 1.21s），均 5/5 成功。
- `resourceSites` 加入金鹰（`jinyingm3u8`）、森林（`slm3u8`）、闪电（`sdm3u8`）、最大（`zuidam3u8`），各带 HTTP 主入口与 HTTPS 备用；`ResourceSite.hosts` 支持完整 API URL（`_siteEndpoint`）。`flutter analyze` 无问题；`flutter test` 220 项通过、2 项跳过。详见 [DIRECT-CATALOG-CANDIDATES.md](../verification/DIRECT-CATALOG-CANDIDATES.md)。

## Android 1.1.0.30 与 Windows 1.1.0.26 发布验证（2026-12-20）

- Android 构建号 29→30、Windows 25→26；对外显示 `1.1.0.30` / `1.1.0.26`。本版包含直连源清理与超时修复。
- Android `qingying-1.1.0-30-release.apk`：107,961,693 字节，SHA-256 `dadef72e17ac85c0aae97b7e83c829c7ad65f6283323c25a55165a9a8b46d6a8`；Windows `Qingying-1.1.0-windows-x64-setup.exe`：28,963,317 字节，SHA-256 `320ec5f1e3716bacda30716ab28f4a428bb34ca94b3a62a10ccd86c4754848fc`。`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过；Android 签名指纹固定值，Windows 未签名。
- 详见 [RELEASE-30.md](../verification/RELEASE-30.md) 与 [WINDOWS-RELEASE-26.md](../verification/WINDOWS-RELEASE-26.md)。Windows 从 1.1.0.25 原默认目录覆盖安装到 1.1.0.26 成功，桌面快捷方式正常；ADB 设备不在线，未做 Android 真机安装。
- 已上传 GitHub Release `qingying-v1.1.0-30`（id `490092215`，Latest）与 `qingying-windows-v1.1.0-26`（id `490091793`）。

## 直连源主机表与超时修复验证（2026-12-20）

- `resourceSites` 仅保留 `lzzyapi.com`（量子资源）、`apibfzy.com`（暴风资源）；移除已实测失效的 `cj.lziapi.com`、`bfzyapi.com` 与整个西瓜资源（证书过期/反诈页/NXDOMAIN）。（这是 1.1.0.30 / 1.1.0.26 发布时的主机表；同日后续又在 `main` 追加四个低延迟源，见顶部「直连源低延迟候选筛选」。）
- `DirectCatalog` connectTimeout 4→2s、receiveTimeout 5→12s、sendTimeout 2s，`_collect` 总 deadline 7→12s；host 并发尝试、失败退避 5/10/20/40 秒（不再 45 秒硬锁）、全查询 1.2/1.5 秒 grace。`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过。详见 [DIRECT-CATALOG-FIX.md](../verification/DIRECT-CATALOG-FIX.md)。

## Android 1.1.0.29 与 Windows 1.1.0.25 发布验证（2026-12-20）

- Android 构建号 28→29、Windows 24→25；对外显示 `1.1.0.29` / `1.1.0.25`。本版包含继续观看按进度后台补帧与删除观看记录同步删帧。
- Android `qingying-1.1.0-29-release.apk`：107,961,693 字节，SHA-256 `52bd47f871804564d679b5e4126be1035696f2d02c10c5a07d604999974514c9`；Windows `Qingying-1.1.0-windows-x64-setup.exe`：28,963,404 字节，SHA-256 `dab16a3ef255b6ca6517bc7b93da968db60802035a2ca1b246388d721ff86ee4`。`flutter analyze` 无问题；`flutter test` 218 项通过、2 项跳过；Android 签名指纹固定值，Windows 未签名。详见 [RELEASE-29.md](../verification/RELEASE-29.md) 与 [WINDOWS-RELEASE-25.md](../verification/WINDOWS-RELEASE-25.md)。
- 已上传 GitHub Release `qingying-v1.1.0-29` 与 `qingying-windows-v1.1.0-25`，Latest 为 `qingying-v1.1.0-29`。本轮 ADB 设备不在线，未做 Android 真机安装；Windows 静默安装、启动 5 秒、卸载通过。
- Windows 桌面快捷方式：`Qingying.iss` 增加 `{autodesktop}\清影` 的改动已提交 `fcb1d93`；重装 1.1.0.25 后桌面 `清影.lnk` 恢复并指向默认安装目录。

## 继续观看按进度补帧（2026-12-20）

- 首页「继续观看」没有缓存帧的卡片按观看记录 `line/episode/positionMs` 后台解析并抓帧（只对观看记录的视频）；单并发、同进度去重、静默失败回退。`WatchFrames.revision` 与 `LibraryStore.deleteHistory/clearHistory` 保证删除观看记录同步删除帧。
- `flutter analyze` 无问题；`flutter test` 218 项通过、2 项跳过。详见 [WATCH-FRAME-BACKFILL.md](../verification/WATCH-FRAME-BACKFILL.md)。未在真机验证实际网络视频抓帧（ADB 设备不在线）。

## Windows 1.1.0.24 发布验证（2026-12-20）

- `pubspec.yaml` 的 Windows version 23→24，`lib/app_version.dart` 的 `appVersionCode` 23→24；对外显示 `1.1.0.24`。`windows/release/build.ps1` 去掉 `--dart-define=PUBLIC_BUILD=true`，改为必带 `--dart-define-from-file=.local/original-defines.json`，恢复「大师兄」片源。
- `flutter analyze` 无问题；`flutter test` 213 项通过、2 项跳过。`Qingying-1.1.0-windows-x64-setup.exe`：28,959,821 字节，SHA-256 `505de8a10dc4577ac4aa75a6eaa5530871ae319ead1081659c555d3c49790d70`；`SHA256SUMS.txt` 104 字节；`FileVersion`/`ProductVersion` 为 `1.1.0+24`；静默安装、启动 5 秒未退出（窗口标题「清影」）、静默卸载均通过；未签名符合预期。
- 已上传 GitHub Release `qingying-windows-v1.1.0-24` 并设为 Latest。详见 [WINDOWS-RELEASE-24.md](../verification/WINDOWS-RELEASE-24.md)。

## Android 1.1.0.28 发布验证（2026-12-20）

- Android 构建号 27→28（`android/version.properties`、`lib/app_version.dart`），`VERSION_NAME` 保持 `1.1.0`，对外显示改为点分数字 `1.1.0.28`。构建命令追加 `--dart-define-from-file=.local/original-defines.json`，恢复 1.1.0.26/27 本地重建漏掉的「大师兄」片源。
- `flutter analyze` 无问题；`flutter test` 213 项通过、2 项跳过（新增 GitHub Releases JSON 过滤/最高版本测试）。
- `qingying-1.1.0-28-release.apk`：107,945,309 字节，SHA-256 `0363dfd312021b9ab1c449348f5e30541bea49a8526cc83e3c15abe486c35bdb`；`apksigner` v2 通过，证书 SHA-256 为固定值 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign` 16 KB 通过；`aapt` 为 `app.qingying.qingying`、versionName 1.1.0、versionCode 28；`libapp.so` 含 original-defines 值，类数 1141 且含 `GeneratedPluginRegistrant`。
- 真机 `2ce4377b` 覆盖安装 1.1.0.28 后冷启动 `Status: ok / COLD / TotalTime: 149`，首页与「我的 → 大师兄优先」开关正常，更新设置显示「已是最新版本 1.1.0.28」。已上传 GitHub Release `qingying-v1.1.0-28` 并设为 Latest。详见 [RELEASE-28.md](../verification/RELEASE-28.md)。

## Android 第 27 版正式发布验证（2026-12-20）

- Android 构建号升至 27 后运行 `flutter build apk --release`。`flutter analyze` 无问题；`flutter test` 211 项通过、2 项跳过。
- `qingying-1.1.0-27-release.apk`：107,699,549 字节，SHA-256 `d22065c9d0fb583e3acca31973d2819c3c1f232a87e3397d0d798ba86f086d8b`；`apksigner` v2 通过，证书 SHA-256 为固定值 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign` 16 KB 通过。
- 已上传 GitHub Release `qingying-v1.1.0-27` 并设为 Latest：APK 与 `.sha256` 两个资产 uploaded，摘要与本地一致。详见 [ANDROID-BUILD-27.md](../verification/ANDROID-BUILD-27.md)。

## Windows 1.1.0+23 本地构建验证（2026-12-20）

- Windows 版本升至 `1.1.0+23` 后重新构建。`flutter analyze` 无问题；`flutter test` 211 项通过、2 项跳过。
- `Qingying-1.1.0-windows-x64-setup.exe`：28,924,443 字节，SHA-256 `017f9ca9ff3d4f45cf0f9fe83a7216e1343ad7af211308f92ce6803752589fc7`；`SHA256SUMS.txt` 一致。静默安装退出 0，安装后的 `qingying.exe` 版本 `1.1.0+23`，启动未提前退出，卸载退出 0。
- 本次为本地构建，未上传 GitHub Release。详见 [WINDOWS-BUILD-23.md](../verification/WINDOWS-BUILD-23.md)。

## 片源配置导出 / 导入验证（2026-12-20）

- `flutter analyze`：无问题。
- `flutter test`：211 项通过、2 项跳过，其中新增 `test/source_config_transfer_test.dart` 5 项。
- 覆盖 JSON 往返、错误输入、AppState 导入恢复、设置页复制导出与导入流程；未做真机剪贴板实测。详见 [SOURCE-CONFIG-TRANSFER.md](../verification/SOURCE-CONFIG-TRANSFER.md)。

## Windows 第 22 版发布验证（2026-12-20）

- Windows 版本升至 `1.1.0+22` 后重新构建。`flutter analyze` 无问题；`flutter test` 206 项通过、2 项跳过。
- `Qingying-1.1.0-windows-x64-setup.exe`：28,914,579 字节，SHA-256 `420b90f5dc001e91ecddb5cf491b5fec285c5ef448a8d05875b5baea5fdbbe58`；`SHA256SUMS.txt` 一致。静默安装退出 0，安装后的 `qingying.exe` 版本 `1.1.0+22`，卸载退出 0。
- GitHub Release `qingying-windows-v1.1.0-22` 的安装程序、`SHA256SUMS.txt` 和 `THIRD-PARTY-NOTICES.txt` 均已上传。详见 [WINDOWS-RELEASE-22.md](../verification/WINDOWS-RELEASE-22.md)。

## Android 第 26 版重建验证（2026-12-20）

- 基于 `main` 提交 `76788bc2025fe88aec9e0d18c9c3321727b3292d` 重建。`flutter analyze` 无问题；`flutter test` 206 项通过、2 项跳过。
- `qingying-1.1.0-26-release.apk`：107,535,501 字节，SHA-256 `3b5a1cd8bee0ec00d6f0c748a183243389d8a4cff29a96e4104439a00f694d95`；`apksigner` v2 通过，证书 SHA-256 为固定值 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign` 16 KB 通过。
- GitHub Release `qingying-v1.1.0-26` 的 APK 和 `.sha256` 资产与本地文件一致，正文摘要已更正。详见 [RELEASE-26-REUPLOAD.md](../verification/RELEASE-26-REUPLOAD.md)。

## 正式版验证（2026-12-18）

本轮验证覆盖 Android 第 26 版的签名、对齐和发布附件校验，以及 Windows 第 21 版的本地重建。自动化测试结果和设备验收范围见[正式发布与校验记录](../verification/RELEASE-UPDATES.md#正式发布与校验记录)。以下各节保留对应版本的测试结果。

## 独立仓库迁移时的本地复核（2026-12-16）

- 环境：Windows x64、Flutter 3.47.7 stable、Dart 3.13.5。
- `flutter analyze`：通过，`No issues found!`。
- `flutter test`：111 项通过、1 项跳过。
- 本次复核未执行 APK 构建、Windows 打包或 Android 集成测试，不能视为安装包构建验收。

## 本次上传前复核（2026-10-21）

- flutter analyze --no-pub：通过，No issues found。
- flutter test：4 项单元测试通过。
- git diff --cached --check：通过。
- 已检查提交范围，没有 APK、签名私钥、个人令牌、SDK、构建缓存或 Android 本机配置。

## 已执行的 Android 集成验证

独立 Android 模拟器上已完成两项集成测试：

1. 测试目录、真实在线播放、收藏、历史、MP4 缓存和下载后离线播放。
2. 普通 HLS、AES-128 HLS 的分段下载与离线播放，以及本地 DLNA SOAP 接收端协议验证。

集成结果：All tests passed。测试视频来自 Flutter 官方文档资产，不是原 APK 的影视内容。上传前的后续更改为源码格式、文档和测试资产准备脚本；本轮没有再次执行全部 Android 集成测试。

## 尚未验证或实现

原片源详情及播放适配、完整原 App 功能一致性、真实电视 DLNA、画中画真机行为、账号及评论弹幕等，详见项目 README。该提交是开发快照，不是正式发布验收。
