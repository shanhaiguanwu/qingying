# 播放页自动探测与线路筛选：实施状态与未完成事项

更新日期：2026-12-29。依据 [规划](PLAYBACK_LINE_PROBE_PLAN.md) 与 [验收标准](PLAYBACK_LINE_PROBE_ACCEPTANCE.md)。
本文记录当前代码、已核实的结果和换电脑后需要继续验收的项目。**整体状态为未完成验收**。平台记录见 [Windows 验收记录](../verification/LINE-PROBE-WINDOWS.md)。

## 1. 已实现

| 模块 | 文件 | 内容 |
| --- | --- | --- |
| covip 重新接入 | `lib/data/original_catalog.dart`、`lib/data/catalog.dart`、`lib/data/source_recovery.dart` | 详情与解析不再固定拒绝 covip（保留原始解析参数）；兼容目录不再丢弃 covip 分组；自动恢复按 `code`/`originalCode`/名称排除直播（含 `dsx:` 前缀），covip 参与同集验证 |
| 判定层 | `lib/data/line_probe.dart` | 待检查 → 检查媒体 → 确认播放 → 已通过/失败；结果标识含影片、来源、线路代码、解析器、集数、媒体地址与请求头、广告过滤；45 秒成功缓存、5 秒失败冷却；进行中结果共享且按轮次隔离；同时最多 2 条媒体检查、1 个播放确认；地区限制与普通 403 分开记录；设备不可用回到待检查 |
| 验证播放器 | `lib/data/line_probe_player.dart` | 独立静音播放器，默认 7 秒确认窗口。当前判断使用播放状态、正宽度、正时长、位置前进超过 500 毫秒和错误事件。初始化失败或取消返回不可用。清理逻辑在 `finally` 中执行 |
| 页面会话 | `lib/ui/line_probe_session.dart` | 按集检查备用线路，排除直播。当前线路直接允许选择。新一轮可复用有效缓存，忽略旧轮次结果。支持取消与手动重试 |
| 播放页 | `lib/ui/movie_page.dart` | 普通网络播放的 `_open` 调用 `play` 返回后启动检查。换集、换源、应用状态通知和退出会取消会话。播放源、测速、换源入口及恢复中心的“选择线路”使用同一过滤函数 |
| 面板 | `lib/ui/playback_panels.dart` | 打开时按通过结果过滤，提供检查状态和“重新检测”入口。面板持续打开时的更新见第 3.4 节 |

自动扫描由编译期开关 `LINE_PROBE` 控制，**默认关闭**。验收时必须传入 `--dart-define=LINE_PROBE=true`。默认构建仍会把独家5作为候选，但不自动探测或筛除失败的备用线路。

## 2. 测试记录

- **本次复核**运行第 4 节的六个测试文件，59 项全部通过。Windows 当前页面用例到达第 2 集检查点，测试运行未结束，详见第 3.3 节。
- **此前全量记录**中 `flutter test` 348 通过、2 跳过，`flutter analyze lib test integration_test` 无问题。本次复核只运行了上述六个文件。
  - 新增 `test/line_probe_test.dart`（判定层 12 项）、`test/line_probe_session_test.dart`（会话 12 项）。
  - 更新 `test/line_policy_test.dart`、`test/source_recovery_test.dart`（covip 参与、直播仍排除）。
- **Windows 播放器级**（`integration_test/line_probe_windows_test.dart`）：后台探测 1263 毫秒确认 1920×1080 画面；主播放器期间前进 1234 毫秒、错误事件 0 条；不存在媒体 626 毫秒判为拒绝；取消 426 毫秒判为不可用；HTTP 路径确认 1259 毫秒、404 判为拒绝。
- **Windows 页面级**（当时的 `line_probe_page_windows_test.dart`，启用 `LINE_PROBE`）：第 1 集候选 2 条、已检查 2 条，独家5 通过、坏线路隐藏；播放源面板只显示独家5、有"重新检测"；换到第 2 集后重新检查且结果一致；主播放器全程未被阻塞。详见 [Windows 验收记录](../verification/LINE-PROBE-WINDOWS.md)。
- **Android 模拟器**（emulator-5554，API 37）：改写后的 `integration_test/line_removal_test.dart` 第一个用例"旧线路记录按代码恢复 0，实际续播"**通过**，说明 `flutter test -d emulator-5554` 链路可用。第二个用例在运行中被中止，结果未知。

## 3. 未完成与未验证

### 3.1 Android 页面级用例未完成

`integration_test/line_probe_page_test.dart` 在模拟器上两次运行都未完成：

| 运行 | 现象 |
| --- | --- |
| 第 1 次（原 `pumpAndSettle` 版本） | 构建并安装成功，2 分 12 秒后报 `did not complete`，无任何断言输出 |
| 第 2 次（改有界泵 + 步骤日志） | 挂起超过 10 分钟；设备侧**没有任何步骤日志**；应用进程不存在；logcat 中无崩溃记录 |

补充事实：手动 `am start` 同一应用可正常启动，进程存活、Flutter 渲染正常；同一环境下 `line_removal_test.dart` 能跑通。

**根因未查明。** 目前无法确认是测试驱动、应用进程、后台解码还是其他环节导致。

排查建议：
1. 单独验证 Android 上的 `LineProbePlayer.confirm`，确认第二个播放器能否在模拟器上创建并出画面。现有 `line_probe_windows_test.dart` 只在 Windows 执行。
2. 记录运行开始时间，按设备和时间范围采集 `adb logcat`，核对应用进程、测试驱动及播放器初始化事件。
3. 对照 `line_removal_test.dart`（可运行）与本用例的差异：本用例访问 `movie.lineProbe`、等待会话完成、打开播放源面板并切换集数。

### 3.2 Android 后台解码可行性未验证

此前 Windows 双播放器用例已通过。Android 模拟器页面用例未完成，真机尚未验证后台解码、退出释放和主播放稳定性。当前保留编译期开关。

### 3.3 Windows 当前页面级用例未完成

本次已在 Windows 重跑 `integration_test/line_probe_page_test.dart`，启用 `LINE_PROBE`，使用进程内本地媒体服务。第 1 集的面板断言通过，随后切到第 2 集，两集均为 2 条备用候选、2 条已检查，独家5通过，坏线路隐藏。

最后一条步骤日志来自第 2 集检查。等待期间未出现测试结束结果，本次主动中止。后续需区分页面卸载、播放器释放、测试清理和驱动退出。当前无法确定停在哪个环节。

### 3.4 代码核对发现的待处理项

- **播放确认**。验证播放器尚未显式校验首帧和高度。当前线路在会话中直接允许选择，需对照 P01–P04 检查首帧、有效尺寸、自然进度及定位跳转。
- **面板更新**。面板构建时先生成列表，监听回调返回同一个界面对象。检查状态也是打开时传入的值。需复核 U03、U04 和 U08，覆盖面板保持打开时新增、移除、点击和异步补源。
- **失效与重试**。45 秒有效期在服务读取缓存时检查，页面保留本轮结果，未主动移除过期项。手动重试清除探测缓存，混合目录自身的解析缓存仍需核对。设备不可用返回待检查，全部备用项都未通过时可能显示“当前集暂无可播放备用线路”。
- **恢复后重新扫描**。`_open` 会先取消旧轮次，恢复期间跳过启动检查，恢复成功后没有重新启动入口。应用状态通知也会取消轮次。需覆盖恢复成功、换源失败回退以及无关设置变化后的列表。

### 3.5 其他待验收项

- `line_removal_test.dart` 第二个用例（保存线路 1）的结果未知。
- 启用探测后的恢复提示小于 2000 毫秒、退出释放顺序、实际并发峰值、P/K/L/M 系列边界用例及真实片源的独家5 地区限制样本均待验证。
- Windows 页面样本中独家5为可播本地媒体，404 来自另一条线路。仍需按验收标准 C05、C06 对独家5本身注入 403 和解码失败。
- Android 页面用例使用较短的 `bee.mp4`，Windows 使用 `social-long.mp4` 和 `video-quality/1080.mp4`。比较结果时记录样本时长和是否已播完。

## 4. 换电脑复验

在仓库根目录执行。先安装项目依赖并准备本地测试媒体。Android 需要在独立终端保持夹具服务运行。完整步骤见[验收标准](PLAYBACK_LINE_PROBE_ACCEPTANCE.md)第 10 节。

    flutter pub get
    node verification/setup-fixtures.mjs

    # 本次通过的 59 项
    flutter test test/line_probe_test.dart test/line_probe_session_test.dart test/line_policy_test.dart test/source_recovery_test.dart test/playback_panels_test.dart test/media_probe_test.dart

    # 全量测试与静态分析
    flutter test
    flutter analyze lib test integration_test

    # Windows 播放器级
    flutter test integration_test/line_probe_windows_test.dart -d windows

    # Windows 页面级
    flutter test integration_test/line_probe_page_test.dart -d windows --dart-define=LINE_PROBE=true

    # Android 夹具服务，另开终端执行
    node verification/fixture-server.cjs

    # Android 模拟器
    flutter test integration_test/line_probe_page_test.dart -d emulator-5554 --dart-define=LINE_PROBE=true --dart-define=PROBE_BASE=http://10.0.2.2:18765

    # 旧线路记录恢复
    flutter test integration_test/line_removal_test.dart -d emulator-5554

    # Android 真机，先把 $probeDevice 设置为设备序列号
    adb -s $probeDevice reverse tcp:18765 tcp:18765
    flutter test integration_test/line_probe_page_test.dart -d $probeDevice --dart-define=LINE_PROBE=true --dart-define=PROBE_BASE=http://127.0.0.1:18765
