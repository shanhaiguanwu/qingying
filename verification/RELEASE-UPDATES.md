# 清影应用内更新与发布记录

## 当前正式发布

- 当前正式版：Android [1.1.0.38](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-38) 与 Windows [1.1.0.33](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-33)（Windows 为仓库 Latest）。本版同步 GitHub `41722a9` 的 HLS 跨平台统一下载计划：新增共享 `HlsDownloadPlan`/清单模型与 Android 原生计划下载器，桌面下载器复用同一计划；HLS/AES 离线缓存、续传和损坏分片重取通过验证。清晰度手选与 mpv 画质档位仍为待实施规划，不在本版。详见 [RELEASE-38-33.md](RELEASE-38-33.md)。
- 本版验证：干净发布提交 `cfcec0e` 上 `flutter analyze lib test integration_test` 无问题，`flutter test` **275 项通过、2 项跳过**；新增 HLS 清单与桌面下载专项 9 项通过；Android 16/API 36 模拟器上 `integration_test/app_test.dart` 3 项通过。Android 正式 APK 已在模拟器安装冷启动；Windows 33 已在本机从 32 原地升级并启动，数据库 `user_version=4`、`integrity_check=ok`。详见 [RELEASE-38-33.md](RELEASE-38-33.md)。
- 本版 SHA-256：Android APK `1e504f88602e2814cd665c86c922127089d660a08592f50793f4d1afdb13bee7`；Windows 安装程序 `54088f636c468c97e1b2e1f174173abc8407a399503c8c229bb0ea6c090ad96f`。
- 上一版：Android [1.1.0.37](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-37) 与 Windows [1.1.0.32](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-32)。两版发布播放恢复中心、恢复候选分类与取消/重试、线路偏好与健康缓存，并包含 HLS 广告结构过滤增强和广告来源标记；Android 继续使用 2026-10-23 固定正式证书，Windows 安装程序未代码签名。详见 [RELEASE-37-32.md](RELEASE-37-32.md)。
- 上一版验证：干净发布提交 `72d31ff` 上 `flutter test` 为 **270 项通过、2 项跳过**，`flutter analyze lib test integration_test` 无 issue；Android 16/API 36 临时模拟器上恢复专项与相关集成回归 **14 项通过**。Windows 32 在本机从 1.1.0.31 原地覆盖升级并启动，数据库仍为 `user_version=4`、`integrity_check=ok`。详见 [RELEASE-37-32.md](RELEASE-37-32.md)。
- 上一版 SHA-256：Android APK `11a5040bfb8fce7279b3022003d2b7944e768ffb22a1146e76686846d6948418`；Windows 安装程序 `8b13a23e6b40210f3a307d30243d8b6fbb306526220463a1cea4bccb703d0564`。
- 更早版本：Android [1.1.0.36](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-36) 与 Windows [1.1.0.31](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-31)。两版把 **应用更新** 入口移到“我的”页顶部，并包含「大师兄」默认片源配置与多源直连补充。Android 继续使用 2026-10-23 固定正式证书；Windows 安装程序未代码签名。
- **数据库迁移热修复（2026-12-21 夜）**：Windows 1.1.0.30 / Android 1.1.0.35 遇到 `user_version=3` 但 `ad_markers` 表已存在的旧数据库时，v4 迁移重复建表会报 `table ad_markers already exists`，Windows 显示「启动未完成」。1.1.0.36 / 1.1.0.31 将迁移改为 `CREATE TABLE IF NOT EXISTS`，保留业务数据并把原库正常升到 v4；Windows 30 已无法启动时可直接覆盖安装 31，无需卸载或删除数据库。详见 [RELEASE-36-31.md](RELEASE-36-31.md)。旧版 Release 说明已加已知问题提示。
- **Android 签名问题已修复（2026-12-21）**：1.1.0.31/32/33 使用旧证书 `fa11be18…`，而 1.1.0.26–1.1.0.30 使用正式证书 `9281b4df…`。已安装 26–30 版的设备覆盖安装 31–33 会报 MIUI 安装失败 -7“与已安装应用签名不同”。已从外层工作区备份恢复 2026-10-23 正确密钥并校验指纹，发布与 26–30 同证书的 Android 1.1.0.34（versionCode 34，Release id `491187585`），后续 1.1.0.35–1.1.0.38 继续沿用。已安装 26–30 或 34–37 版用户可直接覆盖升级到当前 1.1.0.38 并保留数据；31–33 旧证书用户需先备份、卸载一次再安装最新版。详见 [ANDROID-SIGNING-INCIDENT-20261221.md](ANDROID-SIGNING-INCIDENT-20261221.md)、[ANDROID-BUILD-34.md](ANDROID-BUILD-34.md) 与 [WINDOWS-BUILD-29.md](WINDOWS-BUILD-29.md)。
- 1.1.0.36 / 1.1.0.31 验证（2026-12-21）：干净发布提交 `c0a2ddc` 上 `flutter test` 为 **237 项通过、2 项跳过**；`flutter analyze lib test integration_test` 无 issue。Android 1.1.0.36 的 v2 签名与 16 KB 对齐检查通过，证书为固定的 `9281b4df…`；Windows 1.1.0.31 安装程序与主程序未代码签名。Windows 31 已在本机从出现迁移错误的 1.1.0.30 原地覆盖并启动，原数据库升到 v4、完整性 ok。未重跑 Android 集成测试或完整 Windows 自更新；详见 [RELEASE-36-31.md](RELEASE-36-31.md)。
- 1.1.0.36 / 1.1.0.31 SHA-256：Android APK `df983c2b1c5108e835adef6cd95e536bbc4e998af279371395e32630742508c7`；Windows 安装程序 `16e20a07d7180b53522e67cc910d319986cd2cbc2d1c22cfa82e29dbd6fdbea4`。
- 发布前验证（2026-12-21，现已包含在本版）：隔离 Android 36 模拟器运行 Debug 构建时，新顶部卡片可见，点击“检查更新”被真实 `PackageManager` 返回的 Debug 证书拦截；真机 ADB 查到 1.1.0.28 的已下载旧证书 1.1.0.33 缓存会遮蔽新版本检查。具体证据和边界见[检查更新入口与提前验签归档](../docs/归档/对话记录/2026-12-21-检查更新入口与提前验签.md)。
- **用户手机已升级（2026-12-21 22:16）**：重新核对后确认手机实际为官方 1.1.0.28，而非 33；界面里的“新版本 1.1.0.33 已下载”是待安装缓存。核对已发布 34 的哈希与固定证书后，通过 `adb install -r` 覆盖安装成功，未卸载或清数据。重启后系统显示 `versionCode=34`，安装包 SHA-256 与官方 34 相同；更新器清除了旧缓存，界面显示“已是最新版本 1.1.0.34”，手动检查也返回同一结果。见[实际升级记录](../docs/归档/对话记录/2026-12-21-手机覆盖安装官方34.md)。发布 35 后手机已断开，未对它执行新包安装。
- [Android 1.1.0.31](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-31) 与 [Android 1.1.0.32](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-32) 缺少「大师兄」片源配置，且 31–33 均使用旧证书；请改用已修复签名的 1.1.0.34。历史版本仍可下载。[Windows 1.1.0.27](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-27) 基于提交 `171fb0a`。

日期：2026-12-16（Asia/Shanghai）完成 Android 实现、复审与合并；2026-12-17 从 `main` 合并提交 `33465ef281bcd1e48e18609750b51852bd756840` 正式发布 Android v21。同日发布 Windows 第 21 版，2026-12-18 发布 Android 第 26 版，2026-12-20 用最新 `main` 重建并替换 Android 第 26 版附件，并发布 Windows 第 22 版、Android 第 27 版、Android 1.1.0.28、Windows 1.1.0.24、Android 1.1.0.29、Windows 1.1.0.25、Android 1.1.0.30 与 Windows 1.1.0.26。Android 更新器最初的开发记录来自独立仓库 `shanhaiguanwu/qingying` 的 PR 分支 `feat/android-in-app-update`、PR `#1`；初轮实现提交 `64846c498a7cd2309aadb329ed31c69187acfa57`，首轮修复提交 `cffd51143031771200120bd117413c517b364e6e`，基线 `625fb4f63ad4456a5ee5fdfce1efdab58cf3c99b`。本文件描述当前行为，首轮实现记录单独标为历史。

## 结论与发布状态

- 在 Android 和 Windows 的“我的”页顶部放置 **应用更新** 卡片：直接显示当前版本或更新状态，提供醒目的 **检查更新** 按钮，**更新通道** 也在卡片内。检查前、下载后和打开系统安装器前，Android 都会通过 `PackageManager` 核对官方正式签名证书；下载后还核对包名和构建号，旧证书或非正式签名不能进入可安装状态。最终 APK 签名仍由 Android 系统安装器校验，Windows 安装程序未代码签名、只核对 GitHub 官方提供的 SHA-256。应用启动后静默检查一次 GitHub Release；手动检查在可下载、已是最新或上次失败时都会重新请求，检查中则共用当前请求；已下载或下载中则打开当前进度，不重新查询。默认先走国内镜像 `gh-proxy.com`，失败时自动回退 GitHub 官方直连；可切换官方直连或自定义 http(s) 镜像前缀。
- 发现更高版本时，在应用内查看版本说明、下载安装包、显示进度、取消或关闭弹窗继续当前进程内的下载。网络中断或进程重启后可重试续传（取决于更新源是否支持 Range）；下载完成后核对 SHA-256，校验通过的待安装包重启后仍可恢复。Android 安装前由系统验证应用签名；Windows 运行 Inno Setup 安装程序，关闭占用文件的旧进程，安装后重新打开新版本。
- 历史 [Android 1.1.0.34](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-34) 提供通用 APK 和同名 `.sha256`，已恢复正确正式签名并包含「大师兄」默认片源等内容；已安装固定正式证书版本的用户可直接覆盖升级，31–33 旧证书用户需先卸载一次再安装最新版。[Android 1.1.0.33](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-33) 为旧证书版本，仍可下载。第 20 版及更早版本需手动升级。覆盖安装仍要求包名、签名一致。
- 历史 [Windows 1.1.0.29](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-29) 提供 x64 安装程序、`SHA256SUMS.txt` 和第三方许可说明；[Windows 1.1.0.28](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-28) 仍可下载。
- 本功能是**应用启动时的主动检查 + 设置内手动检查**，不是 GitHub webhook、服务端推送或后台常驻轮询。**没有 Android 前台服务、WorkManager 或系统通知续传**：关闭弹窗只保持当前应用进程内的下载；退出应用或系统回收进程会中断，之后只有用户再次点击下载才会重试。

## 行为与实现

### 更新源和版本

- 仓库固定为 `shanhaiguanwu/qingying`。Android Release 标签必须是 `qingying-v<主>.<次>.<修订>-<build>`，对应资产为 `qingying-<主>.<次>.<修订>-<build>-release.apk` 和同名的 `.apk.sha256`。Windows Release 标签必须是 `qingying-windows-v<主>.<次>.<修订>-<build>`，对应资产为 `Qingying-<主>.<次>.<修订>-windows-x64-setup.exe` 和多行 `SHA256SUMS.txt`（安装程序版本名 `1.1.0`，但标签保留构建号 `-21`）。两个平台分别筛选自己的标签，Windows 优先排列的 Release 不会遮住 Android，反之亦然。资产地址由固定仓库和已校验标签生成，不采用 Atom 中嵌入的下载链接。
- 读取 GitHub Releases API `https://api.github.com/repos/shanhaiguanwu/qingying/releases?per_page=100`；每次请求附加 `qingying=<毫秒时间戳>` 避免缓存。解析时过滤 `draft`、`prerelease`、标签无效或缺少本平台安装包与校验文件的 Release，并按版本号（构建号优先）选最高版本，而不是相信返回顺序。GitHub 返回的 asset `digest`（`sha256:`）与 `size` 会保留，并在取得 `.sha256` 校验文件时和下载完成后分别比对，不一致拒绝更新。非 JSON 响应仍可按旧 Atom 文本格式解析。标题和正文用于界面说明（正文转为纯文本并限制 2000 字）。没有适用于当前平台的 Release 时，错误明确写“还没有可用的 Android/Windows 发布版本”。
- `versionCode`/构建号优先比较，避免版本名更高而构建号更低时错误升级。Android 启动时及每次检查更新前都通过原生通道读取已安装 APK 的 `PackageManager` 版本名和 `versionCode`，实际设备版本优先于编译常量并立即刷新“当前版本”显示。Windows 使用 Flutter 编译期 `appBuildName`/`appBuildNumber`，构建脚本传入 `pubspec.yaml` 的版本名和构建号；`lib/app_version.dart` 的 Android 回退常量须与 `android/version.properties` 对齐，Windows 默认常量与 `pubspec.yaml` 对齐，测试会检查两套值。
- **版本显示规则（2026-12-20 起）**：对外统一写 `<主>.<次>.<修订>.<构建号>` 这样的点分纯数字（如 `1.1.0.28`），不使用「（第 N 版）」等括号说明；每次发布把最后一段按构建号加一。发布标题也按此规则（如「清影 Android 1.1.0.28」）。更新公告只写用户可感知的改动和必要安装说明，不写测试、排查或过程细节。
- `android/app/build.gradle.kts` 直接读取 `android/version.properties` 设置 Android 的 `versionName`/`versionCode`，不再从共享 `pubspec.yaml` 取 Android 版本。`pubspec.yaml` 的版本属于 Windows；当前 Android 为 `versionName=1.1.0`、`versionCode=38`，Windows 为 `1.1.0+33`。Windows 安装程序将 `AppVersion` 写成 `<版本名>+<构建号>`，可执行文件 `FileVersion`/`ProductVersion` 也为 `1.1.0+33`。
- **只发布 universal APK。** Flutter 的 `--split-per-abi` 会给各 ABI 的 `versionCode` 加 `1000 × ABI 偏移`，与 Release 标签中的通用构建号不一致，设备会把自己判断为比更新源更新。Gradle 配置阶段检测到 `split-per-abi=true` 就拒绝构建并提示改用 `flutter build apk --release`。本地 Release 夹具可用 Gradle 属性 `qingyingVersionName`/`qingyingVersionCode` 临时覆盖版本，例如 `flutter build apk --release --android-project-arg=qingyingVersionName=1.2.0 --android-project-arg=qingyingVersionCode=220`；这只用于夹具，不要归档为发行包。
- 发布前必须保证标签、资产名、安装包内版本名/构建号和更新源一致。Android `.sha256` 是 `<64位十六进制>  <资产文件名>`，也接受大小写十六进制和可选的 `*`。Windows `SHA256SUMS.txt` 可包含多行；Windows 更新器会校验所有行格式，并只选择文件名与当前 setup 完全相同的条目，不会误拿其他资产的哈希。

### 通道、校验配对与回退

- 默认通道：国内镜像前缀 `https://gh-proxy.com/`，把完整 GitHub URL 接在前缀后。Atom 和安装包优先走所选通道。Windows 的 `SHA256SUMS.txt` 仅通过 HTTPS 直连官方 GitHub Release 获取，失败时停止下载。镜像下载失败后，官方安装包仍使用同一份官方清单校验。
- 元数据请求失败（网络错误、非 200、无效 Atom、无匹配 Release）时用 GitHub 官方地址重试一次，结果中记录实际来源并标记回退；界面和“已是最新”提示显示实际来源。
- Android 每个通道使用**同一通道自己的校验文件和安装包**。镜像校验成功但下载的安装包哈希不符时，回退官方会重新取得官方校验值，绝不拿镜像的校验值验证官方文件；官方校验文件失败也不会沿用镜像值。一个通道失败后继续尝试下一个通道，最终失败文案按 `渠道：原因` 保留每个通道的具体失败，不再只显示最后一个官方错误。
- 可切换 `GitHub 官方直连` 或 `自定义镜像`。自定义前缀只接受绝对 http(s) 地址，禁止账号信息、查询参数和片段，统一补齐末尾 `/`。设置保存在 `SharedPreferences`：`appUpdateChannel`、`appUpdateCustomMirror`、`appUpdateSkippedBuild`，以及待安装记录 `appUpdatePending`。
- 切换通道会递增检查代际，使在途旧检查的结果失效，不能覆盖新通道的选择、状态或提示；如果还在轮询启动/手动检查，会共享仍在进行的检查。切换不会丢弃正在下载或已校验的安装包。

### 启动、恢复与提示

- `Bootstrap.load()` 在恢复会话后先 `await updater.initialize()`，再以非阻塞方式调用一次 `checkOnLaunch()`；读取待安装记录、校验恢复条件在启动检查之前完成，每个应用进程最多自动检查一次。
- 待安装记录是 JSON，包含 Release 元数据、平台、校验值、通道、实际来源是否经自动回退、文件路径与字节数。启动时核对记录格式、平台一致、版本高于当前安装版本、路径位于本平台更新缓存的 `updates/` 且文件名与资产匹配、文件存在且长度一致；通过后恢复“更新已下载”和可安装路径，不重复联网或下载。缺失平台字段的旧 Android 记录按标签格式识别，不因升级到双平台版而丢失。文件缺失或记录损坏会清除记录并清理旧安装包和分片。SHA-256 在进入待安装状态前已对完整文件核对；Android 恢复时和运行安装器前重新通过 `PackageManager` 核对 APK 证书、包名与构建号，但不重新计算完整 APK 的 SHA-256。Windows 只恢复带有官方校验来源标记的记录，恢复和运行安装程序前均重新计算文件的 SHA-256，与保存的官方摘要比对。校验失败时清除记录和缓存。Android 缓存根为临时目录，Windows 为 `%LOCALAPPDATA%/Qingying/update-cache`（与 Windows 原生安装桥接允许的目录一致）。
- 清理只处理应用自己的更新缓存：到达待安装状态、有效恢复或清理无效待安装记录时删除旧 APK/EXE，并清理分片（保留当前待安装包）；用户取消下载（包括取消校验请求）也清理分片。没有待安装记录的正常启动只清理旧安装包，保留可用于后续续传的分片；普通网络失败、重试或下载中也不删除分片。
- 新版本构建号高于上次“稍后”记录时才自动弹窗。“稍后”在关闭对话框前持久化当前构建号，并保留已下载的待安装包；下次启动不因同一构建重复提示，更高构建仍会提示。手动检查始终可以显示对话框。
- 手动检查若正在下载或已有待安装包，直接显示现有对话框，不重新联网；若处于可更新、已是最新或失败状态，则总是重新请求更新源。检查中再次点击共用同一个请求。对话框有进程内互斥保护，并发检查不会叠加多个弹窗。手动检查成功后显示本次结果；在已有更新提示时刷新得到更高版本会替换为新的 Release。
- 有新版本时显示当前版本、新版本、发布标题、Release 说明、来源/回退和校验说明。校验说明明确：Android 使用所选通道的摘要，Windows 使用 GitHub 官方清单。SHA-256 用于校验文件完整性，不证明发布者身份；HTTP 或不可信镜像可能篡改内容、泄露更新请求或无法连接。Android 还会提前核对当前安装包与下载包的正式签名证书、包名和构建号；最终 APK 签名仍由 Android 系统安装器验证。Windows 明确提示安装包未进行代码签名，并说明运行安装程序会关闭并重新打开应用。
- 自动检查失败不打断启动；在设置中可手动重试并看到 Spinner、错误提示或“已是最新版本”。

### 下载、续传、校验和系统安装

- 用户明确点击“下载并安装”（Android）或“下载更新”（Windows）后才下载安装包。下载上限为 **256 MiB**（`maxUpdateBytes`，可按构造参数调整）：先检查响应声明的 `Content-Length`，再流式累计检查实际写入字节，未知长度也受限制。超限会取消响应并清理分片，不留下可安装文件。
- 文件流式写入应用缓存 `updates/` 下与 URL 和预期 SHA-256 绑定的 `<资产名>.<key>.part`；只有完整校验通过才重命名为最终 `<资产名>` 并进入待安装状态。界面显示已下载/总字节、百分比；服务器未声明总长度时至少显示已下载字节并使用不确定进度，不伪造总数或百分比；关闭弹窗不取消下载，进度仍可从设置进入。
- 网络中断或进程被杀后保留当前分片。下一次用户点击下载时如更新源支持 `Range`，用 `Range: bytes=<已有长度>-` 请求并从该分片续传；验证 `206`、`Content-Range` 起点/范围、数字总大小和实际响应长度，并继续执行同一大小上限。`Content-Range` 总长为 `*` 时无法核对完整文件边界，按无效续传拒绝并清理分片。服务端忽略 Range 返回 `200` 时截断重写，不把完整响应追加到旧分片；`416` 或无效续传范围会清理分片并给出可重试错误。服务端只返回未到文件尾的部分 `206`，或响应提前结束、没有达到声明的单段/总长度时，保留已收到的有效前缀并提示重试；下一次重试从新的分片长度继续请求 Range，不把它误报为 SHA-256 不符。不同版本、通道或预期哈希不会复用彼此的分片。
- 下载后拒绝 HTML 页面和空文件。Android 要求有效 ZIP 头（`PK\x03\x04`/`PK\x05\x06`），Windows 要求有效 PE：DOS `MZ` 头、`e_lfanew` 指向的 `PE\0\0` 签名，不能仅凭 `MZ` 前缀通过。计算完整文件的 SHA-256。取消、网络以外的确定性失败（超限、无效响应、HTML、校验不符、响应超出声明长度等）或无效续传都会清理当前分片；`404`/`410` 等非 2xx HTTP 拒绝也清理当前分片；连接中断/超时保留分片等待续传。取消下载还会移除待安装记录并清理分片，不进入可安装状态。
- 拿到 100% 后哈希仍可能持续数秒，此间取消也不会把文件重命名交付。只有校验通过、保存 `appUpdatePending` 成功后才进入“更新已下载”；保存失败作为下载失败提示，不暴露可安装路径。成功或取消后更新缓存清理不会误删当前待安装 APK。
- 校验通过才由原生 `installUpdate` 处理。Android 只允许规范化后位于 `cacheDir/updates/` 内的 `.apk`，通过 `FileProvider`（authority `${applicationId}.updatefileprovider`）授予临时只读 URI，以 `ACTION_VIEW` 拉起 Android 包安装器。Windows 原生桥接只允许规范化后位于 `%LOCALAPPDATA%/Qingying/update-cache/updates/` 内的 `.exe`，再用 `ShellExecuteExW("open")` 启动安装程序；路径比较不区分大小写，并且检查父目录、普通文件及 `.exe` 后缀。原生桥接把结果解析为强类型 `InstallUpdateOutcome.started` 或 `InstallUpdateOutcome.permissionRequired`；原生返回未知字符串或 null 时抛出 `PlatformException(code: invalid_install_result)`，不再静默当作“无权限”。
- 未授权“安装未知应用”时打开系统对应设置页并返回 `permission`，界面提示允许后返回再点“安装更新”。`REQUEST_INSTALL_PACKAGES` 已声明；实际签名和覆盖安装确认由 Android 系统完成。
- Android 系统使用同一包名和签名时覆盖安装并保留应用数据；无法覆盖不同签名的包，且不允许降级。Windows Inno Setup 安装程序以 `CloseApplications=force` 关闭占用文件的清影进程，不自动重启旧进程，安装完成后通过 `[Run]` 启动新版本；`AppId=QingyingWindows` 和同一默认安装目录使安装程序覆盖升级，保留 `%APPDATA%/app.qingying/qingying` 的片库、历史和设置。安装程序未进行代码签名；Windows 安装与启动权限由系统正常桌面用户流程控制。

## 发布新版本的约定

1. 修改 `android/version.properties` 的 `VERSION_NAME` 和 `VERSION_CODE`，同步 `lib/app_version.dart` 的 Android 回退常量（测试会检查）。Windows 发行时同步修改 `pubspec.yaml` 的 `version:` 和 `lib/app_version.dart` 的 Windows 默认常量。Android 夹具可用上面的 `--android-project-arg` 临时覆盖，不需要改文件。
2. 用 `flutter build apk --release --dart-define-from-file=.local/original-defines.json` 构建 universal APK（**必须带该参数**，让「大师兄」为默认片源；缺少时 `hasPrimaryConfig=false`，会退化为纯多源直连且没有「大师兄优先」开关）。不要使用 `--split-per-abi`；Gradle 会拒绝该配置。必须确认 `.local/release-signing.properties` 指向 2026-10-23 的正式密钥 `qingying-release-20261023.jks`，**构建后用 `apksigner verify --print-certs` 核对证书 SHA-256 等于上一正式版的 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`**（本机默认配置曾指向 2026-10-21 旧密钥 `fa11be18…`，导致 31–33 失去覆盖升级能力）。构建后再确认三个 ABI 的 `libapp.so` 含 original-defines 三组值，并在设备上确认「我的」页有已开启的「大师兄优先」。
3. 在 `shanhaiguanwu/qingying` 创建正式 Release（不要用预发布；Releases API 解析会过滤草稿和预发布），标签严格为 `qingying-vX.Y.Z-B`，其中 B 是该 APK 的 Android `versionCode`。标题按点分数字规则（如「清影 Android 1.1.0.28」），更新公告保持简短。
4. 上传 `qingying-X.Y.Z-B-release.apk` 和 `qingying-X.Y.Z-B-release.apk.sha256` 两个公开资产，校验文件内容为 `<apk 的 SHA-256>  <资产名>`。原 APK 和校验资产必须来自同一构建。
5. 已安装旧构建的用户启动或手动检查后会看到该 Release。v20 及更早版本没有本功能，仍需一次性手动升级到 v21 或更高版本。

6. Windows 发行使用 `pwsh -NoProfile -File .\windows\release\build.ps1`（可带 `-Flutter`、`-InnoSetup`、`-VcRuntimeDirectory`）构建 `build/windows/installer/<版本>/Qingying-<版本>-windows-x64-setup.exe` 及 `SHA256SUMS.txt`。在 `shanhaiguanwu/qingying` 创建正式 Release，标签严格为 `qingying-windows-vX.Y.Z-B`，上传安装程序 exe 和多行 `SHA256SUMS.txt`（可同时附 `THIRD-PARTY-NOTICES.txt`）。旧 Windows 1.0.0 没有更新入口，需要用户先手动安装一次带本功能的 1.1.0 或更高版本。

## 正式发布与校验记录

### Android 1.1.0.36 与 Windows 1.1.0.31（2026-12-21 夜，数据库迁移热修复）

- 修复提交 `a2f9ec9` 将 v4 的 `CREATE TABLE ad_markers` 改为 `CREATE TABLE IF NOT EXISTS ad_markers`；版本提交 `c0a2ddcb7dcd8f40a6d5c0be2ccea80b9deb94fb` 提升 Android 36 / Windows 31。两个 tag 均指向该版本提交，已推送 `main`。
- Android：[tag `qingying-v1.1.0-36`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-36)，Release id `491404828`，发布 `2026-12-21T15:15:13Z`。归档 `dist/release-36-31/qingying-1.1.0-36-release.apk`：107,978,217 字节，SHA-256 `df983c2b1c5108e835adef6cd95e536bbc4e998af279371395e32630742508c7`；同名 `.sha256` 97 字节；universal 三 ABI、V2 固定证书和 16 KB 对齐通过。
- Windows：[tag `qingying-windows-v1.1.0-31`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-31)，Release id `491405782`，发布 `2026-12-21T15:15:15Z`，设为仓库 Latest。归档 `dist/release-36-31/Qingying-1.1.0-windows-x64-setup.exe`：28,969,249 字节，SHA-256 `16e20a07d7180b53522e67cc910d319986cd2cbc2d1c22cfa82e29dbd6fdbea4`；`SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节。
- 干净发布提交全量测试 **237 项通过、2 项跳过**；`flutter analyze lib test integration_test` 无 issue。新增 `library_migration_test` 回归构造 `user_version=3` 且已有 `ad_markers` 的数据库并放入收藏/广告标记，验证打开成功、版本变 4 且数据保留。
- 本机 Windows 从遇到迁移错误的 1.1.0.30 原地覆盖 1.1.0.31，未卸载或删库。安装后 exe 与 app.so 哈希和构建产物一致，进程正常响应；原 `qingying.db` 从 `user_version=3` 升到 `4`、`integrity_check=ok`，收藏/历史/广告标记计数仍为 0（该库原本无业务记录）。原 DB 已临时备份；完整说明见 [RELEASE-36-31.md](RELEASE-36-31.md)。
- 上传后 GitHub API 报告的五个资产 size/sha256 digest 均与本地一致。旧版 35/30 的 Release 资产未替换，只在其说明顶部追加了已知问题和新版链接。未重新下载大资产；未重跑 Android 集成测试；手机仍为 1.1.0.34（发布 35 后 ADB 断开），未安装 Android 36。

### Android 1.1.0.35 与 Windows 1.1.0.30（2026-12-21 晚）

- 发布提交 `64a39a862da5219cdb672393058a62df32ab36eb`（基于 `c9c8f5f`，仅提升双端构建号）已推送至 `main`；两个 Release tag 都指向该提交，均为非草稿、非预发布，Windows 1.1.0.30 为仓库 Latest。为隔离主工作区原有的未提交 Windows 修改，本次从独立干净工作树构建。
- Android：[tag `qingying-v1.1.0-35`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-35)，Release id `491355250`，标题「清影 Android 1.1.0.35」，发布 `2026-12-21T14:44:47Z`。归档 `dist/release-35-30/qingying-1.1.0-35-release.apk`：107,978,221 字节，SHA-256 `0a1ea9de55e8a0f0cdcfbeb99294b2e4063eb364a8b0ae5f51600277ff694bc0`；同名 `.sha256` 97 字节。包名 `app.qingying.qingying`，versionName `1.1.0`，versionCode `35`；universal APK 含 `arm64-v8a`、`armeabi-v7a`、`x86_64`；V2 证书 SHA-256 为 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16` 通过。详见 [RELEASE-35-30.md](RELEASE-35-30.md)。
- Windows：[tag `qingying-windows-v1.1.0-30`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-30)，Release id `491356158`，标题「清影 Windows 1.1.0.30」，发布 `2026-12-21T14:44:54Z`。归档 `dist/release-35-30/Qingying-1.1.0-windows-x64-setup.exe`：28,968,127 字节，SHA-256 `1febb6af641bedd7e50aa0ed170036974a37c0f4dbcfec85fcb675bdcc174f40`；`SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节。主程序 FileVersion/ProductVersion 与安装程序 ProductVersion 为 `1.1.0+30`；安装程序与主程序 Authenticode 均为 `NotSigned`；Windows `data/app.so` 的本地混合片源参数和原片源摘要核验通过。详见 [RELEASE-35-30.md](RELEASE-35-30.md)。
- 上传后 GitHub API 报告的五个资产 sha256 digest 与本地对应文件重新计算的 SHA-256 一致，size 也一致；Release tag 已解析到发布提交。尝试回下载 APK 时草稿 CDN 持续 0 字节，约 4 分钟后取消，未完成大资产二次回下载比对。**未做 Windows 安装程序实装/原地覆盖升级**；发布后尝试通过 ADB 把 35 安装到手机时设备已断开，未执行，手机未进入本版验证。

### Android 1.1.0.34 与 Windows 1.1.0.29（2026-12-21）

- 发布提交 `bbfd18a6bf5aa9e011f60961c9e03b844cb3fd46` 已推送至 `main`；两个 Release 的 tag 都指向该提交，均为非草稿、非预发布。GitHub API 报告的每个资产 sha256 digest 与本地对应文件重新计算的 SHA-256 一致。
- Android：[tag `qingying-v1.1.0-34`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-34)，Release id `491187585`，标题「清影 Android 1.1.0.34」，发布 `2026-12-21T12:38:40Z`。归档 `dist/release-34-29/qingying-1.1.0-34-release.apk`：107,978,137 字节，SHA-256 `75ea0db4831932f3183a8ff9085d229722cdd90412302ced9e55386a147915c0`；同名 `.sha256` 97 字节。安装包 versionName `1.1.0`、versionCode `34`，包名 `app.qingying.qingying`，universal APK 含 `arm64-v8a`、`armeabi-v7a`、`x86_64`；v2 签名证书 SHA-256 为 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`（与 26–30 一致）；`zipalign -c -P 16` 通过；三个 ABI 的 `libapp.so` 均含 original-defines 三组值（3/3）。详见 [ANDROID-BUILD-34.md](ANDROID-BUILD-34.md)。
- Windows：[tag `qingying-windows-v1.1.0-29`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-29)，Release id `491188823`，标题「清影 Windows 1.1.0.29」，发布 `2026-12-21T12:39:04Z`，为仓库当前 Latest。归档 `dist/release-34-29/Qingying-1.1.0-windows-x64-setup.exe`：28,967,186 字节，SHA-256 `8db32d3e04c1b00089e9610dbb119a9339243c9b4e9acb8e3ba0527c5ee1cd93`；`SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节，三份资产均上传。可执行文件 `FileVersion`/`ProductVersion` 与安装程序 ProductVersion 为 `1.1.0+29`；`data/app.so` 含 original-defines 三组值（3/3）；安装程序 `NotSigned`（未代码签名）。隔离安装/启动/卸载验证通过，验证后已恢复本机原装 Windows 1.1.0+26 的注册信息与快捷方式。详见 [WINDOWS-BUILD-29.md](WINDOWS-BUILD-29.md)。
- 本轮核验使用 GitHub API 的发布元数据与资产 digest，并重新计算本地归档的 SHA-256；没有重新下载大资产。未做 Android 真机/模拟器安装升级、本轮 Android 集成测试或真实片源在线播放，也未做 Windows 原地覆盖升级或完整应用内自更新验收。

### Android 1.1.0.33（2026-12-21）

- 基于 `main` 的 `f5df600`，仅将 Android 构建号 32→33 并更正构建/发布文档；versionName `1.1.0`，versionCode `33`，对外显示 `1.1.0.33`。
- 修复 1.1.0.32 缺少「大师兄」片源：用 `flutter build apk --release --dart-define-from-file=.local/original-defines.json` 构建；三个 ABI 的 `libapp.so` 均含三组 original-defines 值。模拟器覆盖安装后首页显示「大师兄 · 多源补充」，「我的」页「大师兄优先」默认开启。
- 标签 [`qingying-v1.1.0-33`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-33) 指向 `c213b6a11995088073e82a4db271652208d59d9d`，Release id `490754726`，标题「清影 Android 1.1.0.33」，设为 Latest。发布后重新下载 APK 与 `.sha256`，字节与本地一致，摘要与校验文件及 API digest 一致。
- `dist/release-33/qingying-1.1.0-33-release.apk`：107,978,137 字节，SHA-256 `749a294d6e86700488af8b9e86f9a1c8055d670597254ecdcc60acc338c5f47f`，`.sha256` 97 字节。`flutter test` 228 项通过、2 项跳过；签名 v2 固定指纹通过，`zipalign` 16 KB 通过。详见 [RELEASE-33.md](RELEASE-33.md)。

### Android 1.1.0.32（已由 1.1.0.33 修复；2026-12-21）

- 基于最新 `main` 提交 `c1deaf24f4f23238b5084da66dc5865f01abedea`，仅提升构建号并同步文档；versionName `1.1.0`，versionCode `32`，对外显示 `1.1.0.32`。
- 标签 [`qingying-v1.1.0-32`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-32)，Release 标题「清影 Android 1.1.0.32」，设为 Latest。
- `dist/release-32-28/qingying-1.1.0-32-release.apk`：107,732,377 字节，SHA-256 `d58b43ba1603517e9c9b28e6caed8510486ac0a6f99bc8302352628667181696`，`.sha256` 97 字节。`flutter test` 228 项通过、2 项跳过；Android 集成测试 2 项通过；签名 v2 固定指纹通过，`zipalign` 16 KB 通过。详见 [RELEASE-32.md](RELEASE-32.md)。
- **缺陷**：构建时漏传 `--dart-define-from-file=.local/original-defines.json`，三个 ABI 的 `libapp.so` 均不含 original-defines，退化为纯多源直连、缺失「大师兄」片源。该 Release 保持原样不改写，由 1.1.0.33 接替 Latest。

### Windows 1.1.0.28（2026-12-21）

- 基于同一 `main` 提交 `c1deaf2`；versionName `1.1.0`，构建号 `28`，对外显示 `1.1.0.28`。
- 标签 [`qingying-windows-v1.1.0-28`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-28)，Release 标题「清影 Windows 1.1.0.28」。
- `dist/release-32-28/Qingying-1.1.0-windows-x64-setup.exe`：28,966,549 字节，SHA-256 `8de4543522e940372ed64e92821b93636743b46f7244fdb3ab508ac0df34edc8`；`SHA256SUMS.txt` 104 字节，`THIRD-PARTY-NOTICES.txt` 1384 字节。静默安装/启动/卸载通过，`FileVersion`/`ProductVersion` 为 `1.1.0+28`。详见 [WINDOWS-RELEASE-28.md](WINDOWS-RELEASE-28.md)。
- 发布包复核：重新下载 GitHub 上的安装程序并静默安装到测试目录，安装出的 `data/app.so` 与构建产物哈希一致，且二进制中检索到 original-defines 三组值及「大师兄优先」文案，确认 Windows 1.1.0.28 包含「大师兄」片源配置。

### Android 1.1.0.31 与 Windows 1.1.0.27（2026-12-21）

- 基于提交 `171fb0a`，包含播放中“标记广告”功能；Android `qingying-v1.1.0-31`，APK 107,732,377 字节，SHA-256 `41f0fe5524cb1bf8831f6172f19cfcd3dc129a50819aab55802e29a4d757b5b4`；Windows `qingying-windows-v1.1.0-27`，安装程序 28,967,563 字节，SHA-256 `508abfc1d24d06bd2a6abf671135c5e5c4ecda8155dd54372d5113a0b0129657`。

### Android 1.1.0.30（2026-12-20）

- 标签 [`qingying-v1.1.0-30`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-30) 指向 `8d290c135b7108a810b0d0e0acf02bf16864645d`，Release id `490092215`，已设为 Latest；versionName `1.1.0`，versionCode `30`，对外显示 `1.1.0.30`。
- `dist/qingying-1.1.0-30-release.apk`：107,961,693 字节，SHA-256 `dadef72e17ac85c0aae97b7e83c829c7ad65f6283323c25a55165a9a8b46d6a8`，`.sha256` 95 字节。`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过；签名 v2 固定指纹通过，`zipalign` 16 KB 通过。详见 [RELEASE-30.md](RELEASE-30.md)。

### Windows 1.1.0.26（2026-12-20）

- 标签 [`qingying-windows-v1.1.0-26`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-26) 指向 `8d290c135b7108a810b0d0e0acf02bf16864645d`，Release id `490091793`；versionName `1.1.0`，构建号 `26`，对外显示 `1.1.0.26`。
- `dist/Qingying-1.1.0-windows-x64-setup.exe`：28,963,317 字节，SHA-256 `320ec5f1e3716bacda30716ab28f4a428bb34ca94b3a62a10ccd86c4754848fc`；`SHA256SUMS.txt` 104 字节，`THIRD-PARTY-NOTICES.txt` 1384 字节。`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过；从 1.1.0.25 原目录覆盖安装通过，`FileVersion`/`ProductVersion` 为 `1.1.0+26`。详见 [WINDOWS-RELEASE-26.md](WINDOWS-RELEASE-26.md)。

### Android 1.1.0.29（2026-12-20）

- 标签 [`qingying-v1.1.0-29`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-29) 指向 `8b307b3fbbe2eb375979e945bb5add453b0582bb`，Release id `490060198`，已设为 Latest；versionName `1.1.0`，versionCode `29`，对外显示 `1.1.0.29`。
- `dist/qingying-1.1.0-29-release.apk`：107,961,693 字节，SHA-256 `52bd47f871804564d679b5e4126be1035696f2d02c10c5a07d604999974514c9`，`.sha256` 95 字节。`flutter analyze` 无问题；`flutter test` 218 项通过、2 项跳过；签名 v2 固定指纹通过，`zipalign` 16 KB 通过。详见 [RELEASE-29.md](RELEASE-29.md)。

### Windows 1.1.0.25（2026-12-20）

- 标签 [`qingying-windows-v1.1.0-25`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-25) 指向 `8b307b3fbbe2eb375979e945bb5add453b0582bb`，Release id `490059787`；versionName `1.1.0`，构建号 `25`，对外显示 `1.1.0.25`。
- `dist/Qingying-1.1.0-windows-x64-setup.exe`：28,963,404 字节，SHA-256 `dab16a3ef255b6ca6517bc7b93da968db60802035a2ca1b246388d721ff86ee4`；`SHA256SUMS.txt` 104 字节，`THIRD-PARTY-NOTICES.txt` 1384 字节。`flutter analyze` 无问题；`flutter test` 218 项通过、2 项跳过；静默安装/启动 5 秒/卸载通过，`FileVersion`/`ProductVersion` 为 `1.1.0+25`。详见 [WINDOWS-RELEASE-25.md](WINDOWS-RELEASE-25.md)。

### Windows 1.1.0.24（2026-12-20）

- 标签 [`qingying-windows-v1.1.0-24`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-24) 指向 `0a93a699ecff4a7be9bf30d19dbbd4be68a172db`，Release id `489994618`，已设为 Latest；versionName `1.1.0`，构建号 `24`，对外显示 `1.1.0.24`。
- `dist/Qingying-1.1.0-windows-x64-setup.exe`：28,959,821 字节，SHA-256 `505de8a10dc4577ac4aa75a6eaa5530871ae319ead1081659c555d3c49790d70`；`SHA256SUMS.txt` 104 字节，`THIRD-PARTY-NOTICES.txt` 1384 字节。安装程序未做代码签名。
- `windows/release/build.ps1` 去掉 `--dart-define=PUBLIC_BUILD=true`，改为必带 `--dart-define-from-file=.local/original-defines.json`，恢复 Windows 版「大师兄」片源。`flutter analyze` 无问题；`flutter test` 213 项通过、2 项跳过；静默安装/启动/卸载通过，`FileVersion`/`ProductVersion` 为 `1.1.0+24`。详见 [WINDOWS-RELEASE-24.md](WINDOWS-RELEASE-24.md)。

### Android 1.1.0.28（2026-12-20）

- 标签 [`qingying-v1.1.0-28`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-28) 指向 `14dba233f8f4dd49ceb7668d0832c0bea7e6b6d8`，Release id `489957167`，已设为 Latest。包名 `app.qingying.qingying`，versionName `1.1.0`，versionCode `28`，对外显示 `1.1.0.28`。
- `dist/qingying-1.1.0-28-release.apk`：107,945,309 字节，SHA-256 `0363dfd312021b9ab1c449348f5e30541bea49a8526cc83e3c15abe486c35bdb`；GitHub API 的 asset digest 一致，`qingying-1.1.0-28-release.apk.sha256` 95 字节。
- 修复 1.1.0.26/27 本地重建漏 `--dart-define-from-file=.local/original-defines.json` 导致的「大师兄」片源消失；更新检查改读 GitHub Releases API 并校验 asset digest/size，版本显示改为点分数字。`flutter analyze` 无问题；`flutter test` 213 项通过、2 项跳过；真机 `2ce4377b` 覆盖安装冷启动 149 ms。详见 [RELEASE-28.md](RELEASE-28.md)。

### Android 第 27 版（2026-12-20）

- 标签 [`qingying-v1.1.0-27`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-27) 指向 `47065a188a1d9bc3226ecf51277d5c0297e93c8a`，发布后为 Latest。包名 `app.qingying.qingying`，版本 `1.1.0`，构建号 `27`。
- `qingying-1.1.0-27-release.apk` 共 107,699,549 字节，SHA-256 为 `d22065c9d0fb583e3acca31973d2819c3c1f232a87e3397d0d798ba86f086d8b`；`qingying-1.1.0-27-release.apk.sha256` 95 字节。GitHub 返回的 APK 摘要、下载文件、本地 dist 文件与校验文件一致。
- 本版新增「我的 → 片源 → 导出 / 导入片源配置」。`flutter analyze` 无问题；`flutter test` 211 项通过、2 项跳过。APK 签名证书与第 26 版一致，v2 签名通过，`zipalign` 16 KB 通过。本轮未在设备上重新执行覆盖安装或线上更新流程。

### Android 第 26 版（2026-12-18 首发，2026-12-20 重建）

- 2026-12-18 首发标签 `qingying-v1.1.0-26` 指向 `ef3786a1bf59fc4bf0595c0cef167d103270dbf3`，原附件 106,682,421 字节、SHA-256 `ad0d0dc180d4dcca9f0bf19865eb07c4ac46d10ee60ae17135968176e120ab25`。该附件已于 2026-12-20 被同一 Release 的重建资产替换，旧摘要仅保留作历史记录。
- 2026-12-20 用 `main` 最新代码 `76788bc2025fe88aec9e0d18c9c3321727b3292d` 重新构建并上传，标签同指 `76788bc2025fe88aec9e0d18c9c3321727b3292d`；Windows 第 22 版发布后 GitHub 的 Latest 移至该版。包名 `app.qingying.qingying`，版本 `1.1.0`，构建号 `26`。
- 重建后的 `qingying-1.1.0-26-release.apk` 共 107,535,501 字节，SHA-256 为 `3b5a1cd8bee0ec00d6f0c748a183243389d8a4cff29a96e4104439a00f694d95`；`qingying-1.1.0-26-release.apk.sha256` 95 字节，内容为上述摘要、两空格和 `qingying-1.1.0-26-release.apk`。GitHub 返回的 APK 摘要、下载文件、本地 dist 文件与校验文件一致。详见 [RELEASE-26-REUPLOAD.md](RELEASE-26-REUPLOAD.md)。
- 重建对应 PR #3 的界面配色与播放页改版、本地混合片源改动，以及 `6317371` 的 Windows 继续观看帧覆盖修复。`flutter analyze` 无问题；`flutter test` 206 项通过、2 项跳过。APK 签名证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd` 与第 21 版一致，v2 签名通过，`zipalign` 的 16 KB 对齐检查通过。本轮未在设备上重新执行覆盖安装或线上更新流程。
- 2026-12-18 首发时的旧包验证：`flutter analyze` 未发现问题，常规测试 184 项通过、1 项跳过；`PUBLIC_BUILD=true` 后通过，Windows 第 21 版安装程序重建成功。该结果仅属已被替换的旧包。

### Windows 第 22 版（2026-12-20）

- 在 `main` 的 `76788bc` 基础上将 `pubspec.yaml` 的 Windows 版本和 `lib/app_version.dart` 的 `appVersionCode` 升为 `1.1.0+22` 后构建。包名不变，安装程序名 `Qingying-1.1.0-windows-x64-setup.exe`，标签 `qingying-windows-v1.1.0-22`。
- 正式附件 `Qingying-1.1.0-windows-x64-setup.exe` 共 28,914,579 字节，SHA-256 为 `420b90f5dc001e91ecddb5cf491b5fec285c5ef448a8d05875b5baea5fdbbe58`；`SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节。安装程序未做代码签名。
- `flutter analyze` 无问题；`flutter test` 206 项通过、2 项跳过。静默安装到临时目录退出 0，安装后的 `qingying.exe` `FileVersion`/`ProductVersion` 均为 `1.1.0+22`，启动未提前退出，卸载退出 0。详见 [WINDOWS-RELEASE-22.md](WINDOWS-RELEASE-22.md)。

### Windows 第 21 版（2026-12-17）

- 标签 [`qingying-windows-v1.1.0-21`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-21) 指向 `0f438f67b6790efcc39285aab71558e0ee71e45a`。正式附件 `Qingying-1.1.0-windows-x64-setup.exe` 共 28,830,124 字节，SHA-256 为 `f16d37f86e44689979ff101371a24dae36be7a0619370e4252d3b2c21d292d18`。
- 2026-12-18 从 `ef3786a` 重建的 Windows 安装包仍为第 21 版，摘要与正式附件不同，未替换线上文件。校验公开下载时请使用[同一发行页的校验清单](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-windows-v1.1.0-21/SHA256SUMS.txt)。

## 第 21 版修复与验证记录（历史）

### 静态与自动化测试

- `dart format`：本次改动的 Dart 文件已格式化；`flutter analyze`：通过，`No issues found!`。
- `flutter test --reporter expanded`：**173 项通过、1 项跳过**。首轮为 142 项通过、1 项跳过，首轮修复新增 19 项；首次复审加固新增 8 项；再次复审加固新增 4 项：总长为 `*` 的 `206` 不能把部分范围当成完整文件、实际回退来源随下载持久化且不被就绪后切换通道改写、原本直选的官方下载在活动下载中切换通道后不误标回退、就绪对话框切换通道后仍显示真实来源。首次复审覆盖范围短读与续传、超长响应、HTTP 拒绝清理、ZIP 头、缓存路径、切换后重试语义和 ready/failed 版本显示。修复轮已有覆盖：通道切换使旧检查失效（含手动检查在途切换后不弹旧结果、不误报已是最新）；可更新/最新/失败状态下手动重查；并发手动检查共用请求且只弹一个对话框；待安装状态“稍后”持久化并在重启后保留；启动恢复待安装文件、缺失/损坏记录清理；镜像校验值格式正确但 APK 错误时官方回退会重取官方校验；两侧通道错误合并；声明超限与未知长度流式超限；取消清理；断流 Range 续传、服务端忽略 Range 时重写、无效 `206` 清理；安装结果与版本常量测试。本轮也验证可用更新“稍后”先持久化再关闭、更新对话框直接展示完整校验/镜像风险说明、未知总长时显示已下载字节。
- `flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart`：通过。`flutter build windows --release`：通过；`build/windows/x64/runner/Release/qingying.exe` 的 `FileVersion` 与 `ProductVersion` 均为 **`1.0.0+20`**，确认 Android 升版不再改动 Windows 版本资源。Windows 端没有新增更新设置或行为，本轮没有启动 Windows 界面做手工回归。
- 未在自动化测试中模拟真实 Android 进程被系统杀死后的下载续传；续传由真实临时文件、可抛出断流异常的 HTTP 适配器和全新下载器实例验证。通道竞态、错误校验配对的官方回退、大小上限、取消清理同样由单元/界面测试验证。
- 修复轮一次全量运行曾在既有的 `test/hls_ads_test.dart` 文件重命名断言遇到 Windows `PathAccessException`（临时 `tasks.json.tmp` 被拒绝访问）；单独重跑 4 项通过，随后全量 161 通过/1 跳过。首次复审加固后全量 169 通过/1 跳过。再次复审首次全量又命中同一既有临时文件重命名，单独重跑该文件 4 项通过，随后全量 173 通过/1 跳过。该失败与更新功能无关，但保留记录。

### 构建与版本约束

- 修复后 `flutter build apk --release` 成功；`aapt dump badging` 显示 `app.qingying.qingying`、`versionName=1.1.0`、`versionCode=21`、minSdk 24、targetSdk 36，原生码 `arm64-v8a`、`armeabi-v7a`、`x86_64`。文件大小 **106,682,421 B**。
- 再次复审加固后重建并归档的 `dist/qingying-1.1.0-21-release.apk` SHA-256：`cd319bea6dbdb374d5027af56ed49299d224a4343c9a7e660116ee0865690a35`。
- `apksigner verify --verbose --print-certs`：通过，APK Signature Scheme v2；证书 `CN=Qingying, O=Qingying, C=CN`，证书 SHA-256 指纹 `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae`（与 v20 相同）。
- `flutter build apk --release --split-per-abi --target-platform android-x64 --no-pub` 在 Gradle 配置阶段按预期失败，错误为“清影应用内更新只支持 universal APK：请运行 flutter build apk --release，不要使用 --split-per-abi。”，没有产出 split APK。
- 用上述 Gradle 属性从再次复审加固后的源码覆盖构建本地夹具成功，`aapt` 显示 `versionName=1.2.0`、`versionCode=220`，大小 **106,682,421 B**、SHA-256 `85b896fc2f0676a5c5e03a094dae43d1f81a29b7dfbddccc85b2151123c03e9d`；仅存于 `build/verification/update-e2e/`，没有上传或归档为发行包。最终工作区/归档 APK 已恢复为 v21。

### 修复轮模拟器验收（`cffd511` 构建，本地 v1.2.0+220 夹具，非 GitHub Release）

模拟器 `emulator-5554`（Medium_Phone，Android 17 / API 37，x86_64）通过主机 `http://10.0.2.2:18767/` 上的 Node 夹具（Atom、校验文件、v220 APK）验收。较早的修复候选先走通：手动检查发现更新；点“稍后”后设置行保留已下载的 v220；再次点击应用更新时夹具记录的 Atom 请求数从 4 增到 5 并再次显示对话框；下载并校验；强制停止重启后 Atom 请求数保持 5、待安装包直接恢复；系统确认后覆盖安装为 `versionCode=220`/`versionName=1.2.0`。该候选用于发现并补上最后两处取消/过期提示加固；随后从最终源码重新构建 v21 与夹具并复核。

修复轮源码 `cffd511` 构建的复核：

1. 卸载旧夹具数据后全新安装该轮 v21（归档哈希 `dfebee…`）；“我的 → 更新”显示当前 `1.1.0（21）`、“国内镜像（默认）”。切换为 `自定义镜像` 指向本地 Node 夹具，手动检查得到 `发现新版本 1.2.0（220）`、当前 `1.1.0（21）`、该轮夹具 SHA-256 `e33ac8ef…`、自定义来源、发布说明和完整性说明。
2. 点“下载并安装”。最终构建的下载对话框不出现“后台下载”，显示关闭弹窗不中断当前进程下载、退出/系统回收会中断且重试可在源支持时续传；夹具收到所选通道的 `.sha256` 和 APK 请求。约 50 秒后（含手机端哈希）显示“安装包已下载，SHA-256 校验通过，可以安装。”和“安装更新”。
3. 点“稍后”：待安装记录和 v220 文件保留，设置行显示“新版本 1.2.0（220） 已下载，点击安装”。强制停止并重启应用，夹具 Atom 请求总数保持 6 不变、未自动弹窗；进入“我的 → 更新”仍显示已下载的 v220。点击该行直接恢复待安装对话框，未重新请求 Atom、校验或 APK，也不重新下载。
4. 点“安装更新”跳到系统的清影“Install unknown apps”设置页；允许后返回应用并再次点“安装更新”，系统显示 “Update this app? 清影”。确认 “Update” 后显示 “App updated”；`dumpsys package app.qingying.qingying` 显示 `versionCode=220`、`versionName=1.2.0`。这是同一包名、同一签名的本地夹具覆盖安装，完成后没有修改线上 Release。

人工证据保存在 `build/verification/repair-e2e-final/`（修复轮构建的 `available.png`、`ready.png`、`restored.png`、`updated.png` 与相应 UI dump）及 `build/verification/repair-e2e/`（较早候选），属于本地验证材料，不提交源码仓库。该次模拟器最终安装的是本地 v220 夹具。

### 首次复审加固（`5711f83`）与证据边界

- 独立 Standards/Spec 复审确认了 6 项规格偏差并已修复：`206` 仅返回部分范围或响应提前结束时的实际字节数/总长度核对（保留有效前缀供下一次 Range 继续）；非 2xx 确定性 HTTP 拒绝清理分片；不足四字节的 `PK` 不当成 ZIP；待安装记录必须位于实际应用缓存 `updates/`；ready/failed 对话框始终显示新旧版本；下载中切换通道后重试按新通道执行。新增 8 项回归测试，最终全量 **169 通过、1 跳过**。
- 复审后重新执行 `flutter analyze`、全量 `flutter test`、`PUBLIC_BUILD` 测试、Android release 与 Windows release 构建；最终归档（`0746248…`）和本地夹具（`0413129…`）均从复审代码重新构建。上述模拟器安装验收是在修复轮 `cffd511` 构建上完成，没有在复审后的新 APK 上重新跑完整设备流程；复审新增边界由自动化测试覆盖，设备结论不冒充最新构建的实测。

### 第 21 版再次复审加固

- 第二次独立 Standards/Spec 复审确认 5 项规格偏差并已修复：拒绝总长 `*` 的 `206`，不再把部分范围推到完整文件哈希后删片；可用更新的“稍后”按钮改为先 `await` 持久化再关闭；可用更新对话框直接展示 SHA-256 不证明发布者身份及 HTTP/不可信镜像风险；实际回退标记随下载结果持久化并由更新器暴露，不再按当前通道偏好猜测；未知总长下载显示已下载字节。新增 4 项回归测试并扩展现有断言。
- 当前代码重新执行 `flutter analyze`、全量 `flutter test`、`PUBLIC_BUILD` 测试、Android release 与 Windows release 构建；最新归档 `cd319be…`、本地夹具 `85b896f…`。设备安装证据仍来自上面的修复轮 `cffd511` 构建，没有在最新 APK 上重跑完整模拟器流程；本轮新增边界由自动化测试覆盖。

### Android 第 21 版正式发布（2026-12-17）

- 发布前从干净工作区确认 `main = origin/main = 33465ef281bcd1e48e18609750b51852bd756840`，重新执行 `flutter analyze`（`No issues found!`）和 `flutter test --reporter expanded`（**173 项通过、1 项跳过**），随后执行 `flutter build apk --release` 成功。
- 正式 GitHub Release：[清影 Android 1.1.0（第 21 版）](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-21)，标签 `qingying-v1.1.0-21` 指向 `33465ef`，非草稿、非预发布，发布时间 `2026-12-17T06:00:35Z`。线上有两个公开资产：`qingying-1.1.0-21-release.apk`（**106,682,421 B**，SHA-256 `cd319bea6dbdb374d5027af56ed49299d224a4343c9a7e660116ee0865690a35`）和 `qingying-1.1.0-21-release.apk.sha256`（96 B，内容为上述哈希、两空格和 APK 资产名）。这是 Android 发行，Windows 版本保持 `1.0.0+20`，本轮未重建 Windows 安装包。
- APK 元数据：包名 `app.qingying.qingying`，`versionName=1.1.0`，`versionCode=21`，minSdk 24，targetSdk 36，应用名“清影”，原生码 `arm64-v8a`、`armeabi-v7a`、`x86_64`，声明 `REQUEST_INSTALL_PACKAGES`。`apksigner verify --verbose --print-certs` 通过，APK Signature Scheme v2；证书 `CN=Qingying, O=Qingying, C=CN`，证书 SHA-256 `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae`，与 v20 相同；`zipalign -c -P 16 -v 4` 通过。
- 发布后通过 GitHub API 确认它是 `releases/latest`，下载两个公开资产到本地忽略目录 `build/verification/release-v21-public/`：下载的 APK 为 106,682,421 B、SHA-256 `cd319bea…`，与 `.sha256` 文件、本地归档及 GitHub 资产摘要一致；Release 页面返回 HTTP 200，`releases.atom` 第一条为 `qingying-v1.1.0-21`，标题“清影 Android 1.1.0（第 21 版）”。
- 本次发布验证没有在设备上重新安装线上 v21，也没有用真实较新 Release 走线上下载安装；模拟器覆盖安装证据仍是上面基于 `cffd511` 构建和本地 v1.2.0+220 夹具的记录。正式 v21 的线上可用性由上述公开 API、页面、Atom 和实际资产下载校验确认。

### 限制与未验证项

- 正式 Android v21 发布前没有用真实较新 Release 验证线上下载安装；模拟器流程证实修复后的真实 APK 能发现本地夹具更新、恢复待安装包并覆盖安装。发布后已从 GitHub 下载正式资产并核对哈希，但没有在设备上重新执行应用内升级到下一版本的完整流程。
- 本轮没有在真机、其他 Android 版本或不同网络环境验证；`gh-proxy.com` 是第三方镜像，其可用性、地区和限速不由本项目控制；官方回退在无法访问 GitHub 的网络里也可能失败。回退分支由单元测试覆盖，未在模拟器上人为阻断镜像做线上失败演练。
- 未在设备上实际中断大文件传输来演练进程被杀后的 Range 续传（时间和封装的测试已覆盖下载器与恢复状态）；也未在设备上让两个通道同时返回错误或构造通道切换竞态。没有 Android 系统级后台下载服务、通知栏续传或后台定时轮询。
- Android 只发布 universal APK；Windows 使用 Inno Setup 安装程序。没有用本地 Windows Release 夹具走完 Windows 应用内下载→校验→运行安装程序→覆盖升级的整条链路；已验证应用内手动检查的通道/错误文案、下载器与校验解析测试、原生桥接的构建和安装程序静默安装/启动/卸载。项目内 Gradle 配置会拒绝 Flutter 的 `--split-per-abi`，但外部手工修改打包流程不在此保证内；发布约定要求正式 Release 使用固定标签格式，不解析预发布标记。

### Windows 1.1.0 发布前构建验证（2026-12-17）

- 从 `main`（`b7a7e46` 之后的本地改动）构建 Windows 1.1.0。`pubspec.yaml` 和 `lib/app_version.dart` 的 Windows 默认值升为 **`1.1.0+21`**，Android `android/version.properties` 保持 `1.1.0+21`。发布脚本读取 `pubspec.yaml` 的版本名/构建号并显式传给 Flutter 的 `--build-name`/`--build-number`，同时把构建号写入 Inno Setup 的 `AppVersion`。构建后 `qingying.exe` 的 `FileVersion`/`ProductVersion` 均为 **`1.1.0+21`**，安装程序 `ProductVersion` 为 **`1.1.0+21`**。
- `flutter analyze`：`No issues found!`；全量 `flutter test --reporter expanded`：**183 项通过、1 项跳过**（Windows 更新新增 10 项：Windows/Android Release 标签与资产隔离、Windows 只有 Android 发布时无可用版本、Windows 排在 Atom 首位时 Android 仍选自己的版本、Windows `SHA256SUMS.txt` 选择、Windows PE 有效/伪造头、Windows 缓存清理与 APK 拒绝、Windows 更新状态持久化/恢复、跨平台待安装记录隔离、Windows 更新界面文案与原生安装调用）；`flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart`：通过。
- 执行 `windows/release/build.ps1 -Flutter ... -InnoSetup ... -VcRuntimeDirectory ...` 成功。最终安装程序 `build/windows/installer/1.1.0/Qingying-1.1.0-windows-x64-setup.exe` 为 **28,828,621 B**，SHA-256 `1d386f8783a9ae9b8d077ba1c391654760b2fb5ebcfeacb1c300ad1fc4efc5f8`，与同目录 `SHA256SUMS.txt` 一致；未进行代码签名（与 Windows 1.0.0 发行说明一致）。本地归档副本在 `dist/Qingying-1.1.0-windows-x64-setup.exe`，未上传。
- 静默安装到 `build/verification/win-final-install-test/app`（测试专用目录）退出码 0；安装后的 `qingying.exe` 为 `1.1.0+21`，启动后窗口标题“清影”，随后卸载退出码 0，测试目录、卸载注册表项和开始菜单快捷方式均清理，未改动用户已有安装。应用窗口手工观察：设置页出现“应用更新”“更新通道”，默认通道为国内镜像；手动检查返回“检查更新失败…还没有可用的 Windows 发布版本”（测试时线上只有 Android Release，这是预期的无可用 Windows 版本提示）；`更新通道` 对话框尚未在最终构建上人工操作。未用 Windows 夹具实际走完从下载到覆盖升级的整条应用内流程，测试时 Windows GitHub Release 尚未上线；相关解析/下载/状态/桥接代码有单元和界面测试覆盖。

## 首轮实现记录（历史，不代表当前构建）

以下为修复前提交 `64846c498a7cd2309aadb329ed31c69187acfa57` 的首轮验证记录。旧测试数量、旧 APK 大小/哈希和旧模拟器流程只用于追溯；当前发布信息见“正式发布与校验记录”。首轮发现并由修复轮解决的问题包括：检查代际竞态、可更新/已最新/失败时手动检查不刷新、并发弹窗、待安装状态“稍后”不持久、重启后待安装包丢失、下载不真正后台却写成后台继续、安装结果字符串化、下载无上限、镜像校验值与官方 APK 混用、仅保留最后通道错误、旧 APK 不清理、split-per-ABI 版本号偏移和共享 `pubspec.yaml` 改变 Windows 版本。

### 首轮静态与自动化测试

- `flutter analyze`：通过，`No issues found!`。
- `flutter test`：**142 项通过、1 项跳过**（第 20 版基线为 111 项通过、1 项跳过；首轮新增 31 项通过测试）。新增测试位于 `test/release_update_test.dart`、`test/update_downloader_test.dart`、`test/app_updater_test.dart`、`test/update_ui_test.dart`、`test/update_test_support.dart`，以及 `test/native_bridge_test.dart` 的原生通道断言。
- `flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart`：通过；`flutter build windows --release`：通过，生成 `build/windows/x64/runner/Release/qingying.exe`。Windows 端没有新增更新设置或行为（`supported=false` 不联网的路径有单元测试），首轮没有启动 Windows 界面做手工回归。
- 仅在本地的联网验证（脚本在 `build/verification/`，不进入常规测试）：用应用自己的 `DioReleaseFeedClient` 走默认国内通道请求真实线上最新 Release，成功且未回退，得到 `qingying-v1.0.0-20`；再用 `DioUpdateDownloader` 走同一默认通道下载该 Release 的 **106,190,073 字节** APK 和 `.sha256`，约 **27 秒**，实际哈希为 `a2c2766b9febffb290dbb84942a2670920510b19e1cdfb4c906ee1d2e4b85613`，与线上校验文件一致。这是真实线上 v20 文件的完整下载，不是新的 v21 Release。

### 首轮本地 release APK（已被本轮重建覆盖）

- 构建命令：`flutter build apk --release`。归档：`dist/qingying-1.1.0-21-release.apk`（本轮修复后已用新构建覆盖）。
- 首轮包名 `app.qingying.qingying`、版本 `1.1.0` / `versionCode=21`、target SDK 36，大小 **106,502,197 B**；SHA-256 `86db95f79e88ba1d0cb24428dd188e179e7b84af8fbc9c8b376bd34a4824663f`。
- 首轮模拟器 `emulator-5554`（Android 17 / API 37，x86_64）最终安装的是当时归档 v21，默认国内通道路由检查真实线上 v20 显示“已是最新版本 1.1.0（21）”。

### 首轮完整更新流程（历史，本地夹具）

首轮用 Node 夹具在主机 `18767` 端口提供 Atom、`.sha256` 和 APK；模拟器通过 `http://10.0.2.2:18767/` 作为自定义镜像访问。测试用新构建由同一本地签名以 `flutter build apk --release --build-name=1.2.0 --build-number=220` 生成 `1.2.0+220`（本轮已改为 Gradle 属性覆盖；旧命令不再用于本项目 Android 版本）。当时观察到：发现新版本并可查看说明；点击下载后显示进度并变为已校验；首次安装跳到未知来源设置页，允许后系统显示覆盖确认；确认后包信息为 `versionCode=220`、`versionName=1.2.0`，重启后自动检查并按系统实际版本判断已是最新。首轮截图和记录仍在 `dist/` 与 `build/verification/update-e2e/`，其中旧版本、旧下载器行为（包括“后台继续”旧文案）已不代表当前实现。
