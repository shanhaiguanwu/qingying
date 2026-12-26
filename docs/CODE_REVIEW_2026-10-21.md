# 代码审查与 Xiaomi 15 真机测试记录

日期：2026-10-21。源码基线：`6e987ea`。本轮未修改业务代码、未提交 Git、未卸载或清除手机应用数据。

## 结论与证据范围

已检查 `lib/` 全部业务模块、Android 原生桥接/下载/会话存储、构建配置、单元及集成测试、既有验收记录。当前工程实现了完整的基本观影流程，但下载可靠性、空线路处理、旧版 Android 兼容性和账号传输安全仍有明显问题。

以下“代码确认”表示实现中确实存在该路径或缺少对应处理，不等于已在手机上触发。潜在竞态和设备相关表现另列为待复现。现有文档中的 33 项测试及模拟器验收属于历史记录，本轮未重新运行，不能计入本轮通过数。

本机 PATH 未找到 Flutter/Dart，常用开发目录和用户目录的定向文件搜索也未发现 SDK。本轮未安装 SDK，未执行 flutter analyze、flutter test 或重新构建。真机使用已安装的 versionCode 4 / versionName 1.0.0；未校验已安装 APK 与仓库旁 dev.4 APK 的逐字节一致性。

## 整改跟踪摘要（2026-12-26 更新）

下表记录本文所列 P1/P2 代码隐患与构建签名问题在当前代码基线的修复状态（未具备服务端条件或真机交互前置条件的项如实标注）：

| 编号 | 级别 | 问题 | 当前状态 | 修复与说明 |
| --- | --- | --- | --- | --- |
| 1 | P1 | Android 7/7.1 下载通知使用 API 26 构造方法 | 已修复（待 API 24/25 实测） | `DownloadService.kt` 按 `Build.VERSION.SDK_INT >= Build.VERSION_CODES.O` 分支构建通知 |
| 2 | P1 | 账号接口使用 HTTP，缺少传输层保护 | 未修复（待服务端条件） | 需原片源服务端确认 HTTPS 支持，当前不强行切换协议地址 |
| 3 | P1 | 第一条线路为空时后续可用线路无法播放 | 已修复 | `lib/domain/models.dart`（`resumeLineIndex`）与 `lib/ui/movie_page.dart`（`_load`/`_open`）已跳过空线路并校验边界 |
| 4 | P1 | Android 15/16 后台下载 `dataSync` 超时无收尾 | 已修复 | `DownloadService.kt` 已覆写 `onTimeout(startId, fgsType)`，保存 `paused` 状态、取消活动任务并 `stopForeground`/`stopSelf` |
| 5 | P2 | HLS 重定向后相对分片/密钥仍用旧 URL | 已修复 | 跨平台 `HlsDownloadPlan`/`HlsPlanDownloader` 基于最终 URL 解析；`DownloadService.kt` 旧回退 `hls()` 路径亦保留重定向后 `finalUrl` |
| 6 | P2 | 直链断点续传未核对资源版本与范围 | 已修复 | `DownloadService.kt` 直链续传补齐强 `ETag`/`Last-Modified`、`If-Range`、`Content-Range` 与 `Content-Length` 校验及 EOF 完整性检查；新 HLS 路径通过分片 SHA-256 校验复用 |
| 7 | P2 | 评论异步返回后操作已销毁控制器 / `setState` | 已修复 | `lib/ui/comments_page.dart` 全量异步边界补齐 `if (!mounted) return;`；新增 `test/comments_page_test.dart` |
| 8 | P2 | 投屏静默丢弃自定义播放请求头 | 已修复（明确提示，无局域网代理） | `lib/platform/dlna.dart` 的 `play()` 对非空自定义请求头抛出可读 `FormatException`，`movie_page.dart` 透传 `currentMedia?.headers`；新增 `test/dlna_client_test.dart` |
| 9 | P2 | DLNA 响应体缺少超时/体积上限与绑定失败锁泄漏 | 已修复 | `lib/platform/dlna.dart` 将 `RawDatagramSocket.bind` 纳入 `try/finally` 释放 multicast 锁，响应体读取增加总超时与 `256 KiB` 上限；新增 `test/dlna_client_test.dart` |
| 10 | P2 | Android 13+ 下载通知权限声明与请求 | 部分修复（已补声明） | `AndroidManifest.xml` 已补齐 `POST_NOTIFICATIONS` 声明；运行时动态授权引导待真机阶段补充 |
| 构建 | P1 | 缺失正式签名配置时 Release 静默回退 debug 签名 | 已修复 | `android/app/build.gradle.kts` 缺失 `.local/release-signing.properties` 时 Release 任务显式抛 `GradleException`，仅显式传 `-PallowDebugReleaseSigning=true` 允许本地调试回退 |

## 代码确认的问题

### 1. P1：Android 7 下载通知使用了 Android 8 才提供的 API

- 位置：`android/app/build.gradle.kts` 的 `minSdk = 24`；`android/app/src/main/kotlin/app/qingying/qingying/DownloadService.kt:33`。
- `notification()` 无条件调用 `Notification.Builder(this, CHANNEL)`。这个带 channelId 的构造方法从 API 26 才提供，工程却支持 API 24/25。
- Android 7/7.1 开始下载会遇到方法不存在的运行时错误。当前 Xiaomi 15 是 API 36，无法覆盖此问题。
- 建议：使用 NotificationCompat，或按 API 分支调用通知构造方法；在 API 24/25 验证开始下载。

### 2. P1：账号接口使用 HTTP，缺少传输层保护

- 位置：`lib/data/original_catalog.dart:11`、`lib/data/original_catalog.dart:36`、`lib/data/social_api.dart:13`、`android/app/src/main/AndroidManifest.xml:14`。
- 默认片源地址是 HTTP，账号、资料、评论、弹幕、同步都复用该接口。密码做 MD5、请求做自定义 AES-CBC 编码，不能替代 TLS 的服务器身份校验和传输完整性保护。
- Android Keystore 保护的是落盘会话，不能补上网络层保护。是否支持 HTTPS 需要与实际服务端验证，不应直接改地址后假定兼容。
- 建议：优先验证服务端 HTTPS；账号功能使用经过验证的安全接口；如旧片源只能使用 HTTP，在产品中明确其边界。自定义片源的明文放行应按需求控制。

### 3. P1：第一条线路为空时，后续可用线路也可能无法播放

- 位置：`lib/data/original_catalog.dart:145`、`lib/domain/models.dart:111`、`lib/ui/movie_page.dart:129`、`:180`、`:733`。
- `parseDetail()` 保留无剧集的线路；`Film.playable` 只要求任意一条线路有剧集，而 `_load()` 默认选择第 0 条线路。
- 场景：第 0 条线路 `episodes=[]`，第 1 条有有效剧集。`_open(0, 0)` 在进入自己的 try 块前访问不存在的元素，外层将页面变成加载失败状态。手动选择空线路时还可能触发 `clamp(0, -1)`。
- 建议：过滤空线路，或统一寻找第一条可用线路；在 `_open()` 入口验证线路及集数，并保持可切换线路的页面。

### 4. P1：Android 15/16 后台下载超时没有收尾处理

- 位置：`android/app/src/main/kotlin/app/qingying/qingying/DownloadService.kt:15`、`:47`；Manifest 中的 `dataSync` 服务声明。
- 工程 targetSdk 由 Flutter 提供；当前安装包 targetSdk=36。服务没有覆盖 `onTimeout(int, int)`。
- Android 15 起，符合条件的后台 dataSync 前台服务受时间额度限制；触发超时后必须及时停止，否则系统会终止应用。小米省电策略属于额外因素，不能替代该系统规则。
- 建议：实现超时回调，持久化暂停状态，停止工作和服务；恢复时重新确认下载资源。不要为了复现而直接改动用户手机的全局超时时间。
- 官方依据：[Foreground service timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout)。本轮未触发六小时超时。

### 5. P2：HLS 重定向后，相对分片/密钥地址仍以旧 URL 为基准

- 位置：`android/app/src/main/kotlin/app/qingying/qingying/DownloadService.kt:36`、`:37`、`:41`。
- `connect()` 跟随重定向，但 `bytes()` 只返回响应内容，丢弃最终响应 URL；`hls()` 仍用原来的 `playlistUrl` 拼接相对地址。
- 场景：`/redirect/index.m3u8` 跳转到 `/hls/index.m3u8`，清单引用 `segment0.ts`，下载端会错误请求 `/redirect/segment0.ts`。主清单、变体清单、密钥和初始化片段均需考虑。
- 建议：请求结果携带最终 URL，所有相对引用基于该 URL 解析。准备的本地重定向测试服务尚未在手机执行。

### 6. P2：断点续传没有验证资源是否还是同一版本

- 位置：`android/app/src/main/kotlin/app/qingying/qingying/DownloadService.kt:36`、`:40`。
- 直链恢复仅发送 Range，收到任意 206 就追加；没有保存/检查 ETag、Last-Modified、If-Range 和 Content-Range 的起点。
- 当地址内容更新、签名地址映射改变或服务端返回不一致范围时，存在把不同内容拼成一个文件的风险。
- 建议：保存资源验证信息，核对实际范围，验证失败时重新下载。HLS 恢复也不能仅以 `segment-N.ts` 是否存在判断清单内容未变。

### 7. P2：评论请求返回时可能使用已经销毁的输入控制器

- 位置：`lib/ui/comments_page.dart:70`、`:88`；控制器在 `dispose()` 释放。
- `publishComment()` 后没有先检查 mounted 就调用 `input.clear()`。用户在慢请求期间返回上一页，成功回包后仍可能访问已 dispose 的控制器。
- `await load()` 等返回后的 UI 操作也应统一检查生命周期；资料/改密弹窗返回后启动 `run()` 的路径建议同样检查。
- 建议：请求完成后先判断 mounted，再访问控制器和更新界面；测试覆盖“发送后立即离开页面”。

### 8. P2：投屏丢弃每集播放请求头

- 位置：`lib/ui/movie_page.dart:354`、`lib/platform/dlna.dart:131`。
- 手机播放使用解析返回的 URL 和 headers；投屏只传 URL、标题，没有传递 Referer/User-Agent/Cookie 等媒体请求条件。
- 对依赖请求头的片源，手机可播不能推导电视可播。普通 DLNA 设备也未必支持自定义请求头。
- 建议：对不带鉴权的直链直接投屏；需要请求头的媒体考虑局域网代理及完整 HLS 引用处理，或明确提示不支持该线路。实体电视仍需验证，不应将 SOAP 请求成功当作电视播放成功。

### 9. P2：DLNA 响应体读取缺少超时及大小限制

- 位置：`lib/platform/dlna.dart:60`、`:64`、`:122`、`:123`。
- 仅对 `req.close()` 设置 timeout；设备发回响应头后不断开响应体，后续 `join()` 仍可无限等待。设备描述 XML 也没有体积上限。
- `Future.wait()` 等待所有描述请求，因此一个异常设备可能让发现列表长期不返回。启用 multicast 后、进入 try/finally 前若 socket bind 失败，也没有对称释放锁。
- 建议：对完整请求和响应流设置 deadline、字节上限；把 socket 创建放进资源清理范围，支持取消发现。

### 10. P2：Android 13+ 下载通知缺少权限声明和请求

- 位置：`android/app/src/main/AndroidManifest.xml`、`MainActivity.kt`。
- 工程没有 POST_NOTIFICATIONS 声明和授权流程。前台服务可以启动，但普通下载通知在未获授权时无法正常出现在通知栏，用户缺少后台进度反馈。
- 这不等于“没有通知权限就一定不能下载”。
- 建议：在用户首次选择缓存时说明用途并请求通知权限，拒绝后保留应用内进度和清晰反馈。
- 官方依据：[Notification runtime permission](https://developer.android.com/develop/ui/compose/notifications/notification-permission)。本轮未在通知栏复现。

## 需要进一步复现的风险

1. **下载暂停/恢复竞态**：`DownloadService.kt:26,34,38`。状态、queued 集合和 worker 完成回调不在同一状态机内；worker 已检测到暂停、但尚未清除 queued 时点击继续，新的请求可能因重复 ID 被忽略，再被旧 worker 写回暂停状态。应使用每次运行的代次/取消令牌并串行处理状态迁移。
2. **文件完成判定不足**：`DownloadService.kt:40`。读到 EOF 后直接标记完成，没有检查预期 Content-Length 或媒体完整性；实际截断是否抛 IO 错误取决于响应及 Android 网络实现，需异常服务器测试。206 内容范围不匹配则属于上文已确认的校验缺失。
3. **全屏页面状态更新**：`movie_page.dart:228,264`。全屏使用单独路由，其 builder 没有监听父播放器页的状态。自动换集加载弹幕、画中画状态变化后，父页 setState 不一定刷新全屏路由，应验证弹幕更新和布局切换。
4. **连续进入/退出、慢请求、并发登录/退出**：当前部分路径检查 mounted 或片源身份，仍需在平台会话保存等 await 边界验证请求代次，确保旧响应不会恢复已退出的会话。暂不将其列为已复现的账号缺陷。

## 功能缺口与优化项

以下是相对于当前实现和常见使用流程的缺口；未对 base.apk 做完整动态遍历，不能声称这些都是与原 App 的功能差异。

- **缓存**：没有批量选集、空间预检/配额、清晰的过期链接重新解析流程；不支持直播、SAMPLE-AES/DRM、字节范围 HLS、加密 fMP4，后四项已有文档说明。
- **云同步**：主要是用户主动上传与查看；没有完整自动双向同步、冲突解决和离线变更队列；账号失效也缺少统一重新登录处理。
- **账号**：没有找回密码/注销账号流程，是否可补需要服务端支持。
- **播放与投屏**：没有应用层统一的失败线路自动切换、DLNA 进度查询/拖动/音量控制和完整鉴权媒体代理。音轨/字幕等底层播放器能力需另行实测，不能仅从业务页没有按钮断言完全不支持。
- **设置与片库**：片头片尾跳过为全局设置；多片源只是当前配置切换，缺少多配置列表。历史列表显示上限 200 条，但数据库未做对应清理；收藏缺少批量管理。
- **输入反馈**：打开视频链接和片头片尾秒数无效时，按钮静默无响应，建议显示具体校验原因；链接对话框和长搜索历史在键盘/大字体/小窗口下需做布局验证。
- **性能**：首页 IndexedStack 使缓存页即使隐藏仍每 2 秒轮询；原生下载元数据以整个 JSON 数组反复读取/同步提交，任务多时会放大主线程 I/O。建议按可见性刷新，并将下载状态改为结构化存储或批量写入。
- **弹幕**：每次进度更新扫描最多 10,000 条，并重新测量活跃文本；可通过时间索引和布局缓存减少开销，增加密度/字号/透明度选项。
- **工程**：`shell.dart` 和 `movie_page.dart` 承担过多逻辑；Kotlin 下载服务被压缩成长行，难以审查和测试。建议拆出下载状态机、HLS 解析器、播放控制器，再针对实际边界写测试。
- **构建**：没有本地正式签名时 release 回退 debug 签名；建议正式交付构建显式失败，开发构建单独配置。版本、SDK、原 APK 指纹和本地参数需要可追溯记录。
- **验证资料**：`docs/VALIDATION.md` 仍写 4 项测试和旧功能状态，已落后于 README/ACCEPTANCE。集成测试大量写死模拟器 `10.0.2.2`，应支持环境参数和真机 `adb reverse`。既有通过记录没有覆盖上述异常场景。

## 本轮 Xiaomi 15 测试结果

设备 ADB 型号：24129PN74C（用户提供 Xiaomi 15）；Android 16 / API 36；1200×2670。设备序列号不写入提交的报告。

| 项目 | 本轮结果 | 证据与限制 |
|---|---|---|
| USB 调试连接 | 通过 | 完成授权后 ADB 状态为 device，能读取包信息、启动应用、截图 |
| 已安装包识别 | 通过 | app.qingying.qingying；versionCode=4，versionName=1.0.0，targetSdk=36 |
| 冷启动 | 通过 | `am start -W` 返回 COLD、Status ok，首次记录 TotalTime=258ms；这是系统启动计时，不是完整首页加载时间 |
| 原片源首页列表 | 通过 | 真实推荐标题、分类和影片列表加载；UI XML 与截图可对应 |
| 海报与中文显示 | 通过 | 截图可见多张海报及中文标题；部分影片使用文字占位图，未归因为 bug |
| 启动错误日志 | 有限检查 | 采集当时清影 PID 的 error 日志，未发现 FATAL EXCEPTION / Unhandled Exception；不代表全流程无崩溃 |
| 分类切换、搜索、详情 | 未完成 | ADB 点击被系统拒绝，界面未发生对应操作 |
| 视频画面/声音、倍速、续播、全屏 | 未执行 | 不能用首页正常推断播放正常；声音也未人工验收 |
| 画中画及返回 | 未执行 | 未进入播放页 |
| 下载、暂停恢复、后台、离线播放 | 未执行 | 已生成可控 MP4/HLS 和重定向测试材料，但未从手机应用触发 |
| 收藏、历史、本地文件 | 未执行 | 没有写入或删除现有用户数据 |
| 账号、评论、弹幕、云同步 | 未执行 | 未使用真实账号，未发送/删除/举报真实内容 |
| 实体 DLNA 电视 | 未执行 | 没有控制实体电视 |

### 交互测试阻塞经过

普通 USB 调试授权完成后，读取界面和启动清影正常，但所有 `adb shell input tap` 均被系统以 SecurityException / INJECT_EVENTS 拒绝。用户开启“USB 调试（安全设置）”后，只读检查显示 `persist.security.adbinput=1`，com.android.shell 的 INJECT_EVENTS 也显示 granted=true，实际点击仍被拒绝。刷新 ADB 和物理拔插 USB 后复测相同。

因此只记录“系统仍拒绝输入注入”，没有证明具体是缓存、系统策略还是其他小米限制。用户选择暂不重启，先交付审查结果。本轮未绕过系统权限，也没有为测试修改手机全局安全/省电/超时设置。

截图、UI XML、进程错误日志和本轮临时测试脚本位于被忽略的 `verification/.fixtures/device-review/`，不提交到仓库。`home.png` 保存初次首页证据。临时测试服务已结束；收尾检查时 USB 测试转发不存在。

## 建议处理顺序

1. 修复旧 Android 通知、空线路、下载服务超时处理；确认账号接口传输方案。
2. 修复 HLS 最终 URL、续传资源校验、暂停恢复状态机、页面异步生命周期。
3. 参数化真机测试地址，补足异常服务器及空线路测试；具备 Flutter SDK 后重新执行静态分析和完整单元测试。
4. USB 输入权限实际可用后，完成 Xiaomi 15 的原片源播放、可控 MP4/HLS 缓存、画中画、横竖屏及后台回归；涉及真实账号写入和实体电视另行约定测试条件。

## 无线调试补充

用户提供无线调试地址后，`adb connect` 成功，设备型号和清影 PID 与前次检查一致。无线连接能启动应用、读取 UI XML、截图和获取进程日志，但 `adb shell input tap` 仍报同一 INJECT_EVENTS SecurityException，不能将连接成功理解为自动交互权限恢复。

本轮观察到应用已处于《嫁金钗》详情播放页，显示“独家1”线路，截图中视频画面可见。进入该页面的操作不是本轮自动点击完成，可能由用户先前手动完成。两次采集的视频区域像素完全一致，尚不能确认持续播放；暂停、缓冲等原因未区分，也不能据此判为黑屏或播放失败。声音、画中画、下载仍未验收。

本地证据：`verification/.fixtures/device-review/wireless-movies.png`、`wireless-movies.xml`、`wireless-playback-2.png` 和 `wireless-errors.log`。无线连接保持可用，未改动手机安全设置。
