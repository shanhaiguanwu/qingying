# 播放页自动探测与线路筛选：Windows 验收记录

日期：2026-12-29。环境：Windows x64，Flutter 3.47.7 / Dart 3.13.5，Debug 构建。
依据 [播放页自动探测与线路筛选验收标准](../docs/PLAYBACK_LINE_PROBE_ACCEPTANCE.md)。本记录只覆盖 Windows，Android 结果见[实施状态](../docs/PLAYBACK_LINE_PROBE_STATUS.md)。

## 执行命令

    flutter test integration_test/line_probe_windows_test.dart -d windows
    flutter test integration_test/line_probe_page_test.dart -d windows --dart-define=LINE_PROBE=true

两条用例使用本机回环地址和本地媒体。早期页面级用例名为 `line_probe_page_windows_test.dart`，之后改为跨平台的 `line_probe_page_test.dart`。以下区分早期记录和当前版本复核。

## 此前播放器级结果

| 场景 | 结果 |
| --- | --- |
| 主播放器播放中，后台探测另一条媒体 | 1263 ms 确认通过，验证播放器取得 1920×1080 画面 |
| 探测期间主播放器 | 前进 1234 ms，错误事件 0 条，始终保持播放 |
| 探测不存在的媒体 | 626 ms 判为拒绝 |
| 探测被取消 | 426 ms 判为不可用，不计为线路失效 |
| 本地 HTTP 路径 | 确认 1259 ms；404 判为拒绝 |

## 此前页面级结果（启用 `LINE_PROBE`）

| 检查点 | 结果 |
| --- | --- |
| 第 1 集后台检查 | 候选 2 条、已检查 2 条；独家5（`covip`）通过，坏线路（404）隐藏 |
| 播放源面板 | 备用项只显示独家5，坏线路隐藏。无“正在检查”文字，有“重新检测”入口 |
| 主播放器 | 后台检查期间正常播放（1280×720），未被阻塞 |
| 换到第 2 集 | 主播放器切到第 2 集地址；重新建立检查，独家5 通过、坏线路隐藏 |

## 当前页面级复核

运行 `flutter test --no-pub --reporter expanded integration_test/line_probe_page_test.dart -d windows --dart-define=LINE_PROBE=true`。使用 `verification/.fixtures/social-long.mp4` 作为主媒体，`verification/.fixtures/video-quality/1080.mp4` 作为独家5的本地样本。

| 检查点 | 结果 |
| --- | --- |
| 主播放器 | 播放中，位置 1.201 秒，时长 60.560 秒，宽度 1280 |
| 第 1 集 | 2 条备用候选完成检查，独家5通过，坏线路隐藏。面板断言通过 |
| 第 2 集 | 已切到 `main2`，重新完成 2 条候选检查，独家5通过，坏线路隐藏 |
| 测试结束 | 第 2 集日志后未收到完成结果，主动中止。页面卸载、资源释放和测试退出待复核 |

当前用例整体记为**未完成**。独家5的本地成功结果仅代表受控样本，失败样本为另一条线路的 404。

## 单元与静态检查

- 此前全量 `flutter test` 348 通过、2 跳过，`flutter analyze lib test integration_test` 无问题。
- 本次复核 59 项通过，覆盖探测服务、页面会话、线路策略、恢复、选择面板和媒体探测。复核命令见[实施状态](../docs/PLAYBACK_LINE_PROBE_STATUS.md)第 4 节。
- 相关单测：`test/line_probe_test.dart`（判定层）、`test/line_probe_session_test.dart`（页面会话）、`test/line_policy_test.dart` 与 `test/source_recovery_test.dart`（covip 重新接入）。

## 未验证项

- Android 真机与模拟器：后台解码可行性、恢复提示小于 2000 毫秒、退出释放顺序、并发峰值实测。
- 真实片源下的独家5 地区限制样本（清单 200、分片 403）。按项目约定，未获明确要求时不运行会请求外部目录接口的联网测试。
- 改写后的 `integration_test/line_removal_test.dart` 在 Android 模拟器上首个用例通过，第二个中止，结果未知。
- 自动扫描开关 `LINE_PROBE` 默认关闭，待 Android 验证通过后再决定是否默认开启。
