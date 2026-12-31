# 播放页自动探测与线路筛选：实施状态与验收记录

更新日期：2026-12-30。依据 [规划](PLAYBACK_LINE_PROBE_PLAN.md) 与 [验收标准](PLAYBACK_LINE_PROBE_ACCEPTANCE.md)。
本轮 3.4 节四项收尾、测试缺口与盲审返修已完成并合并进 `main`（`bc4d255`），随 Android `1.1.0.42` / Windows `1.1.0.37`（发布提交 `20e8959`）发布。2026-12-30 续跑补齐了 Windows 与 Android 模拟器画质联动回归、T01 贯穿、K02 实机缓存与 45 秒 TTL 到期、120 秒主播放持续稳定性、L07 压力计数、真实公网独家5脱敏抽查（第 3.6 节），以及 Android 真机（Xiaomi `24129PN74C`，SM8750，Android 17 / API 37）全套实测（第 3.7 节，21/22 通过，120 秒真机 HLS 位置回跳待跟进）。`LINE_PROBE` 仍为编译期开关，**默认关闭**。平台历史记录见 [Windows 验收记录](../verification/LINE-PROBE-WINDOWS.md)。

## 1. 本轮实现（3.4 节四项）

### 1.1 播放确认与独立画面证据

- `lib/data/line_probe_player.dart` 把确认条件抽成纯判定 `lineProbePlaybackConfirmed` 与基线跟踪 `LineProbePlaybackProgress`：当前任务有效、本次打开取得有效视频帧、宽高均正、时长为正、仍播放、错误监听无错，且从 `open` 完成后的基线自然推进**严格大于 500ms**（499/500ms 不通过，501ms 通过）。定位/回跳会重置基线；错误为粘性状态，出错后继续前进仍不通过。有效全黑编码帧不算失败，空帧/无效字节不是帧证据。
- Windows/桌面后端优先使用同一个验证播放器的 `Player.screenshot(format: 'image/jpeg')` 实际解码帧；仅在宽高为正且自然推进成立后取帧，限定 2 次尝试并立即丢弃帧数据。Android 模拟器固定 `vo=mediacodec_embed, hwdec=mediacodec` 时 `screenshot` 返回 `null`（受控诊断实测 JPEG/PNG 均不可读），改为 `LineProbeFrameCounterGate` 读取 mpv 解码帧计数 `estimated-frame-number`：在宽高为正、播放中、无错且自然推进 >500ms 成立后先取一个基线样本，后续轮询样本必须严格大于前值才确认（静态单帧、重复零值、null/负值均不通过）；连续取不到可信信号返回 `unavailable`，计时窗口内计数不推进按媒体停滞判拒绝。
- 保留初始化 5 秒、打开 8 秒、确认窗口 7 秒、停止 2 秒各自超时，并在每个 await 后检查 `alive`；初始化/资源不可用/取消映射 `unavailable`，媒体拒绝或确认失败映射 `rejected`。`PlaylistServer.open` 超时后的迟到 server 由通用 `LineProbeServerLease` 唯一持有并关闭（超时/关闭后迟到完成只关闭一次，关闭异常被吞掉以继续释放其余资源）；创建后台 `VideoController` 后主动调度下一帧以满足其 post-frame 初始化；`VideoOutput.disposePlayer` 保留 Android 解绑监听、取消订阅、等待锁、最后 dispose 的顺序，并给半完成控制器的平台 Future 加 2 秒有界等待，避免插件阻塞时跳过播放器释放。
- 播放器只调用一次 `open`，保持静音，不向主播放器发送定位/片头/拖动命令；确认成功后输出 `LINE_PROBE_EVIDENCE`，清理后输出 `LINE_PROBE_PLAYER_RELEASE ms=...`。

### 1.2 常开面板与异步补源（U03/U04/U08）

- `lib/ui/playback_panels.dart`：共同 route builder 使用 `ListenableBuilder` 读取每次最新的轻量快照 `PlaybackPickerSnapshot(film/line/episode/statusText/onRetry)`；`PlaybackPicker.updates` 在通知内重建实际子树（状态文案、行列表与底部按钮全部跟随最新快照），生产路径只订阅一次；静态构造参数保留为默认快照。列表沿用 `player-source-list` 与 `player-source-<lineIndex>` key，滚动位置与当前选中状态在刷新后保持；新增 `validateSelection`，点击/键盘激活时先按原候选身份、同集匹配与最新可用性复核，失效行不关闭面板也不回调。
- `lib/ui/movie_page.dart`：面板快照与选择校验使用播放 epoch、provider 实例、影片 ID、当前线路/集数以及原有线路对象的 append-only 前缀兼容性（允许同上下文补源替换 `Film` 对象）；`await showPlaybackPicker` 返回后再复核一次；测速返回选择同样复核 TTL 可用性、线路/媒体身份与 `playbackSources` 对齐结果。
- U08 补源接入 `movie_page.dart` 的 `extra.then`：校验 provider、影片与播放上下文，跳过恢复中/退出/失效上下文；首播尚未建立探测时 `_open` 使用最新 `film` 启轮；已有同集轮次调用 `LineProbeSession.appendFilm`，用 `playbackSources` 重新对齐并只提交新增唯一候选，保留已有通过与进行中的结果及完成计数，同时通知列表路由（即使功能关闭也通知）；`LineProbeSession.retry` 与重测后的快照文案跟随最新列表。
- 手动切线解析失败且原健康播放器继续时，恢复原选中项后重新启动探测会话；无健康播放的场景保持停止。

### 1.3 到期语义、重试与混合目录缓存（K02–K05）

- `lib/data/line_probe.dart`：缓存 verdict 绑定服务写入时生成的单调时钟到期点（通过结果 45 秒、失败 5 秒），`remainingTtl/isCurrentVerdict` 只读校验边界（`elapsed >= 45s` 立即失效）；服务维护单个可取消的下一到期定时器，到点主动清理并按结果身份通知会话；`invalidate` 取消定时器，重排/换集时重新调度。读写共享期限，命中缓存沿用原到期点。
- 取消/新一轮会移除旧排队项并让它们立即以 `pending` 结束；已占用名额的实际 I/O/解码/播放器清理继续计入峰值直到真正结束，不会在资源仍存活时释放验证名额。同一键的新任务拥有独立令牌，旧任务迟到成功/失败都不会覆盖或移除新缓存/新 pending；手动重试与过期复验走 `freshResolve`。
- `lib/ui/line_probe_session.dart`：轮次对象隔离旧回调计数；`allowLine/verifiedAlternative` 到点立即失去资格，当前播放线路不依赖备用 TTL；`pending/unavailable` 保持明确不可验证语义；失败 5 秒冷却后回到待检查，不为失败或不可验证项设置忙循环；仅当前健康、同集且未恢复时，为到期的备用成功项先移除再发布 fresh 复验结果；`appendFilm` 支持补源追加。
- `lib/data/hybrid_catalog.dart`：`invalidate` 使用与 `resolveEpisode` 相同的键（含广告过滤快照）一次清除 `_ready/_failedRecently/_pending`；旧请求的 success/error/cleanup 先验证自己仍是该键当前 Future 再写/删缓存；同键正常并发仅一次解析。`movie_page` 的 `freshResolve` 对 Hybrid 先按 `recoveryFilmForLine`、同一 `PlayLine` 与匹配 `Episode` 失效，再发起该候选解析。

### 1.4 恢复节奏与通知过滤

- `movie_page._recoverPlayback` 在 `recovery.begin` 成功后先取同集且未过期的 `verifiedAlternative` 提示，再取消旧后台轮次并同步发布 `findingSource` 恢复 UI；网络调用、旧播放器退出与保存不阻挡提示首帧。恢复期间禁止补源增量、TTL 重排、手动重试启动新后台工作（`canStartBackground` 门控与页面守卫）。
- 恢复成功并调用 `recovery.succeed` 后，以此刻 `film/line/episode`、attempt ID、provider 与播放 epoch 为守卫启动且仅启动一次新的后台探测轮；失败/取消/换集/换 provider/退出与迟到结果均不提交旧扫描。
- `_appChangedForRecovery` 仅比较 provider 实例、来源标识、广告过滤与影响解析的登录身份（私有内存比较，不打印或持久化凭据）；画质、广告统计、同 token 资料刷新与无关设置通知不再取消探测。provider/登录身份变化会废弃旧缓存与任务并取消旧恢复；同 provider 的广告过滤变化在当前健康且无恢复时重建探测轮。
- `lib/data/library_store.dart` 新增幂等 `close()` 以便测试等待真实数据库关闭；`line_probe_page_test` 清理不再 double-close。

## 2. 双端环境与夹具

- 宿主：Windows x64，仓库内置 Flutter 3.47.7（`.local/flutter-sdk/bin/flutter.bat`），`GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`，`NO_PROXY=127.0.0.1,localhost,::1,10.0.2.2`。
- Android：`emulator-5554`（AVD `Dayweave_API36`，API 36，x86_64，1080x2400）；模拟器视频输出 `vo=mediacodec_embed`、`hwdec=mediacodec`。真机未连接，未执行真机验收。
- 夹具：沿用 `verification/.fixtures` 现有公开媒体，未重新生成。`verification/fixture-server.cjs` 新增 `QINGYING_FIXTURE_PORT`（默认 18765）与 `QINGYING_FIXTURE_BASE`；`verification/hls-server.cjs` 新增 `QINGYING_HLS_PORT`（默认 18766）。本轮用 18775/18776：`fixture-server` 的 `/bee.mp4` 实际对应 `social-long.mp4`（1280x720 H.264，时长 60560ms），`/api` 返回同一地址；`hls-server` 提供 `/plain/index.m3u8` 与分片。宿主机占用 18765 的 `gateway.serve` 进程未触碰。
- 集成测试新增编译期变量：`QINGYING_FIXTURE_BASE`（默认 `http://10.0.2.2:18765`）、`QINGYING_HLS_BASE`（默认 `http://10.0.2.2:18766`）；原有 `QINGYING_RECOVERY_BASE` 与 `PROBE_BASE` 保持独立约定。新增 `integration_test/line_probe_android_test.dart` 作为 Android 播放器级冒烟入口（Windows-only 用例的 Android skip 不计通过）。

## 3. 验证命令与结果

### 3.1 静态分析与单测（Android 工程根目录）

| 命令 | 结果 |
| --- | --- |
| `flutter analyze --no-pub lib test integration_test` | 0 issues |
| `flutter test --no-pub` | 370 通过，2 跳过（仓库既有条件跳过），0 失败 |
| `flutter test --no-pub --dart-define=LINE_PROBE=true test/line_probe_test.dart test/line_probe_session_test.dart test/line_policy_test.dart test/playback_panels_test.dart test/hybrid_catalog_test.dart test/original_catalog_test.dart test/direct_catalog_test.dart test/media_probe_test.dart test/source_recovery_test.dart` | 108 通过，0 失败；含不显式注入 `enabled` 的 `enableLineProbe` 编译期开关实际路径测试 |
| `flutter test --no-pub --dart-define=PUBLIC_BUILD=true test/public_build_test.dart` | 1 通过 |
| `flutter test --no-pub verification/ui_player_preview_test.dart` | 该文件是独立验证目录的视觉预览，不属于常规回归；默认 `PREVIEW_TAG=player` 本机没有 `.fixtures/player/player/*.png` 基线故 8 项全部因缺基线失败；另用历史标签 `PREVIEW_TAG=qy-v2-check` 复核，该标签是旧版播放界面留下的历史快照，与当前渲染存在 10.08% 像素差异且新场景（清晰度/画质/倍速等）没有对应基线。本轮未修改 PlayerControls/Theme/面板视觉样式（面板改动仅在快照刷新与身份校验，现有视觉与面板切换契约测试通过），差异属于历史基线过期而非本次线路探测回归；未更新 golden 掩盖，`verification/failures` 已移出仓库 |

新增单测覆盖：播放确认纯判定（499/500/501ms、错误后继续前进、定位基线重置、全黑帧有效）；验证播放器取消/同键迟到/峰值/到期边界/主动清理；C05/C06 `covip` 实际媒体正反对照（清单 200、首段 206、中段普通 403 与地区正文 403 在 `checkingMedia` 失败且验证器零调用；首中段 206 后注入纯音频/解码失败/停滞证据在 `confirmingPlayback` 失败且主线可用；`unavailable` 保留 pending，手动 fresh 重测放行同一 `covip`）；会话剩余寿命、当前项常驻、5 秒 pending/冷却、恢复门控、补源保留进行中/已通过结果；混合目录成功缓存、失败冷却、按键刷新、旧 pending 晚成功/晚失败与手动/到期换址；面板双路由 U03/U04/U08 顺序、单次订阅、滚动保持、底部文案/重试、失效项不关闭、键盘激活与 append-only 补源。

### 3.2 Windows 集成测试

| 命令（` -d windows`） | 结果与关键证据 |
| --- | --- |
| `integration_test/line_probe_windows_test.dart` | 2/2 通过。后台确认 1229–1266ms，`Resize` 1920x1080；主播放器期间前进 1234–1267ms、错误事件 0；404 判拒绝 614/653ms；取消 203ms；释放 1–8ms |
| `integration_test/line_probe_page_test.dart --dart-define=LINE_PROBE=true` | 1/1 通过。第 1/2 集均候选 2 条、已检查 2 条，独家5=true，坏线路=false；播放器释放 16/11ms；不再挂起 |
| `integration_test/playback_recovery_center_test.dart --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775`（默认开关） | 6 通过，2 跳过（LINE_PROBE 专用场景跳过） |
| `integration_test/source_recovery_test.dart --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775`（默认开关） | 2/2 通过（同片跨资源成功与失败耗尽，精确标题按布局校验） |
| `integration_test/playback_recovery_center_test.dart --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775 --dart-define=LINE_PROBE=true` | 8/8 通过。首播失败提示 812ms；后台两检查繁忙时故障到提示 114/80/62ms（均 <2000ms）；恢复成功新选中备用A、同集续播 13.3s、新探测轮 total=2/checked=2/backupAllowed=true；失败与取消后旧请求晚回均无重启（lateCalls 6/5） |
| `integration_test/source_recovery_test.dart --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775 --dart-define=LINE_PROBE=true` | 2/2 通过，含当前上下文与探测会话语义核对 |
| 两文件合并执行（规范中的组合命令，默认与 LINE_PROBE=true 均试过，含 `-j 1`） | 第一个文件通过，第二文件启动失败：`Error waiting for a debug connection: The log reader stopped unexpectedly, or never started` / `Unable to start the app on the device`。这是 Windows 集成驱动连续启动第二个 App 的环境限制；以上分别单独执行的结果为准，未修改应用代码规避 |

### 3.3 Android 模拟器集成测试（`emulator-5554`）

| 命令（` -d emulator-5554`） | 结果与关键证据 |
| --- | --- |
| `integration_test/line_probe_page_test.dart --dart-define=LINE_PROBE=true --dart-define=PROBE_BASE=http://10.0.2.2:18775` | 1/1 通过（构建+运行 16s，无挂起）。第 1 集：`screenshot` 空，帧计数 22→31，宽度 1280、高度 720、时长 60560ms、位置 1034ms 基线 66ms、errors=0、释放 77ms；第 2 集：帧计数 16→24、位置 800ms、释放 88ms；两集均候选 2/已检查 2，独家5=true，坏线路=false；面板断言与切集重新检查通过 |
| `integration_test/line_probe_android_test.dart --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775` | 1/1 通过。冷确认 1899–1933ms（帧计数 20→27，宽度 1280×720，时长 60560ms，位置 900–934ms，errors=0，释放 85ms）；主播放连续前进 1901–1935ms 且保持播放；不存在媒体 648ms 判拒绝（释放 13ms）；验证中取消 432–851ms 返回 `unavailable`（释放 20ms）；`vo=mediacodec_embed` |
| `integration_test/playback_recovery_center_test.dart integration_test/source_recovery_test.dart --dart-define=QINGYING_RECOVERY_BASE=http://10.0.2.2:18775`（默认开关） | 8 通过，2 跳过 |
| 同上加 `--dart-define=LINE_PROBE=true` | 10/10 通过。首播超时恢复提示 1264ms；后台两检查繁忙时故障到提示 106/163/140ms（均 <2000ms）；恢复后新探测轮 total=2/checked=2/backupAllowed=true（帧计数 20→27，位置 900ms，释放 101ms）、续播位置 13.98s；失败/取消后迟到请求无重启（lateCalls 6/5）；同片跨资源 2/2 成功与耗尽路径通过 |
| `integration_test/line_removal_test.dart --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775` | 2/2 通过（保存线路 0 与 1 均按代码恢复并实际续播） |
| `integration_test/player_controls_test.dart --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775 --dart-define=QINGYING_HLS_BASE=http://10.0.2.2:18776` | 5/5 通过（最后一例走独立 HLS 夹具，两个服务均启动） |

### 3.4 3.4 节四项状态对照

| 3.4 待办 | 实现状态 | 实测状态 |
| --- | --- | --- |
| 播放确认（首帧/有效尺寸/自然进度/定位） | 已完成：独立证据纯判定 + Windows 截帧 + Android `mediacodec_embed` 帧计数回退 + 单所有者清理 | Windows 播放器级 2/2、页面级 1/1；Android 冒烟 1/1、页面级 1/1；Android 真机与真实公网独家5 样本待签收 |
| 面板更新（U03/U04/U08） | 已完成：快照 ListenableBuilder、单次订阅、身份校验、append-only 补源与会话追加 | 面板双路由单测、会话补源单测、Android/Windows 页面与恢复集成通过 |
| 失效与重试（45s/5s、pending、fresh、混合目录缓存） | 已完成：服务共享时钟/单定时器/身份通知/队列撤销/fresh；Hybrid 按候选失效与旧请求身份守卫 | 判定层 21 项、会话与 C05/C06 21 项、混合目录 11 项相关单测通过；Android 恢复新轮实测验过 |
| 恢复后重新扫描与通知过滤 | 已完成：先取 verified 再取消旧轮、恢复成功单次重启、失败/取消不提交、身份通知过滤 | Windows 8/8、Android 10/10 恢复集成通过；繁忙恢复提示全部 <2000ms |

### 3.5 返修复核（独立盲审 4 项 P1 + 2 项 P2 整改后）

在 `d577c9b` 之后的返修提交中逐项修复并重新跑完全套单测与双端集成回归：

- **P1-1 刷新解析与配置快照**：`MoviePage` 抽取 `_resolveLineProbeCandidate(fresh: ...)`、`mediaCheck` 与 `confirmPlayback` 均通过 `LineProbeContextSnapshot`（provider 实例、广告过滤、来源标识、私有登录身份）与 `runGuardedLineProbeResolve` 在调用前后校验，上下文变更直接抛出 `LineProbeContextChanged` 并被服务映射为 `pending`，不写任何缓存/会话失败；Hybrid 新增 `resolveEpisodeFresh` 原子失效并刷新，本地校验失败不再静默回落原始清单（无效 primaryId、直连校验、解析器未刷新原始 opaque 地址均显式失败）。
- **P1-2 Hybrid 迟到任务隔离**：`HybridCatalog` 引入按 key 的失效版本号与 `_PendingResolve` 任务令牌，成功写 `_ready`、失败写 `_failedRecently`、finally 移除 `_pending` 都必须同时满足当前 pending 仍指向本任务且 key 版本未变化；新增旧请求 A 晚成功/晚失败不覆盖/不删除新 B 的 ready、pending、failedRecently 并发单测。
- **P1-3 探测启动守卫**：新增纯守卫 `lineProbeShouldStartRound` 与 `_startLineProbeIfHealthy`，仅在 mounted、非本地、未恢复、未在寻找片源、主播放已打开且无失败、正在播放、provider/播放 epoch/影片-线路-集数身份与候选身份全部匹配时启动一轮；`_open` 在恢复期间不再取消旧轮，切线失败仅当原健康播放确实恢复时重启会话，无健康播放保持停止；恢复成功后用扫描前捕获的 epoch 与目标身份仅重启一次。
- **P1-4 面板与测速稳定身份复核**：新增 `resolvePlaybackSelection` 按线路元数据与集媒体身份（非索引）映射到最新快照；`PlaybackPicker` 点击/键盘激活时重新读取最新快照，失效/过期项不回调不关闭，重排/换集顺序变化时返回正确线路与集索引；`movie_page` 面板返回后与测速晚回均经同一映射并复核 epoch/provider/上下文/allowLine TTL/匹配集；
- **P2-1 帧计数兜底与单次释放**：`LineProbeFrameCounterGate` 要求基线后的严格递增，排除静态帧、零值、null/负值；`LineProbeServerLease` 对超时/关闭后的迟到完成仅关闭一次并吞掉关闭异常；补充帧计数静态/零值、租约超时/关闭异常、播放确认异常与取消边界、上下文快照与启动守卫单测。
- **P2-2 文档**：本文件已区分预览历史基线差异与本次回归，并更新返修后的最新双端证据与待签收项。

| 返修后验证（2026-12-29） | 结果 |
| --- | --- |
| `flutter analyze --no-pub lib test integration_test` | 0 issues |
| `flutter test --no-pub` | 381 通过，2 跳过（既有条件跳过），0 失败 |
| `LINE_PROBE=true` 九文件专项 | 119 通过，0 失败（新增帧计数门、租约、上下文快照、异常/取消、启动守卫、混合目录刷新/缓存隔离、面板稳定身份与失效手势、会话过期拒绝等单测） |
| `PUBLIC_BUILD=true test/public_build_test.dart` | 1 通过 |
| Windows `line_probe_windows_test` | 2/2 通过；后台确认 1232ms，主播放前进 1201ms，错误 0 |
| Windows `line_probe_page_test --dart-define=LINE_PROBE=true` | 1/1 通过；两集候选 2/已检查 2，独家5=true，坏线路=false |
| Windows 恢复默认（center / source 分别运行） | center 6 通过 + 2 跳过（首播提示 778ms）；source 2/2 通过 |
| Windows 恢复 `LINE_PROBE=true`（center / source 分别运行） | center 8/8 通过（首播提示 788ms；繁忙故障到提示 153/129/142ms；恢复后新探测轮 2/2 backupAllowed=true，续播位置 13.35s；失败/取消无重启）；source 2/2 通过 |
| Android `line_probe_page_test`（emulator-5554，LINE_PROBE=true，PROBE_BASE=18775） | 1/1 通过；第 1 集帧计数 23→30、宽度 1280×720、时长 60560ms、位置 1001ms、errors=0；第 2 集 16→22、位置 734ms；两集独家5=true、坏线路=false |
| Android `line_probe_android_test`（fixture 18775） | 1/1 通过；冷确认 1768ms（帧计数 17→23，位置 767ms，errors=0）；主播放前进 1768ms 且 playing；缺失媒体拒绝；取消 766ms 返回 unavailable |
| Android 恢复默认（center+source） | 8 通过 + 2 跳过；首播超时提示 1346ms |
| Android 恢复 `LINE_PROBE=true`（center+source） | 10/10 通过；首播提示 1267ms；繁忙故障到提示 105/57/110ms（全部 <2000ms）；新探测轮 2/2 backupAllowed=true（帧计数 16→22，counter_baseline=22、位置 734ms，续播位置 13.65s）；失败/取消无重启 lateCalls 6/5 |
| Android `line_removal_test` / `player_controls_test` | 2/2 通过；5/5 通过（独立 HLS 夹具 18776 已启动） |
| 待签收项 | 2026-12-29 时待签收的画质联动、T01/K02、120 秒稳定性、L07 压力与公网独家5抽查已在 2026-12-30 补测完成（见第 3.6 节）；**Android 真机签收**与其余未自动化单项仍待签收，未从单测或模拟器结果推断真机通过 |

### 3.6 续跑补测验收（2026-12-30，基于 `231dedd`）

在 Windows x64 与 Android 模拟器 `emulator-5554`（`Dayweave_API36`，API 36，x86_64）上补齐了画质联动、贯穿用例、TTL 实机验证、长时稳定性、资源压力与真实公网独家5脱敏抽查：

| 验收项目 | 平台 / 命令 | 结果与关键证据 |
| --- | --- | --- |
| 画质与清晰度联动回归（默认） | Windows `integration_test/windows_video_quality_test.dart` | **6/6 通过**。真实 GPU 像素差异：高质量缩放 `297597/610200`、CAS `225665/610200`、FSR `227194/610200`（`maxDiff=255`，非黑像素 `66.6%–67.0%`） |
| 画质与清晰度联动回归（`LINE_PROBE=true`） | Windows `integration_test/windows_video_quality_test.dart --dart-define=LINE_PROBE=true` | **6/6 通过**。真实 GPU 像素差异：高质量缩放 `297731/610200`、CAS `225658/610200`、FSR `227195/610200` |
| 画质与清晰度联动回归（`LINE_PROBE=true`） | Android 模拟器 `integration_test/video_quality_test.dart --dart-define=LINE_PROBE=true` | **6/6 通过**（1080p/720p/480p 变体切换、403、slow、recovery、exit 全通过） |
| T01 贯穿用例（A/B/C/D/E 五线路） | Windows & Android 模拟器 `integration_test/line_probe_acceptance_test.dart`（`LINE_PROBE=true`） | **双端通过**。C（中段 403）在 `checkingMedia` 失败、D（损坏流）在 `confirmingPlayback` 失败；面板常开前 `[0:NBY, 4:备用E]`，放行独家5后动态按原序插入为 `[0:NBY, 1:独家5, 4:备用E]`；点选 E 后同集续播（Windows `17625ms→19125ms`、Android `19291ms→20500ms`），面板重排为 `[4:备用E, 0:NBY, 1:独家5]`；切第 3 集旧结果立即失效，E 请求数 `0`，B 第 3 集 403 隐藏（`ep3B403Hits=1`） |
| K02 实机缓存命中与 45s TTL 到期复验 | Windows & Android 模拟器 `line_probe_acceptance_test.dart` | **双端通过**。有效期内开关面板命中缓存（`backupResolves=1`，面板打开 Windows `864ms` / Android `900ms`）；面板常开跨越 45 秒边界后自动触发 `freshResolve` 并复验通过（Windows `46021ms`、Android `46809ms`，`backupResolves=2`），期间主播放不中断 |
| 120 秒主播放持续稳定性（含 3 轮后台重测） | Windows & Android 模拟器 `line_probe_acceptance_test.dart` | **双端通过**。Windows：`elapsed=120332ms`、`advanced=120333ms`、最大停滞 `526ms`（<2000ms）、错误 `0`、`1280×720`、完成 `5` 轮后台验证；Android 模拟器：`elapsed=120008ms`、`advanced=120041ms`、最大停滞 `544ms`（<2000ms）、错误 `0`、`1280×720`、完成 `5` 轮后台验证 |
| L07 资源压力计数（10 次进退 + 20 次恢复交替取消） | Windows & Android 模拟器 `line_probe_acceptance_test.dart --dart-define=ACCEPT_CASE=l07` | **双端通过**。10 次进入验证中退出（20 个迟到解析回调）：Windows 最大退出 `395ms`、Android `449ms`，0 异常，Android 每次 `VideoOutput` 均配对 `wid=0` 释放；连续 20 次恢复（10 次取消 + 10 次耗尽，`attempts=20`）：双端均 0 异常，退出后活动任务归零 |
| 真实公网独家5（`covip`）脱敏抽查（C05/C06） | Windows `integration_test/covip_live_probe_test.dart --dart-define-from-file=.local/original-defines.json --dart-define=LIVE_COVIP_TEST=true` | **抽查完成（脱敏记录）**。共检查 5 部真片、命中 4 个 `covip` 样本：**2 通过 / 2 解析阶段失败**。通过样本：`filmId=1123571`（`960×540`，时长 `2057040ms`，自然推进 `560ms`，0 错误，释放 `16ms`，总耗时 `7473ms`）与 `filmId=1126836`（`960×540`，时长 `1481151ms`，自然推进 `640ms`，0 错误，释放 `18ms`，总耗时 `9644ms`）；失败样本：`filmId=1147932`（解析阶段超时 `25002ms`，同片对照线路 `NBY` 确认通过 `1920×826` 释放 `10ms`）与 `filmId=1136337`（解析失败 `948ms`）。本轮抽样未命中公网地区 403，地区限制分类仍以单测与本地可控样本为准 |

### 3.7 Android 真机实测（2026-12-30，Xiaomi `24129PN74C`）

- **设备环境**：Xiaomi `24129PN74C`（`SM8750`，`arm64-v8a`，Android 17 / API 37，`1200×2670`），通过 `ORG_GRADLE_PROJECT_qingyingLayoutPreview=true` 并存包名（`app.qingying.qingying.layoutpreview`）安装运行，未覆盖机内正式版清影（`1.1.0` 构建 `40`）；通过 `adb reverse` 转发本地 `18769`/`18775`/`18776` 端口。视频输出为默认配置（`vo=null, hwdec=null` → 实际硬解 `c2.qti.avc.decoder`），真机上 `Player.screenshot` 直接抓帧成功（`frame=true, counter_baseline=null`），无需回退模拟器帧计数模式。
- **执行入口**：单跑 `integration_test/line_probe_page_test.dart`（`LINE_PROBE=true`）+ 单包合并入口 `integration_test/real_device_acceptance_suite.dart`（共 22 项，**21 通过 / 1 失败待查**）：

| 真机验收项 | 结果 | 实测数据与证据 |
| --- | --- | --- |
| 播放页探测（`line_probe_page_test`） | **1/1 通过** | 13s 完成；两集均候选 2/已检查 2，`独家5=true, 坏线路=false`；真机直接抓帧 `frame=true, counter_baseline=null, errors=0`；播放器释放 `22ms` |
| 播放器级后台解码冒烟（`line_probe_android_test`） | **1/1 通过** | `confirmMs=1461`（`1280×720`, `frame=true, errors=0`），主播放期间连续前进 `1468ms`；404 拒绝 `621ms`（释放 `8ms`）；取消 `625ms` 返回 `unavailable`（释放 `34ms`） |
| 真机 GPU 画质与清晰度联动（`video_quality_test`，`LINE_PROBE=true`） | **6/6 通过** | 主清单 1080p/720p/480p 变体切换、403、slow、recovery、exit 及渲染档位切换/回退全部通过，无 EGL 崩溃或黑屏 |
| 恢复中心与跨源恢复（`playback_recovery_center_test` + `source_recovery_test`，`LINE_PROBE=true`） | **10/10 通过** | 首播恢复提示 `338ms`；双后台检查繁忙时故障提示 `114/89/112ms`（均远小于 `2000ms`）；恢复后新探测轮 `total=2/checked=2/backupAllowed=true`（释放 `23–27ms`，续播 `13.5s`）；失败/取消后迟到请求无重启（`lateCalls=6/5`）；跨源恢复与耗尽 2/2 通过 |
| T01 贯穿用例（五线路） | **通过** | C（中段 403）在 `checkingMedia` 拒绝、D（损坏流）在 `confirmingPlayback` 拒绝；常开面板由 `[0:NBY, 4:备用E]` 动态按原序插入为 `[0:NBY, 1:独家5, 4:备用E]`；选 E 续播 `18291ms→19750ms`、面板重排为 `[4:备用E, 0:NBY, 1:独家5]`；切第 3 集 E 请求 `0` 次、B 403 隐藏（`ep3B403Hits=1`）；释放 `7–31ms` |
| K02 缓存命中与 45s TTL 到期复验 | **通过** | 有效期内开关面板命中缓存（`926ms`，`backupResolves=1`）；跨越 45 秒自动触发 `freshResolve` 并复验通过（`46413ms`，`backupResolves=2`），主播放连续推进至 `47791ms`（释放 `21–46ms`） |
| L07 资源压力（10 次进退 + 20 次恢复交替取消） | **通过** | 10 次进入验证中退出（20 迟到回调）：最大退出 `381ms`，每次 `VideoOutput` 均配对 `wid=0` 释放，0 异常；20 次恢复（10 取消 + 10 耗尽，`attempts=20`）：0 异常，结束时活动任务归零 |
| 120 秒主播放持续稳定性（含 3 轮后台重测） | **未通过（待排查）** | 两次实测均呈现同一现象：前 95 秒（复跑）完全平稳，4 轮后台验证（初始 + 3 次重试，释放 `20–52ms`）期间**最大停滞仅 `570ms`**、`c2.qti.avc.decoder` 恒定 24.0 FPS、0 报错；但在后台空闲后的 `t=95.6s`（首次为 `t=112.1s`），`player.state.position` 无缝回跳至 `208ms` 且 `quality-server` 收到新一套 `GET /720/index0.ts..index31.ts`，期间 `MoviePage` 未调用 `open`/`seek`、`MediaCodec` 未 flush/重建。初步指向 `libmpv`/FFmpeg HLS 解复用器在真机（含 USB `adb reverse` 路径）读取后续分片时的流重载行为，已补充 `player.stream.log` 诊断，待下次抓日志定因后再签收 |

## 4. 性能与资源记录（验收标准 §8.2）

| 项目 | 本轮记录 |
| --- | --- |
| 恢复提示 <2000ms | Windows 首播失败 778–812ms，繁忙故障 153/129/142ms；Android 模拟器超时恢复 1267–1346ms，繁忙故障 105/57/110ms；**Android 真机**首播 `338ms`，繁忙故障 **`114/89/112ms`**；三端每次均严格 <2000ms |
| 冷启动探测 | Windows 后台确认 1229–1266ms；Android 模拟器冷确认 1768–1933ms（帧计数递增）；**Android 真机**冷确认 **`1461ms`**（直接抓帧 `frame=true`，`1280×720`）；主播放首帧独立于后台确认 |
| 缓存命中与 TTL | 单测覆盖 40s 剩余寿命/45s 边界/5s 冷却；实机 K02 验证有效期内命中缓存不重解析（Win `864ms` / 模拟器 `900ms` / **真机 `926ms`**），跨 45 秒自动 `freshResolve` 复验通过（Win `46.02s` / 模拟器 `46.81s` / **真机 `46.41s`**） |
| 候选/请求峰值 | 单测受控峰值：媒体检查 2、播放确认 1；HLS 首段/中段并行探测由既有 `media_probe_test` 核对（212ms、峰值 2）；设备端 HTTP 请求峰值未单独计数 |
| 解码器数量 | 主播放器 1 + 后台验证播放器最多 1（真机 `VideoService` 实测 `decMid count` 峰值为 2，释放后回落至 1）；未观察到第二个并发后台验证播放器 |
| 资源退出与 L07 压力 | 探测播放器释放：Win `1–18ms`、模拟器 `61–116ms`、**真机 `7–52ms`**（取消总耗时 `625ms`）。L07 压力（10 进退 + 20 恢复）：Win 最大退出 `395ms`、模拟器 `449ms`、**真机 `381ms`**，三端全程 0 异常、退出后活动任务归零 |
| 主播放稳定性（120 秒） | Windows（120.33s，最大停滞 **526ms**，错误 0）与 Android 模拟器（120.01s，最大停滞 **544ms**，错误 0）通过；**Android 真机**前 95s 含 4 轮后台探测平稳（最大停滞 **570ms**，24.0 FPS，错误 0），但在 `95.6s`/`112.1s` 出现 `libmpv` HLS 位置回跳至 0，真机 120s 稳定性暂记**待排查** |

## 5. 未验证与待签收（不虚报）

- **Android 真机 120 秒持续稳定性（待排查定因）：** Xiaomi `24129PN74C` 上其余 21/22 项真机验收均已通过，仅 120 秒 HLS 稳定性用例在 95.6s/112.1s 出现 `libmpv` 内部重新从 `index0.ts` 读流导致位置回跳（前 95s 含全部后台探测轮最大停滞仅 570ms、0 错误）；需下次开启 `player.stream.log` 抓出 `libmpv` 内部日志，确认是否受 USB `adb reverse` 隧道或 FFmpeg HLS 解复用行为影响。
- **真实公网独家5（C05/C06）地区限制样本：** 2026-12-30 已在 Windows 完成 5 部真片 / 4 个 `covip` 样本脱敏抽查（2 通过含真实解码帧、2 解析失败隐藏、对照线路正常），但本次网络环境下未命中公网地区限制 403；单次抽查仅代表当次响应，地区限制 403 分类仍以单测和可控样本为依据。
- **Windows 组合命令限制：** 规范中一次传两个集成测试文件在 Windows 上第二文件无法启动（`log reader stopped unexpectedly`），已分别单独执行并 100% 通过；未把它计作通过组合命令。
- **预览基线：** 默认标签无基线；`qy-v2-check` 基线存在像素差异且新场景缺基线；未更新 golden。
- **范围外其余手工单项：** 除上述自动化覆盖条目（含 T01、K02、L07、120 秒稳定性、画质联动与恢复中心）外，其余未逐条手测的 M/P/K/L/Q 单项不虚报通过。
- **发布：** 本轮续跑验收未改生产代码、未改版本号、未构建或发布正式 APK；签名配置与 `.local/` 敏感内容未打印或提交。

## 6. 复现命令摘要

~~~powershell
# 服务（独立终端，端口可按实际空闲端口替换）
node verification/quality-server.cjs
$env:QINGYING_FIXTURE_PORT = '18775'; node verification/fixture-server.cjs
$env:QINGYING_HLS_PORT = '18776'; node verification/hls-server.cjs

# 静态分析与单测
flutter analyze --no-pub lib test integration_test
flutter test --no-pub
flutter test --no-pub --dart-define=LINE_PROBE=true test/line_probe_test.dart test/line_probe_session_test.dart test/line_policy_test.dart test/playback_panels_test.dart test/hybrid_catalog_test.dart test/original_catalog_test.dart test/direct_catalog_test.dart test/media_probe_test.dart test/source_recovery_test.dart
flutter test --no-pub --dart-define=PUBLIC_BUILD=true test/public_build_test.dart
flutter test --no-pub verification/ui_player_preview_test.dart

# Windows（GRADLE_OPTS/NO_PROXY 见第 2 节；恢复组合命令如遇第二文件启动失败请拆成两条）
flutter test --no-pub integration_test/line_probe_windows_test.dart -d windows
flutter test --no-pub integration_test/line_probe_page_test.dart -d windows --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/windows_video_quality_test.dart -d windows
flutter test --no-pub integration_test/windows_video_quality_test.dart -d windows --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/line_probe_acceptance_test.dart -d windows --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/playback_recovery_center_test.dart -d windows --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775
flutter test --no-pub integration_test/source_recovery_test.dart -d windows --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775
flutter test --no-pub integration_test/playback_recovery_center_test.dart -d windows --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775 --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/source_recovery_test.dart -d windows --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775 --dart-define=LINE_PROBE=true

# 真实公网独家5脱敏抽查（需本地 .local/original-defines.json 与用户明确触发）
flutter test --no-pub integration_test/covip_live_probe_test.dart -d windows --dart-define-from-file=.local/original-defines.json --dart-define=LIVE_COVIP_TEST=true

# Android 模拟器 emulator-5554（需 adb -s emulator-5554 reverse tcp:18769 tcp:18769）
flutter test --no-pub integration_test/line_probe_page_test.dart -d emulator-5554 --dart-define=LINE_PROBE=true --dart-define=PROBE_BASE=http://10.0.2.2:18775
flutter test --no-pub integration_test/line_probe_android_test.dart -d emulator-5554 --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775
flutter test --no-pub integration_test/video_quality_test.dart -d emulator-5554 --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/line_probe_acceptance_test.dart -d emulator-5554 --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/playback_recovery_center_test.dart integration_test/source_recovery_test.dart -d emulator-5554 --dart-define=QINGYING_RECOVERY_BASE=http://10.0.2.2:18775
flutter test --no-pub integration_test/playback_recovery_center_test.dart integration_test/source_recovery_test.dart -d emulator-5554 --dart-define=QINGYING_RECOVERY_BASE=http://10.0.2.2:18775 --dart-define=LINE_PROBE=true
flutter test --no-pub integration_test/line_removal_test.dart -d emulator-5554 --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775
flutter test --no-pub integration_test/player_controls_test.dart -d emulator-5554 --dart-define=QINGYING_FIXTURE_BASE=http://10.0.2.2:18775 --dart-define=QINGYING_HLS_BASE=http://10.0.2.2:18776

# Android 真机（并存包名模式，避免覆盖机内正式版；需先对目标设备配置 18769/18775/18776 reverse）
$env:ORG_GRADLE_PROJECT_qingyingLayoutPreview = 'true'
adb -s <device> reverse tcp:18769 tcp:18769
adb -s <device> reverse tcp:18775 tcp:18775
adb -s <device> reverse tcp:18776 tcp:18776
flutter test --no-pub integration_test/line_probe_page_test.dart -d <device> --dart-define=LINE_PROBE=true --dart-define=PROBE_BASE=http://127.0.0.1:18775
flutter test --no-pub integration_test/real_device_acceptance_suite.dart -d <device> --dart-define=LINE_PROBE=true --dart-define=QINGYING_FIXTURE_BASE=http://127.0.0.1:18775 --dart-define=QINGYING_RECOVERY_BASE=http://127.0.0.1:18775 --dart-define=QUALITY_BASE=http://127.0.0.1:18769
# 单独排查真机 120 秒稳定性（已挂载 player.stream.log）
flutter test --no-pub integration_test/line_probe_acceptance_test.dart -d <device> --dart-define=LINE_PROBE=true --dart-define=ACCEPT_CASE=stability --dart-define=QUALITY_BASE=http://127.0.0.1:18769
~~~
