# 清影（Qingying）

清影是一个基于 Flutter 的影视点播与个人片库客户端，支持 Android 和 Windows。项目提供多片源检索、线路切换、播放进度管理、收藏与历史记录，以及 Android 端的下载缓存和画中画。

## 项目状态

当前仓库的发布基线是 `main`。Android 和 Windows 使用独立的版本号。

| 平台 | 当前发布版本 | 发布页 |
| --- | --- | --- |
| Android 7.0+ | 1.1.0（构建 43） | [qingying-v1.1.0-43](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-43) |
| Windows 10/11 x64 | 1.1.0（构建 38） | [qingying-windows-v1.1.0-38](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-38) |

Android 1.1.0.31–33 使用了与 1.1.0.26–30 不同的旧签名证书，1.1.0.34 已恢复使用 2026-10-23 固定正式证书，当前 1.1.0.43 继续沿用。已安装 1.1.0.26–30 或 1.1.0.34–42 的设备可直接覆盖升级到 1.1.0.43 并保留数据；已安装 1.1.0.31–33 旧证书版本的设备需要先备份并导出需要保留的数据，卸载一次后再安装（卸载会清除应用本地数据）。详情见[签名事故记录](verification/ANDROID-SIGNING-INCIDENT-20261221.md)和[验证记录](docs/VALIDATION.md)。

Windows 1.1.0.38 继续包含 Windows 1.1.0.31 / Android 1.1.0.36 的数据库迁移修复：旧数据库从 v3 迁移到 v4 时不再重复创建 `ad_markers` 表。若旧版启动提示“启动未完成”，直接运行新版本安装程序覆盖安装即可，无需卸载或删除数据库。

本版已将“应用更新”入口移到“我的”页顶部并显示醒目的“检查更新”按钮；Android 在检查前核对当前正式证书，下载和打开安装器前再核对更新包证书、包名与构建号。详见[应用内更新说明](verification/RELEASE-UPDATES.md)。

当前版本包含以下已落地能力：

- 多片源搜索、推荐、分类、排行榜、筛选、分页和本地目录候选地址回退。
- 影片详情、选集、多线路播放、自动换线、续播和下一集；可选的播放线路自动探测（编译期开关 `LINE_PROBE`，默认关闭）。
- MediaKit 播放器、响应式无边框控件与统一右侧抽屉、倍速、全屏、画面比例、手势控制、触控锁定和睡眠定时。
- HLS 清晰度手动切换与 mpv 渲染画质档位（标准、高清及 CAS/FSR GPU shader 增强）。
- 本地收藏、观看历史、继续观看帧补抓和离线缓存。
- Android 后台下载、HLS/AES-128 HLS 缓存、画中画和 DLNA 控制。
- 片源测速与分类诊断（含网络报错类型分类与一键复制脱敏诊断）、线路测速、片源配置导入导出，以及“我的”页顶部的应用内检查更新。
- 可选的原片源账号、云收藏和云历史功能。
- 普通 HLS 点播广告段过滤，以及播放中的广告标记记录。
- 播放恢复中心：当前线路重解析、同片备用线路与搜索、阶段/候选进度、取消与分类操作、脱敏诊断、线路偏好与健康冷却；广告来源标记。
- HLS 跨平台统一下载计划：Android 与 Windows 共用清单解析和下载计划，支持 HLS/AES 离线缓存、中断续传与损坏分片重取。

项目不包含广告或行为统计 SDK。播放器及其他第三方依赖的许可证以各自上游项目为准。

## 下载

- Android：[1.1.0-43 APK](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-v1.1.0-43/qingying-1.1.0-43-release.apk) · [发布说明和校验文件](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-43)
- Windows：[1.1.0-38 安装程序](https://github.com/shanhaiguanwu/qingying/releases/download/qingying-windows-v1.1.0-38/Qingying-1.1.0-windows-x64-setup.exe) · [发布说明和校验文件](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-38)

覆盖安装要求包名和签名一致。Windows 安装程序按当前用户安装，历史和收藏按片源分别保存。

## 本地混合片源

正式的 Android 和 Windows 安装包使用本地混合片源配置。构建时需要提供本地文件 `.local/original-defines.json`：

```bash
flutter build apk --release --dart-define-from-file=.local/original-defines.json
```

该文件可能包含认证信息，不应提交到仓库或分享给他人。没有该文件时，应用会退化为纯直连片源，设置中不会出现“大师兄优先”开关。仓库只提交源码、测试和验证文档，不提交原片源配置、签名文件、会话数据或构建产物。

## 开发环境

- Flutter 3.47.7
- Dart 3.13.5
- JDK 21
- Android SDK，最低 API 24
- Windows 构建需要 Visual Studio 2022 C++ 桌面开发工具、Inno Setup 6 和 PowerShell 7

初始化项目并运行常规检查：

```bash
flutter pub get
flutter analyze
flutter test
```

Android 发布版本由 `android/version.properties` 管理，Windows 发布版本由 `pubspec.yaml` 管理。两端的版本号和构建号独立维护。

## Windows 构建

在 Windows 上运行：

```powershell
pwsh -NoProfile -File .\windows\release\build.ps1
```

脚本会读取 `.local/original-defines.json`，并将安装程序、SHA-256 校验文件和第三方组件说明写入 `build/windows/installer/<版本>/`。Flutter、Inno Setup 或 Visual C++ 运行库不在 `PATH` 时，可使用脚本参数指定路径，具体参数见 `windows/release/build.ps1`。

## 测试与验收

仓库包含 Dart 单元测试、Widget 测试、Android 集成测试和 Windows 集成测试。常用命令如下：

```bash
flutter test
flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart
flutter test integration_test/windows_public_test.dart -d windows
```

需要访问真实原片源的测试必须显式提供 `.local/original-defines.json` 并设置 `LIVE_ORIGINAL_TEST=true`。测试夹具、发布核验和历史验收记录位于 [`verification/`](verification/) 和[文档索引](docs/README.md)。

## 已知限制

- 原片源、账号与云同步仍需更多真实账号、影片和网络环境验收。
- 播放页自动探测与线路筛选（`LINE_PROBE`）目前仍为默认关闭的编译期开关；已完成 Windows、Android 模拟器、公网独家5脱敏抽查与 Android 真机 21/22 项实测，真机 120 秒 HLS 稳定性位置回跳定因后再评估默认开启（详见[实施状态](docs/PLAYBACK_LINE_PROBE_STATUS.md)）。
- DLNA 已通过虚拟电视验收，实体电视和独立真机仍需补充验证。
- HLS 缓存通过跨平台统一下载计划（`hlsPlan`）已支持 `EXT-X-BYTERANGE` 字节范围分片；当前不支持无结束标记流（直播）、`#EXT-X-MAP` 初始化分片、`#EXT-X-GAP` 分片、SAMPLE-AES、DRM、加密 fMP4 及独立音轨/字幕缓存（未携带 `hlsPlan` 的旧回退路径仍不支持字节范围分片）。
- 被压入正片画面、加密清单和多清晰度清单中的广告不会被剪切。

## 目录结构

- `lib/domain/`：领域模型。
- `lib/data/`：片源、目录、播放解析、片库和更新逻辑。
- `lib/ui/`：发现、搜索、播放器、片库、缓存和设置界面。
- `lib/platform/`：DLNA、播放健康检查和原生桥接。
- `android/app/src/main/kotlin/`：Android 下载、画中画和会话相关原生代码。
- `windows/release/`：Windows 打包脚本、安装配置和第三方许可。
- `test/`、`integration_test/`：单元、界面和集成测试。

## 分支

分支用途和当前状态见 [`docs/BRANCHES.md`](docs/BRANCHES.md)。当前开发和发布以 `main` 为准，已合并的功能分支应在确认不再需要后删除。

多台电脑开发、提交 PR 和日常 Git 操作见 [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md)。

## 仓库迁移

项目已从 `Codex_workspace/qingying/` 迁移到独立仓库。源码、问题反馈和后续 Android 发布以本仓库为准。迁移前快照仍可在 [Codex_workspace](https://github.com/shanhaiguanwu/Codex_workspace/tree/22ee2715e3de3cd27f768deedada8b9ae4668131/qingying) 查阅。
