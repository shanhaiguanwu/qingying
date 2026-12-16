# 清影 Android 应用内更新（1.1.0 / 第 21 版）

日期：2026-12-16（Asia/Shanghai）。对象是独立仓库 `shanhaiguanwu/qingying` 的本地源码，分支 `main`，基线 `625fb4f63ad4456a5ee5fdfce1efdab58cf3c99b`。

## 结论与发布状态

- 在“我的 → 更新”加入 **应用更新** 和 **更新通道**。应用启动后静默检查一次 GitHub Release；手动检查始终可用。默认先走国内镜像 `gh-proxy.com`，失败时自动回退 GitHub 官方直连；可切换官方直连或自定义 http(s) 镜像前缀。
- 发现更高的 Android `versionCode` 时，在应用内查看版本说明、下载 APK、显示进度、取消或后台继续，完成 SHA-256 校验后交给 Android 系统安装器确认。Android 安装前仍由系统校验应用签名。
- 源码版本已从 `1.0.0+20` 提升到 **`1.1.0+21`**。**本轮没有提交、推送 GitHub，也没有创建或替换 GitHub Release。** 线上最新仍是 `qingying-v1.0.0-20`，因此从新构建 v21 走真实默认通道检查会得到“已是最新版本 1.1.0（21）”；旧 v20 没有更新入口，需要用户先手动安装一次带本功能的构建。
- 功能范围仅 Android。Windows 设置中不显示更新入口，`AppUpdater` 在非 Android 上不发起网络检查或安装；Windows 既有功能未改动。
- 本功能是**应用启动时的主动检查 + 设置内手动检查**，不是 GitHub webhook、服务端推送或后台常驻轮询。

## 行为与实现

### 更新源和版本

- 仓库固定为 `shanhaiguanwu/qingying`。GitHub Release 标签必须是 `qingying-v<主>.<次>.<修订>-<versionCode>`，对应资产为 `qingying-<主>.<次>.<修订>-<versionCode>-release.apk` 和同名的 `.apk.sha256`。资产地址由固定仓库和已校验标签生成，不采用 Atom 中嵌入的下载链接。
- 读取 `https://github.com/shanhaiguanwu/qingying/releases.atom`；每次请求附加 `?qingying=<毫秒时间戳>` 避免缓存。选择 Atom 中第一条标签格式有效的 Release，标题和正文用于界面说明（正文转为纯文本并限制 2000 字）。
- `versionCode` 优先比较，避免版本名更高而构建号更低时错误升级。Android 启动时通过原生通道读取已安装 APK 的 `PackageManager` 版本名和 `versionCode`，因此 `--build-name` / `--build-number` 构建也按设备实际版本比较。`lib/app_version.dart` 默认值仅作回退，并有测试与 `pubspec.yaml` 对齐。
- 发布前必须保证标签、资产名、APK 内版本名/构建号和更新源一致；`.sha256` 是常规 `<64位十六进制>  <资产文件名>`，也接受两空格、大小写十六进制和可选的 `*`。校验资产中的文件名如果存在则必须匹配当前资产。

### 通道与回退

- 默认通道：国内镜像前缀 `https://gh-proxy.com/`，把完整 GitHub URL 接在前缀后。请求 Atom、校验文件和 APK 时都先走该通道。
- 元数据请求失败（网络错误、非 200、无效 Atom、无匹配 Release）时用 GitHub 官方地址重试一次，结果中记录实际来源并标记回退；界面和“已是最新”提示显示实际来源。
- 校验文件失败时可回退官方校验；APK 下载失败时用同一份已取得的 SHA-256 回退官方下载。回退失败会显示两侧原因。
- 可切换 `GitHub 官方直连` 或 `自定义镜像`。自定义前缀只接受绝对 http(s) 地址，禁止账号信息、查询参数和片段，统一补齐末尾 `/`。设置保存在 `SharedPreferences`：`appUpdateChannel`、`appUpdateCustomMirror`、`appUpdateSkippedBuild`。

### 启动与提示

- `Bootstrap.load()` 在恢复会话后以非阻塞方式调用一次 `checkOnLaunch()`；每个应用进程最多自动检查一次。
- 新版本构建号高于上次“稍后”记录时才自动弹窗。手动检查始终显示对话框。切换通道会清除可丢弃的检查结果，但不会丢弃下载中或已校验的 APK。
- 有新版本时显示当前版本、新版本、发布标题、Release 说明、来源/回退和校验说明；“稍后”只记住当前构建，更高构建仍会提示。界面在“我的 → 更新”，状态会显示检查中、已是最新、下载进度、待安装或失败原因。
- 自动检查失败不打断启动；在设置中可手动重试并看到 Spinner、错误提示或“已是最新版本”。

### 下载、校验和系统安装

- 用户明确点击“下载并安装”后才下载 APK。文件流式写入应用临时目录 `updates/` 下的 `<资产名>.part`；成功前不产生最终文件。显示已下载/总字节、百分比；可取消或关闭弹窗后台继续，进度仍可从设置进入。
- 下载后拒绝 HTML 页面、空文件和无效 ZIP 头，流式计算 SHA-256；与 Release 校验文件不一致、下载异常或取消均删除 `.part`/未通过文件，不设置可安装路径。拿到 100% 后哈希仍可能持续数秒，此间取消也不会把文件重命名交付。
- 校验通过才进入“更新已下载”，由原生 `installUpdate` 处理：只允许规范化后位于 `cacheDir/updates/` 内的 `.apk`，通过 `FileProvider`（authority `${applicationId}.updatefileprovider`）授予临时只读 URI，以 `ACTION_VIEW` 拉起 Android 包安装器并返回 `started`。
- 未授权“安装未知应用”时打开系统对应设置页并返回 `permission`，界面提示允许后返回再点“安装更新”。`REQUEST_INSTALL_PACKAGES` 已声明；实际签名和覆盖安装确认由 Android 系统完成。
- 系统使用同一包名和签名时覆盖安装并保留应用数据；无法覆盖不同签名的包。Android 不允许降级，安装版本号高于发布源时视为已是最新。

## 发布新版本的约定

1. 在 `pubspec.yaml` 提升 `version: X.Y.Z+B`，或用 `flutter build apk --release --build-name=X.Y.Z --build-number=B`；随后构建的 APK 会从自身 `PackageInfo` 读出该版本，无需同步修改 Dart 常量（默认常量仍应与 `pubspec.yaml` 一致，测试会检查）。
2. 使用 `flutter build apk --release` 构建，并保证与既有发行版使用相同签名证书。
3. 在 `shanhaiguanwu/qingying` 创建正式 Release（不要用预发布，当前 Atom 解析不区分预发布标记），标签严格为 `qingying-vX.Y.Z-B`。填写有意义的标题和更新说明。
4. 上传 `qingying-X.Y.Z-B-release.apk` 和 `qingying-X.Y.Z-B-release.apk.sha256` 两个公开资产，校验文件内容为 `<apk 的 SHA-256>  <资产名>`。原 APK 和校验资产必须来自同一构建。
5. 已安装旧构建的用户启动或手动检查后会看到该 Release。v20 及更早版本没有本功能，仍需一次性手动升级到 v21 或更高版本。

**本轮没有执行上述 GitHub 发布步骤。** 本地归档的 v21 在 `dist/qingying-1.1.0-21-release.apk`；在该版本正式发 Release 之前不要把它写成线上可下载链接。

## 验证结果

### 静态与自动化测试

- `flutter analyze`：通过，`No issues found!`。
- `flutter test`：**142 项通过、1 项跳过**（第 20 版基线为 111 项通过、1 项跳过；本轮新增 31 项通过测试）。新增测试位于 `test/release_update_test.dart`、`test/update_downloader_test.dart`、`test/app_updater_test.dart`、`test/update_ui_test.dart`、`test/update_test_support.dart`，以及 `test/native_bridge_test.dart` 的原生通道断言。
- `flutter test --dart-define=PUBLIC_BUILD=true test/public_build_test.dart`：通过；`flutter build windows --release`：通过，生成 `build/windows/x64/runner/Release/qingying.exe`。Windows 端没有新增更新设置或行为（`supported=false` 不联网的路径有单元测试），本轮没有启动 Windows 界面做手工回归。
- 覆盖比较/标签、Atom 解析、无效源、校验文件、通道校验与回退、设置持久化、启动仅检查一次、“稍后”、状态机、下载取消、真实临时文件下载/哈希/清理、界面检查/下载/安装/通道对话框、首页自动弹窗、小程序通道版本读取和安装器通道参数。
- 仅在本地的联网验证（脚本在 `build/verification/`，不进入常规测试）：用应用自己的 `DioReleaseFeedClient` 走默认国内通道请求真实线上最新 Release，成功且未回退，得到 `qingying-v1.0.0-20`；再用 `DioUpdateDownloader` 走同一默认通道下载该 Release 的 **106,190,073 字节** APK 和 `.sha256`，约 **27 秒**，实际哈希为 `a2c2766b9febffb290dbb84942a2670920510b19e1cdfb4c906ee1d2e4b85613`，与线上校验文件一致。这是真实线上 v20 文件的完整下载，不是新的 v21 Release。

### 本地 release APK

- 构建命令：`flutter build apk --release`。归档：`dist/qingying-1.1.0-21-release.apk`。
- 包名 `app.qingying.qingying`，版本名 `1.1.0`，`versionCode=21`，target SDK 36，原生码 `arm64-v8a`、`armeabi-v7a`、`x86_64`，大小 **106,502,197 B**。
- SHA-256：`86db95f79e88ba1d0cb24428dd188e179e7b84af8fbc9c8b376bd34a4824663f`。
- `apksigner verify --verbose --print-certs`：通过，APK Signature Scheme v2；证书 `CN=Qingying, O=Qingying, C=CN`，证书 SHA-256 指纹 `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae`（与 v20 相同）。
- 模拟器 `emulator-5554`（Medium_Phone，Android 17 / API 37，x86_64）最终安装的是本归档 v21。全新安装后启动时默认国内通道自动检查真实线上 v20，界面显示“已是最新版本 1.1.0（21）”“更新通道 国内镜像（默认）”。截图：`dist/qingying-1.1.0-21-release-update-settings.png`。

### 完整更新流程（本地 Release 夹具，非真实 GitHub 发布）

为了不动线上 Release，用 Node 夹具在主机 `18767` 端口提供 Atom、`.sha256` 和 APK；模拟器通过 `http://10.0.2.2:18767/` 作为自定义镜像访问。测试用新构建由**同一最终源码、同一本地签名**以 `flutter build apk --release --build-name=1.2.0 --build-number=220` 生成，版本 `1.2.0+220`，只放在 `build/` 夹具内，不归档到 `dist/`，没有上传 GitHub。

最终源码的实际结果是：

1. 模拟器安装最终 v21（全新基线），把更新通道切换为上述本地自定义镜像；点击“应用更新”，出现“发现新版本 1.2.0（220）”“当前版本 1.1.0（21）”、Release 标题/说明、自定义镜像来源、`稍后` / `下载并安装`。夹具日志记录了 Atom 请求。
2. 点击“下载并安装”，夹具收到 `.apk.sha256` 和 `.apk` 请求；界面显示下载进度（101.0 MB / 101.6 MB，99%），约 13 秒后变为“更新已下载 / 安装包已下载，SHA-256 校验通过，可以安装。”并出现“安装更新”。
3. 首次点“安装更新”跳到 Android 的 “Allow from this source”（清影 1.1.0）设置页；打开开关返回后，界面显示“请先允许‘清影’安装未知应用，返回后再点‘安装更新’。”的提示。再次点击后系统包安装器显示 “Update this app? 清影”，确认 “Update”。
4. 约 2 秒后系统显示 “App updated”，包信息为 `versionCode=220`、`versionName=1.2.0`。点 “Open” 后首页正常出现、没有重复弹出更新；新进程自动检查夹具，日志收到新的 Atom 请求，设置中显示“已是最新版本 1.2.0（220）”，通道仍为自定义镜像。说明构建参数创建的 `1.2.0+220` 安装后按系统实际版本比较，不会循环提示同一个更新。

相关截图（均来自模拟器，不经修图）：`dist/qingying-1.1.0-21-release-update-channel.png`（通道对话框）、`dist/qingying-1.1.0-21-release-update-available.png`（发现新版本）、`dist/qingying-1.1.0-21-release-update-permission.png`（允许未知来源）、`dist/qingying-1.1.0-21-release-update-installer.png`（系统确认覆盖更新）、`dist/qingying-1.1.0-21-release-update-complete.png`（安装完成后的设置页）。这些截图中的 `1.2.0（220）` 是本地夹具测试构建，不是公开发行版本。

### 限制与未验证项

- 没有创建或发布 v21 GitHub Release，也没有推送代码；因此无法在线上用真实的“较新 Release”验证下载安装。线上只验证了 v20 的读取、完整下载与 SHA-256，以及 v21 对 v20 判定为最新。
- 没有在真机、其他 Android 版本或不同网络环境验证；`gh-proxy.com` 是第三方镜像，其可用性、地区和限速不由本项目控制；官方回退在无法访问 GitHub 的网络里也可能失败。回退分支已由单元测试覆盖，未在模拟器上人为阻断镜像做线上失败演练。
- 更新仅支持 Android APK；Windows 不提供更新功能。不会后台轮询，也没有系统级推送通知。当前发布约定假设正式 Release 使用固定标签格式；不识别 `prerelease` 标记。
- 本轮为复测与恢复构建在模拟器执行过卸载/全新安装，最后模拟器为 v21 的干净安装；测试产生的续看/历史数据已被清空。此前一轮覆盖安装时曾观察到本地续看和设置保留，但最后的端到端流程没有使用预存用户数据做保留性验收。
