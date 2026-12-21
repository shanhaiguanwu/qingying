# 清影 · Android 与 Windows 播放客户端

## 介绍

基于 Flutter 的无广告点播与个人片库客户端。Android 端通过原生服务提供后台下载和画中画，Windows x64 端提供桌面播放。直播功能已移除。

### 本地混合版说明

本地保留了第 24 版的片源和广告过滤改动。下方公开版本号沿用独立仓库。覆盖安装本地 Android 第 24 版时，需指定更高的构建号。

第 23 版在混合模式下先显示主源结果，再合并其他站点。最近 8 个分类或筛选的首页在内存保留 2 分钟，切回时先展示缓存再刷新。直连站所有地址都失败且有其他可用站点时，普通目录请求暂时跳过该站，手动测速仍可用。

首次播放和自动换线最多并行验证两条同集线路，优先使用先通过检查的线路。已有观看进度时先尝试上次线路。有效解析结果在内存保留 45 秒，实际播放失败时失效。存在同集备选且播放进度持续停滞时，起播缓冲 10 秒或播放中缓冲 6 秒会触发换线。并行检查会产生少量额外流量。

本地第 22 版支持推荐、分类和搜索结果自动翻页。距离底部约 0.8 屏时开始加载，首屏不够时自动补充，顶部仍可下拉刷新推荐和分类。请求失败时在底部点「重试」。连续两页没有新影片时暂停自动请求，可点「继续查找」。

本地第 21 版在配置原接口参数后默认启用「大师兄优先」。推荐、分类和搜索优先展示大师兄的结果，并用已启用的直连站补充。排行榜和专有筛选使用主源。点开影片后按片名、年份和演职员核对同一版本，主源有播放线路时先开播，后台继续找同片。能唯一识别的数字集数才会自动补入选集，标记为「补」。主源失效时优先尝试已匹配的同集直连线路。片名和搜索词会发给参与查询的站点。混合模式不登录旧账号，沿用直连片库的历史和收藏。

「我的 → 片源测速」显示目录响应时间（ms，越低越快）。播放页「选集」旁的仪表按钮逐条读取本集视频样本（每条最多 512 KiB，另有解析与检查流量），显示实测 Mbps，点可用线路可切换续播。结果会受网络和正在播放的视频影响。关闭「大师兄优先」可恢复纯直连。已有的自定义 MacCMS 选择会保留。

「我的 → 片源 → 导出 / 导入片源配置」可把当前片源、已停用的资源站和片源更新开关导出为 JSON 复制到剪贴板，或从剪贴板粘贴导入并保存。请求头里可能含有认证信息，请只分享给可信的人。

本地混合版（Android 与 Windows 正式包均是）构建时必须追加 `--dart-define-from-file=.local/original-defines.json`，使「大师兄」作为默认片源（「大师兄优先」默认开启）。此参数文件及包含该配置的安装包仅供本地使用，请勿上传。缺少该参数时 `hasPrimaryConfig=false`，会退化为纯多源直连、设置中也不出现「大师兄优先」开关——1.1.0.26、1.1.0.27 与 1.1.0.32 的 Android 包都曾因此丢失大师兄片源；1.1.0.28、1.1.0.33 已恢复。

### 当前状态

当前正式版为 [Android 1.1.0.33](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-33) 和 [Windows 1.1.0.28](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-28)。两个平台独立编号。Android 1.1.0.33 恢复了「大师兄」为默认片源（修复 1.1.0.32 公开包漏带本地片源配置的问题）；本版同时包含播放页“标记广告”（把当前时间点和播放上下文保存到本地数据库，供后续复核和样本整理）以及 HLS 广告过滤规则更新（编号短卷与独立短广告卷隔离）。

> **Android 签名问题（2026-12-21）**：1.1.0.31–1.1.0.33 的 APK 使用了旧签名证书（`fa11be18…`），与 1.1.0.26–1.1.0.30 的正式证书（`9281b4df…`）不同，已安装 26–30 版的设备覆盖安装会报“安装失败(-7) 与已安装应用签名不同”。正确签名密钥恢复前暂不重新打包，请保留 1.1.0.30 使用、暂缓更新；详见 [签名问题记录](verification/ANDROID-SIGNING-INCIDENT-20261221.md)。

第 21 版起支持应用内检查 GitHub Release 更新，默认使用国内镜像，失败后可回退官方直连。Android 正式包默认启用「大师兄优先」，同时启用多源直连站补充，并保留已配置的 MacCMS 接口。可在“我的 → 管理资源站”启停已核实的直连站（量子、暴风、金鹰、森林、闪电、最大），或选择自定义片源。搜索词及用于匹配的片名会发送到启用的站点。下方原片源账号、互动和云同步功能属于历史开发版。

首页、片库和我的三个入口分别提供继续观看与发现、收藏与历史及离线缓存、片源与播放设置。继续观看卡片没有缓存帧时，会按该条观看记录的进度在后台补抓一帧（只限有观看记录的视频）；删除观看记录或清空观看历史会同步删除帧。点击选集旁的线路名即可切换同集线路。自动过滤重复地址和缺集线路。

- 搜索和分类并行查询启用的站点：任一站点先返回后就先展示已返回结果，首页最多再等 1.2 秒、搜索和分类最多再等 1.5 秒，整体最多 12 秒。推荐页优先展示较快的结果。站点收录、连接状态、直连播放组及媒体格式都会影响结果。
- 点开刚查询的影片时可复用两分钟内的直连信息，历史记录与故障恢复会重新核实地址。播放前并行检查两处 HLS 正片分片。存在同集备选时，连续缓冲 12 秒且进度不动会尝试换线。
- “我的 → 过滤线路广告”处理部分普通 HLS 点播清单中的标记插播、重复广告段，以及具有完整断点边界、固定节奏的独立短广告卷。已压入正片画面的广告、加密清单及多清晰度清单不做剪切。

### Android 开发版功能

已经实现：

- 默认原片源、分类目录、类型/地区/语言/年份筛选、关键词搜索、推荐和排行榜。
- 多线路与选集，保留线路解析规则和每集请求头。
- media_kit 播放、倍速、续播、自动下一集、片头片尾跳过。
- 长按临时 3 倍速，松开恢复原倍速；横滑快进/快退，左侧竖滑亮度、右侧竖滑音量。
- 触控锁定、全屏选集切线并续播、自适应/16:9/4:3/铺满裁剪/拉伸比例。
- 播放日志与真正停滞分开判断，恢复进度后清除故障；重试时重新解析并保留进度。
- 本地收藏、观看历史、主题设置。
- 原片源账号登录/注册、资料编辑、修改密码与退出；会话用 Android Keystore 的 AES-GCM 加密保存，不保存输入密码。
- 评论分页、发布、回复、删除本人评论及举报入口；弹幕显示、开关与发送。
- 云端收藏和观看历史、本机记录主动上传、按原线路代码恢复云端观看进度。
- Android 前台下载服务、直链与 HLS 点播缓存、AES-128 HLS 解密缓存。
- 下载后本地播放。
- DLNA 发现/控制和 Android 画中画接口。
- 播放睡眠定时和亮度控制。

工程不包含广告或行为统计 SDK。播放器与第三方依赖的许可证以各上游项目为准。

## 安装使用

### 公开版下载

| 平台 | 下载与安装 | 功能范围 |
| --- | --- | --- |
| Android 7.0 及以上 | [Android 1.1.0.33 APK](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-v1.1.0-33/qingying-1.1.0-33-release.apk) · [发布说明与校验文件](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-33) | 默认「大师兄」片源、多源直连补充、自配 MacCMS、视频直链、本地文件、离线缓存和应用内更新。 |
| Android 第 20 版（旧版） | [Android 第 20 版 APK](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-v1.0.0-20/qingying-1.0.0-20-release.apk) · [发布说明与校验文件](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.0.0-20) | 支持多源直连、自配 MacCMS、视频直链、本地文件和离线缓存；没有应用内更新入口。更早的 public.10 可参见 [public.10](https://github.com/shanhaiguanwu/shanhaiguanwu.github.io/releases/tag/qingying-v1.0.0-public.10)。 |
| Windows 10/11 x64 | [Windows 1.1.0.28 安装程序](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-windows-v1.1.0-28/Qingying-1.1.0-windows-x64-setup.exe) · [发布说明与校验文件](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-28) | 支持自配 MacCMS、视频直链、本地文件、收藏、观看历史、倍速、全屏和应用内更新。后台缓存、画中画和屏幕亮度控制由 Android 端提供。旧版 [Windows 1.0.0](https://github.com/shanhaiguanwu/shanhaiguanwu.github.io/releases/tag/qingying-windows-v1.0.0) 仍可在原项目发行页取得。 |

- **Android** 已安装第 21 至 32 版的用户可在“我的 → 更新”中检查更新（1.1.0.32 会收到 1.1.0.33）。第 20 版及更早版本请手动下载 1.1.0.33 APK。覆盖安装要求包名和签名一致，请勿先卸载。
- **Windows** 请安装到原目录。安装完成后会重新打开应用。当前 Windows 安装包为本地混合版，包含「大师兄」片源。历史和收藏按片源区分。

### Android 日常使用

通过分类、筛选或关键词搜索查找影片，在详情中选集和切换线路；播放器支持倍速、续播、全屏和手势控制。本地收藏与观看历史用于管理片库，下载缓存可供离线播放。账号、互动、云同步和投屏的验收范围见“已知限制”。

“我的 → 更新”提供“应用更新”和“更新通道”。应用启动后静默检查 GitHub Release 一次，已知有更新时仍可手动刷新；有新版本时可查看说明、下载并校验 SHA-256。Android 交给系统安装器确认覆盖安装；Windows 显示“运行安装程序”，由安装程序关闭并更新应用后重新打开。Windows 即使使用镜像，也需要直连 GitHub 官方仓库获取校验清单，获取失败会停止下载。恢复缓存和运行安装程序前都会重新计算 SHA-256。可在“更新通道”选择国内镜像（默认）、官方直连或自定义镜像。此功能仅 Android 和 Windows，且是启动时或手动检查，不是后台推送。下载运行在应用进程内，关闭弹窗不会中断；退出或系统回收会中断，下次重试时更新源支持 Range 才从校验值绑定的分片续传，否则重新下载。校验通过的待安装包会在重启后恢复，“稍后”也会同时记录待安装构建。发布约定和验证见 [应用内更新说明](verification/RELEASE-UPDATES.md)。

## 构建方法

### Android 环境与构建命令

在本仓库根目录执行以下命令。正式发布的 Android APK 必须带 `--dart-define-from-file=.local/original-defines.json` 构建：这样默认启用「大师兄优先」（大师兄为默认片源，直连站补充），缺少该参数会丢失大师兄片源。若需要仅由用户配置片源的版本，构建时追加 `--dart-define=PUBLIC_BUILD=true`。准备正式分发时请按下方说明配置发布证书。

本地验证环境：Flutter 3.47.7 / Dart 3.13.5、JDK 21、Android SDK。最低 Android API 24。

    flutter pub get
    flutter analyze
    flutter test
    flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart
    flutter build apk --release --dart-define-from-file=.local/original-defines.json

Android 发布版本以 `android/version.properties` 为准，Windows 发布版本以 `pubspec.yaml` 为准，两者独立维护。发布 Android 更新前同时更新版本文件的两行（与 `lib/app_version.dart` 的 Android 回退值一致，单测会检查），再用 `flutter build apk --release --dart-define-from-file=.local/original-defines.json` 构建 universal APK（构建后应确认 `libapp.so` 含 original-defines 三组值，且设置页出现已开启的「大师兄优先」）；`--split-per-abi` 会因 Flutter 给 versionCode 加 ABI 偏移而被 Gradle 配置阶段拒绝。本地 Release 夹具可用 `--android-project-arg=qingyingVersionName=1.2.0 --android-project-arg=qingyingVersionCode=220` 临时覆盖。Android GitHub Release 标签须为 `qingying-v<版本名>-<构建号>`（例如 `qingying-v1.1.0-33`），附件须为 `qingying-<版本名>-<构建号>-release.apk` 及同名 `.sha256`。启动时会读取已安装 APK 的实际版本。完整说明见 [应用内更新说明](verification/RELEASE-UPDATES.md)。

### 原片源本地配置

旧版适配代码和测试仍保留。第 20 版未打包原客户端的本地解析材料，设置中没有大师兄加密接口入口。请勿将本地配置、签名文件或凭证上传仓库。

### Android 构建产物与签名

输出位于 build/app/outputs/flutter-apk/。工程支持读取 .local/release-signing.properties 配置本地签名（字段 storeFile、storePassword、keyAlias、keyPassword，storeFile 相对工程根目录）。本次本地安装包使用新生成的清影独立签名，签名文件及密码保存在 .local/，不进入仓库；后续升级请保留并备份这些文件。未配置该文件时，工程沿用 Flutter 开发签名。

### Windows x64 版

在 Windows 上安装 Flutter、Visual Studio 的 C++ 桌面开发工具、Inno Setup 和 PowerShell 7。已验证 Flutter 3.47.7、Visual Studio 2022 Build Tools 与 Inno Setup 6。然后在仓库根目录运行：

```powershell
pwsh -NoProfile -File .\windows\release\build.ps1
```

脚本读取 `pubspec.yaml` 的版本名和构建号以及 `pubspec.lock`，并读取 `.local/original-defines.json` 构建含「大师兄」片源的本地混合版；缺少该文件会直接报错。安装包、`SHA256SUMS.txt` 和第三方组件说明写入 `build/windows/installer/<版本>/`。电脑端支持本地文件、视频直链、自配 MacCMS、收藏、观看历史和应用内更新。后台缓存、画中画和屏幕亮度控制由 Android 端提供。

Flutter 或 ISCC 未加入 PATH 时，可用 `-Flutter` 和 `-InnoSetup` 指定工具路径。Visual C++ 可再发行文件无法自动定位时，使用 `-VcRuntimeDirectory` 指向包含 x64 运行库 DLL 的目录。`-BuildNumber 11` 可复用首个 Windows 发行版的内部构建号。Windows 更新源使用独立标签 `qingying-windows-v<版本名>-<构建号>`，附件为 `Qingying-<版本名>-windows-x64-setup.exe` 和多行 `SHA256SUMS.txt`；Windows 版检查不会选中 Android APK，反之亦然。调整依赖后先更新 `pubspec.lock`，再重新打包。

播放库的版本和校验值固定在 [Windows 插件构建配置](windows_dependencies/media_kit_libs_windows_video/windows/CMakeLists.txt)。对应源码和许可见 [第三方组件说明](windows/release/THIRD-PARTY-NOTICES.txt)。安装包按当前用户安装，默认未代码签名。

打包后，可用一个至少 20 秒的本地 MP4 运行启动、播放和收藏集成测试：

```powershell
$video = (Resolve-Path .\smoke.mp4).Path
flutter test --no-pub -d windows --dart-define=PUBLIC_BUILD=true "--dart-define=SMOKE_VIDEO=$video" integration_test/windows_public_test.dart
```

## 已知限制

### 功能验收与兼容范围

尚未完成的验收：

- 原片源仍需覆盖更多影片与不同设备网络。covip 已按用户要求从默认原片源移除；仅提供 covip 的影片将没有可用线路，不伪造播放地址。七个其他点播样例的重新验收结果见 dev.8 记录。
- 账号、评论、弹幕及云同步已实现并使用本地模拟服务验证；尚未使用真实用户账号验证服务端登录、注册、资料修改和发布类操作。只读查询原片源评论/弹幕接口已成功。
- DLNA 已通过实际解码虚拟电视的 SSDP 发现、续播、进度/状态查询、暂停、拖动、继续、停止和截图检查；实体电视与独立真机尚未验收。
- HLS 缓存暂不支持无结束标记的流、字节范围分片、SAMPLE-AES/DRM 或加密 fMP4。

### 本地材料与源码交付边界

本仓库提交开发源码与验证说明。原 APK、逆向产物、提取素材、私钥、会话数据、SDK、构建缓存和本机配置不属于源码交付。

## 测试验证

2026-12-18 在提交 `ef3786a` 上运行 `flutter analyze`，未发现问题。常规测试 184 项通过，跳过的 1 项在启用 `PUBLIC_BUILD=true` 后单独通过。Android 第 26 版 APK 通过签名及 16 KB 对齐检查，Windows 第 21 版安装程序重建成功。本轮未在设备上验证覆盖升级。

2026-12-20 在合并 PR #3 后的 `76788bc` 上重新验证：`flutter analyze` 无问题，`flutter test` 206 项通过、2 项跳过。重建的 Android 第 26 版 APK 通过签名及 16 KB 对齐检查并已上传 GitHub Release，摘要见[应用内更新与发布记录](verification/RELEASE-UPDATES.md)。

2026-12-21 发布 Android 第 31 版与 Windows 第 27 版，新增播放中“标记广告”本地记录；完整测试 228 项通过、2 项跳过，Android 签名与 16 KB 对齐检查通过。

2026-12-21 基于最新 `main`（`c1deaf2`）发布 Android 1.1.0.32 与 Windows 1.1.0.28：仅提升构建号并同步文档，包含全部最新源码。`flutter test` 228 项通过、2 项跳过；`flutter analyze lib test integration_test` 无问题；Android 集成测试 2 项通过，APK 签名与 16 KB 对齐检查通过；Windows 安装程序静默安装/启动/卸载通过。摘要见 [Android 1.1.0.32](verification/RELEASE-32.md) 与 [Windows 1.1.0.28](verification/WINDOWS-RELEASE-28.md)。

2026-12-21 修复 Android 1.1.0.32 丢失「大师兄」片源的问题：发布 Android 1.1.0.33，构建时带 `--dart-define-from-file=.local/original-defines.json`；`libapp.so` 三个 ABI 均含 original-defines 三组值，设置页「大师兄优先」默认开启。摘要见 [Android 1.1.0.33](verification/RELEASE-33.md)。

2026-12-20 将 Windows 构建号升为 22 并重建安装程序：`flutter analyze` 无问题，`flutter test` 206 项通过、2 项跳过；安装程序离线静默安装与卸载通过，摘要见 [Windows 第 22 版发布验证](verification/WINDOWS-RELEASE-22.md)。

第 21 版的模拟器升级测试和 Windows 安装测试使用了当时的本地构建。各次构建的验证范围和正式附件摘要见[应用内更新与发布记录](verification/RELEASE-UPDATES.md)。

第 20 版验证包括默认构建测试、独立的空片源配置测试，以及慢站搜索、分片并行探测、持续缓冲和历史记录回归。下方保留历史版本的验证范围。

### 单元、界面与集成测试

58 项单元与界面测试覆盖跨实现加密向量、原片源参数、广告排除、解析回退、密码摘要、会话隔离、云历史毫秒单位及弹幕时序。Android 模拟器集成测试覆盖：

- 测试目录 → 在线播放 → 收藏 → 历史。
- MP4 原生下载 → 离线播放。
- HLS 与 AES-128 HLS 分段缓存 → 离线播放。
- DLNA SOAP 播放/暂停/停止请求。

以上四项使用独立本地片源。新增的本地账号与互动集成测试另覆盖原生会话加密（检查磁盘上不含明文令牌/密码）、云收藏/历史上传、评论分页/发布/回复/删除、长视频续播及弹幕显示/发送。另有需明确启用的原片源联网测试：真实分类/搜索 → 详情 → RSA 线路解析 → HLS 解码，检查时长及播放进度超过 2 秒。

    flutter test integration_test/original_source_test.dart -d emulator-5554 --dart-define-from-file=.local/original-defines.json --dart-define=LIVE_ORIGINAL_TEST=true

该测试会直接访问原片源、它返回的解析服务和视频 CDN。测试服务准备方式见 verification/README.md。

### 安装包验证

早期开发版的 release 安装包曾完成签名验证、安装及冷启动检查，实际加载原片源分类和海报。Android JNI 依赖所需的混淆保留规则在 android/app/proguard-rules.pro 中。

### 版本记录与验收文档

历史 dev.9 的自动同片找源机制见 [verification/AUTO-SOURCE-dev9.md](verification/AUTO-SOURCE-dev9.md)。

历史 dev.8 已停用 covip，按线路代码兼容旧记录，保留原有下拉刷新与分页，不新增刷新按钮。目录更新方式和本轮播放回归见 [verification/ACCEPTANCE-dev8.md](verification/ACCEPTANCE-dev8.md)。

历史 dev.7 已确认 covip 403 的地区拒绝原因，并增加同影片有界自动换线与进度保留；没有将换线说成原 covip 恢复，详见 [verification/COVIP-403-dev7.md](verification/COVIP-403-dev7.md)。

历史 dev.6 点播、去直播与虚拟电视验收见 [verification/ACCEPTANCE-dev6.md](verification/ACCEPTANCE-dev6.md)，包含未通过的 covip 样例。

2026-10-22 播放误报修复与六项控制恢复见 [verification/PLAYBACK-UPDATE.md](verification/PLAYBACK-UPDATE.md)。

本轮完整记录、已知失败及复现方法见 [verification/ACCEPTANCE.md](verification/ACCEPTANCE.md)。已修复小窗详情栏残留与模拟器 EGL 黑屏；模拟器使用 MediaCodec 直接 Surface 输出，真机保留默认输出。

## 项目目录

- lib/domain：领域模型。
- lib/data：内容接口与 SQLite 片库。
- lib/ui：发现、搜索、播放器、片库、缓存与设置。
- lib/platform：DLNA 与原生桥接。
- `android/app/src/main/kotlin/`：画中画、文件选择和后台下载。
- `windows/release/`：Windows x64 公开版打包脚本、安装配置与第三方许可。
- `test/`、`integration_test/`：单元、界面及 Android、Windows 集成验证。

## 仓库与迁移

清影原本位于 [Codex_workspace](https://github.com/shanhaiguanwu/Codex_workspace) 的 `qingying/` 子目录。自 2026-12-16 起迁移为独立仓库，保留了原有提交历史；源码、问题反馈和后续 Android 发行以本仓库为准。

原仓库的 [qingying 目录快照](https://github.com/shanhaiguanwu/Codex_workspace/tree/22ee2715e3de3cd27f768deedada8b9ae4668131/qingying) 仍可用于查阅迁移前的文件。Android public.10 与 Windows 1.0.0 安装包继续由[项目发行页](https://github.com/shanhaiguanwu/shanhaiguanwu.github.io/releases)提供。
