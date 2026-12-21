# 播放失败后的智能恢复中心验收报告（2026-12-22 最终验收）

## 结论摘要

- 功能名称：播放失败后的智能恢复中心
- 验收版本：Android `1.1.0.37` / Windows `1.1.0.32`（发布提交 `72d31ff211be60c6ef22214e3f3b70fe1514f3c0`；功能收尾提交 `12d70e5`）
- 测试平台：Windows 主机；Android 16 / API 36 的独立 `sdk_gphone64_x86_64` 模拟器；Windows 11 x64 本机安装升级。
- **专项结论：播放恢复中心的第 5–11 节验收项通过。** S01–S08、A01–A06、R01–R09、W01–W07 以及第 10.1 节 10 个场景均有通过的自动化证据；A07 使用 `playback_health_test` 的重复错误/后台/暂停/短暂告警用例与 `player_controls_test` 回归。
- **整体发布验收：有条件通过，非全量无条件通过。** 第 12 节核心播放、控制、缓存、PiP、DLNA 回归通过；但两个旧账号互动集成用例和完整 Windows 自动化交互未通过/未完成，详见“未闭合项”。本轮未修改账号页；该问题不能写成通过，也未将其计作恢复中心专项失败或通过。

## 实际运行结果

- 干净发布提交 `72d31ff`：`flutter analyze lib test integration_test` **No issues found**；`flutter test` **270 项通过、2 项跳过**。首次全量运行遇到 2 个 Windows 临时文件锁偶发失败，单独重跑两项通过后全量复跑通过。
- Android 16/API 36 模拟器上的恢复专项与相关回归：**14 项通过**（3:47）：`source_recovery_test.dart` 2、`playback_recovery_center_test.dart` 6、`regional_fallback_test.dart` 1、`player_controls_test.dart` 5。实际日志在[检查记录目录](../docs/归档/检查记录/2026-12-22-播放恢复中心完整验收与双端发布/)。
- Android 正常播放入口回归：`app_test.dart` 的两个用例分别单独运行通过；`pip_test.dart` 通过；`dlna_discovery_test.dart` 通过。`app_test.dart` 同进程连跑时第二个用例一次点击未命中，单独重跑通过，保留原始日志供追溯。
- Android 正式 APK：`app.qingying.qingying`，versionName `1.1.0`、versionCode `37`，universal 含三个 ABI；V2 证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -P 16` 通过；三个 ABI 的 `libapp.so` 内嵌本地片源参数校验通过。已在模拟器安装并冷启动：`topResumedActivity=app.qingying.qingying/.MainActivity`，无 `FATAL EXCEPTION`，真实首页截图见证据目录。
- Windows 32：安装程序与主程序 ProductVersion `1.1.0+32`、未代码签名；本地 1.1.0.31 静默原地升级退出 0，注册表变为 `1.1.0+32`，安装后 `qingying.exe` 与干净构建哈希一致；启动窗口「清影」且 Responding；数据库 `user_version=4`、`integrity_check=ok`，业务计数保持 0（原库无记录）。
- 发布：Android Release id `491538821`；Windows Release id `491539973` 且为仓库 Latest；双 tag 指向 `72d31ff`，五个资产 API digest 与本地一致。详见 [RELEASE-37-32.md](RELEASE-37-32.md)。

## 验收项状态

| 编号/范围 | 状态 | 事实与证据 |
| --- | --- | --- |
| S01–S08 状态模型 | 通过 | `test/playback_recovery_test.dart` 覆盖 idle/attemptId、begin、阶段迁移、成功/失败/取消终态、重复启动、监听通知及过期更新不通知。 |
| A01–A03 迟到结果与任务隔离 | 通过 | 同上，覆盖取消后迟到成功/进度、新旧 attemptId 隔离及成功后旧回调不改状态。 |
| A04 页面退出 | 通过（集成） | `ACCEPT_EXIT_DURING_RECOVERY disposed=true lateExceptions=0`：恢复中退出页面，迟到请求不更新播放器或页面。 |
| A05 片源切换 | 通过（集成） | `ACCEPT_PROVIDER_CHANGE_DURING_RECOVERY oldCalls=2 cancelled=true`：使用 `AppState.setPrimary(false)` 真实替换 provider 并通知；旧任务未提交候选。 |
| A06 集数切换 | 通过（集成） | `ACCEPT_SWITCH_DURING_RECOVERY oldTask=ignored episode=2 positionMs=7874`：恢复中全屏点下一集，取消旧任务并实际播放新集，迟到失败不回写。 |
| A07 重复错误 | 通过（健康层+播放器回归） | `playback_health_test` 的重复错误不延长、暂停/后台/短暂告警不误判和 `player_controls_test` 的 TCP 告警/暂停/切线全屏回归通过；页面没有连续多次失败注入的专用录制。 |
| R01 当前线路重解析 | 通过（单元） | `source_recovery_test` 断言首次即当前线路，然后备用线路；刷新相同身份不重复请求。`regional_fallback_test` 确认受限线路只多一次恢复重解析，不递归循环。 |
| R02–R05 备选/匹配/排除 | 通过 | 既有单元测试与集成测试：备用顺序、严格标题/年份/演员/导演/集数匹配、缺集不替换、排除 covip/直播；同片搜索成功/重入回归通过。 |
| R06–R08 媒体检查/播放确认/预算 | 通过 | 单测覆盖解析/媒体/播放失败事件、请求超时、候选上限 12；集成覆盖媒体检查失败跳下一线路、音频/视频确认成功与全失败。 |
| R09 全失败回退 | 通过（集成） | `ACCEPT_SEARCH_EXHAUSTED noLoop=true originalFilm=true`；断言观看记录仍为原线路索引 0、原集数第 2 集和 12 秒续播位置。 |
| 界面 W01–W07 | 通过（组件级） | `test/playback_recovery_panel_test.dart` 覆盖进行中阶段/进度、成功/失败/取消、同控制器双视图、重复点击、无候选。集成成功/失败卡实际显示线路、进度与操作。 |
| 第 10.1 节集成场景 1–7、10 | 通过（自动化） | 见下表。第 10 条使用 Flutter 生命周期 paused/resumed 注入，非实体手机 OS 后台录屏。 |
| 第 10.1 节集成场景 8、9 | 通过（自动化） | 新 `playback_recovery_center_test.dart` 切集/退出集成测试，见上。 |
| 第 11 节性能/稳定 | 通过（自动化） | 恢复提示实测 1377ms；20 次恢复后编号递增、10 次取消无活动任务；默认预算/12 候选单测通过；恢复状态更新只触发局部 ListenableBuilder，不重建视频画面；SharedPreferences 仅少量同步内存读取。 |
| 第 12 节回归 | 部分通过 | 通过：正常播放/控制/全屏/倍速/TCP 告警/自动下一集/选集、缓存与 HLS/AES 离线、画中画、DLNA 发现与 SOAP、收藏历史、首页。未闭合：账号互动两个旧集成用例失败；`windows_test.dart` 未完成；未做实体电视/手机。 |
| 第 13 节发布前检查 | 通过（Android/Windows 构建与安装） | analyze/test 干净提交通过；Android 正式签名、包名、版本、universal、zipalign、SHA 校验通过；Windows 安装、启动、31→32 覆盖验证通过，未执行卸载（避免删用户数据）。 |

## 第 10.1 节场景对应证据

| # | 场景 | 通过证据 |
| --- | --- | --- |
| 1 | 当前线路 HTTP 403，备用成功续播 | `regional_fallback_test.dart`：真实 HLS 403，自动换线，12 秒起播并继续播放，手动切回失败保留原线路。 |
| 2 | 当前线路连接超时，刷新后新媒体地址成功 | `ACCEPT_TIMEOUT_REFRESH ... oldAttempts=2 refreshCalls=1 positionMs=12579`，详情面板含 `检查超时`。 |
| 3 | 当前线路解析成功但媒体检查失败，跳下一线路 | `ACCEPT_MEDIA_CHECK_SKIP current=坏媒体线路 result=mediaCheck next=好线路 positionMs=12000`，详情含 `媒体检查失败`。 |
| 4 | 候选媒体打开但无法确认实际进度 | `source_recovery_test.dart` 的全失败集成：HTTP 200 非视频候选进入播放确认后失败；最终界面 `播放确认失败`。 |
| 5 | 同名不同年份/季不能替换 | `source_recovery_test.dart`：wrong-year/wrong-season 候选未被解析，成功使用匹配的同片同集。 |
| 6 | 缺当前集不能替换 | 同集成测试新增 `missing-current-episode` 候选（仅第 1 集）且断言未被解析；失败集数不替换。 |
| 7 | 所有候选失败恢复原上下文并显示失败状态 | `ACCEPT_SEARCH_EXHAUSTED ...`；原影片/历史保留，界面恢复失败卡。 |
| 8 | 恢复中切集，旧任务不回写 | `ACCEPT_SWITCH_DURING_RECOVERY oldTask=ignored episode=2`。 |
| 9 | 恢复中退出页面，迟到请求无异常 | `ACCEPT_EXIT_DURING_RECOVERY disposed=true lateExceptions=0`。 |
| 10 | 恢复中后台不新增恢复任务 | `ACCEPT_BACKGROUND_DURING_RECOVERY suspended=true extraAttempts=0`。 |

附加 A05：`ACCEPT_PROVIDER_CHANGE_DURING_RECOVERY oldCalls=2 cancelled=true`。

## 未闭合项与边界

- 账号互动集成：`social_test.dart` 与 `account_edges_test.dart` 的本机夹具运行未通过（分别停在登录提示/注册密码不一致文本断言）。本轮未改账号页，也未定位到根因；不计入专项通过。
- Windows `integration_test/windows_test.dart` 在本机 Debug 集成运行中两次未跑到结束（先因缺少夹具路径修复后仍 `did not complete`）；正式安装包的升级、启动与 `.so` 参数校验通过，但不能等价替代全部 Windows 键盘/播放自动化。
- 未在实体 Android 手机上安装或做真实源 403/超时；验收使用独立模拟器和受控媒体夹具。后台场景为测试绑定的生命周期事件，并非系统级长时间录屏。
- 未对 Windows 发布包执行卸载，避免影响本地用户安装与数据。Android 正式包为调试安装验证，不是手机上从 36 到 37 的实体升级。

## 归档

- 恢复专项、完整单测/分析和回归日志：[docs/归档/检查记录/2026-12-22-播放恢复中心完整验收与双端发布](../docs/归档/检查记录/2026-12-22-播放恢复中心完整验收与双端发布/)
- 正式双端发布记录：[RELEASE-37-32.md](RELEASE-37-32.md)
- 实现状态：[验收文档第 16 节](../docs/PLAYBACK_RECOVERY_CENTER_ACCEPTANCE.md#16-当前实现对应关系2026-12-22-更新)
