# 播放失败后的智能恢复中心规划

> 文档状态：已落地（Android `1.1.0.37` / Windows `1.1.0.32`）。验收结果见 [播放恢复中心验收报告](../verification/PLAYBACK-RECOVERY-ACCEPTANCE-20261222.md) 与 [发布记录](../verification/RELEASE-37-32.md)。

## 1. 目标

把当前分散在播放器页面里的“重试、自动搜索同片资源、自动换线”整合成可理解、可控制、可验证的恢复中心。

用户遇到播放中断时应能看到当前状态、已经尝试过的线路、失败原因和下一步操作。恢复过程需要保留影片、集数和观看进度，避免因为自动换线而跳到错误影片或错误集数。

本规划只覆盖点播影片。直播、本地视频和 DRM 媒体不纳入自动找源范围。

## 2. 当前实现和问题

现有实现已经具备以下能力：

- `PlaybackHealth` 根据停滞、缓冲和播放器错误判断播放故障。
- `MoviePage._recoverPlayback` 会优先检查现有线路，再刷新片源并搜索同名影片。
- `SourceRecovery` 限制总时长、单次请求时长和候选数量，并用片名、年份、演员、导演及集数做保守匹配。
- `_open` 成功后会保留续播位置，并在失败时尝试保留原线路。
- 播放页已有“重新连接并续播”和“自动搜索同片资源”两个入口。

当前体验上的主要问题：

1. 自动恢复和手动恢复共用页面状态，用户难以知道当前尝试到了哪一步。
2. 失败原因在播放器错误、线路错误和找源失败之间没有统一分类。
3. 自动恢复成功后只短暂显示提示，用户无法查看本次恢复使用了哪条线路。
4. 恢复中的取消、切换集数、退出页面和片源切换依赖多个布尔值，后续扩展容易出现迟到结果覆盖新状态的问题。
5. 候选线路失败没有形成可供用户查看的记录，也没有明确区分“没有线路”“解析失败”“媒体不可访问”和“播放确认失败”。

## 3. 用户流程

### 3.1 播放中断

1. `PlaybackHealth` 识别到持续缓冲或播放错误。
2. 页面显示轻量状态条，内容包括“正在检查当前线路”或“正在寻找备用线路”。
3. 播放器继续保持当前画面和进度，避免突然跳转到空白页。
4. 恢复中心按策略依次检查候选线路。

### 3.2 自动恢复成功

1. 先验证媒体地址，再实际播放至少一小段时间。
2. 恢复到原集数和原进度，必要时根据广告过滤结果修正进度。
3. 显示成功卡片，包含新线路、保留的进度和耗时。
4. 用户可以查看“恢复详情”，也可以将当前线路设为本片优先线路。

### 3.3 自动恢复失败

显示持久化的恢复中心卡片，至少提供以下操作：

- 重新检查当前线路
- 继续搜索同片资源
- 打开线路选择器
- 重新选择集数
- 复制诊断信息

卡片需要说明失败类别和已尝试数量，不能只显示“播放失败”。

### 3.4 用户主动操作

用户点击切换线路、切换集数、返回页面或退出播放器时，当前恢复任务进入取消状态。迟到的网络结果不能重新打开播放器或覆盖用户的新选择。

## 4. 恢复状态机

建议新增独立的 `PlaybackRecoveryController`，由它管理一次恢复任务。播放器页面只订阅状态并发出用户操作。

状态建议如下：

```text
idle
  -> detecting
  -> checking_current
  -> checking_alternatives
  -> searching_same_film
  -> validating_media
  -> confirming_playback
  -> succeeded

detecting/checking*/searching* -> failed
任意非终态 -> cancelled
succeeded/failed/cancelled -> idle
```

每次任务都生成递增的 `attemptId`。所有异步回调提交结果前必须验证：

- `attemptId` 仍是当前任务
- 播放影片、集数和片源身份没有变化
- 页面仍处于活动状态
- 任务没有被取消

这样可以替代 `_recoverPlayback` 中分散的 `accepting`、`findingSource`、`changing` 和 `recoveryAttempts` 协作逻辑。

## 5. 建议的数据结构

建议在 `lib/platform/` 或 `lib/data/` 新增以下不可变模型：

```dart
enum RecoveryPhase {
  idle,
  detecting,
  checkingCurrent,
  checkingAlternatives,
  searchingSameFilm,
  validatingMedia,
  confirmingPlayback,
  succeeded,
  failed,
  cancelled,
}

enum RecoveryFailureKind {
  network,
  resolve,
  mediaCheck,
  playbackConfirm,
  noMatchingEpisode,
  noCandidate,
  timeout,
  cancelled,
  unknown,
}

class RecoveryAttempt {
  final String lineName;
  final int episode;
  final RecoveryFailureKind? failure;
  final Duration elapsed;
}

class RecoverySnapshot {
  final int attemptId;
  final RecoveryPhase phase;
  final String message;
  final int completed;
  final int total;
  final List<RecoveryAttempt> attempts;
  final int resumePositionMs;
  final String? selectedLineName;
}
```

错误原文只用于诊断详情。面向用户的主卡片使用稳定的错误分类和简短说明，避免把播放器底层日志直接展示给用户。

## 6. 恢复策略

默认策略按风险从低到高排列：

1. 重新解析当前线路，处理短期过期链接。
2. 检查当前影片的其他可用线路。
3. 使用片源测速结果优先检查较快线路。
4. 刷新当前影片详情。
5. 搜索同名影片，并使用现有的严格元数据匹配。
6. 对候选媒体执行 `MediaProbe` 检查。
7. 实际播放并确认画面尺寸、播放状态和进度至少前进约 500 毫秒。

恢复总预算、单请求超时和最多候选数应继续由配置统一控制。默认值沿用 `SourceRecovery` 当前的 90 秒、10 至 16 秒和最多 12 个候选，后续可根据真机数据调整。

以下情况不应自动换源：

- 用户主动暂停或应用处于后台
- 用户正在拖动进度
- 本地视频
- 直播
- 没有确认同片关系的候选
- 用户已经选择了新的影片、集数或线路

## 7. 界面规划

### 播放页状态条

在视频区域下方显示当前阶段和简短进度，例如“正在验证备用线路 3/12”。状态条应支持取消恢复。

### 恢复成功卡片

显示：

- 已切换到的线路名称
- 保留的集数和进度
- 恢复耗时
- 查看详情
- 设为本片优先线路

### 恢复失败卡片

显示：

- 失败类别和可读说明
- 已检查的线路数量
- 最近一次失败原因
- 重新连接
- 继续搜索
- 选择线路
- 复制诊断信息

全屏播放器使用同一个状态源，不能依赖父页面的临时 `setState`。恢复状态变化时应通过 `PlaybackPresentation` 或新的控制器通知全屏路由。

## 8. 代码改动范围

### 第一阶段

- 新增恢复状态模型和 `PlaybackRecoveryController`。
- 将 `SourceRecovery` 的进度、候选结果和失败分类转换为统一事件。
- 保留现有 `SourceRecovery` 的匹配规则和边界限制。
- 在 `MoviePage` 中用控制器替代分散的恢复状态变量。

### 第二阶段

- 增加恢复状态条、成功卡片和失败卡片。
- 让普通播放器和全屏播放器订阅同一状态。
- 增加取消、重试、继续搜索和复制诊断信息操作。

### 第三阶段

- 记录最近成功线路和本片线路偏好。
- 增加线路健康缓存，短时间内跳过连续失败线路。
- 根据真实测试数据调整超时、候选数和成功确认窗口。

预计重点文件：

- `lib/ui/movie_page.dart`
- `lib/platform/playback_health.dart`
- `lib/data/source_recovery.dart`
- `lib/ui/playback_panels.dart`
- `lib/ui/player_controls.dart`
- `test/playback_health_test.dart`
- `test/source_recovery_test.dart`

## 9. 测试计划

### 单元测试

- 状态机的正常成功、失败、取消和重复启动。
- 迟到结果不能覆盖新任务。
- 同一集在不同线路的映射保持正确。
- 解析失败、媒体检查失败、播放确认失败分别归类。
- 用户暂停、后台和拖动进度不触发自动恢复。
- 恢复成功后续播位置和广告过滤位置保持正确。

### Widget 测试

- 恢复中显示阶段和进度。
- 成功卡片显示线路和进度。
- 失败卡片显示全部主要操作。
- 点击取消后页面不再被迟到结果改变。
- 全屏和普通播放页显示同一恢复状态。

### 集成测试

- 当前线路返回 403 后自动切换到可播放线路。
- 当前线路超时后刷新媒体地址并成功续播。
- 所有线路不可用时显示失败卡片，不跳到错误影片。
- 切换集数期间旧恢复任务被取消。
- 应用进入后台后不误触发自动恢复。

## 10. 验收标准

- 用户能在 2 秒内看到恢复已经开始，而不是停留在无响应画面。
- 自动恢复成功率和失败分类可以从测试日志中统计。
- 恢复成功时影片、集数和进度均正确。
- 恢复失败时用户至少有重新连接、继续搜索和手动选线三种可行操作。
- 退出页面、切换集数和切换片源后，不再出现旧任务回写状态或重新打开播放器。
- `flutter analyze`、相关单元测试和播放器 Widget 测试通过。

## 11. 建议实施顺序

先实现控制器和任务代次保护，再接入现有恢复逻辑。随后增加失败分类和进度事件，最后制作恢复卡片和线路偏好。这样可以先解决并发和迟到结果风险，再逐步改善界面，减少一次性改动播放器页面带来的回归范围。
