# 继续观看按进度后台补帧（2026-12-20）

## 行为

首页「继续观看」卡片没有缓存帧时，不再只显示海报/渐变占位：`WatchThumb.onMissingFrame` 只由 `_ContinueCard` 传入，`WatchFrameBackfill.request` 用该条 `WatchEntry` 的 `line`、`episode`、`positionMs` 重新解析媒体，后台用 media_kit `Player` + `VideoController`（静音、无窗口）打开到该位置，等首帧后用 `player.screenshot(format: 'image/jpeg')` 抓帧，经黑帧检测后写回 `WatchFrames` 缓存，卡片随即刷新。没有观看记录的视频不会进入这条路径。

## 约束

- 单并发队列；同一 source/film/line/episode/进度秒只请求一次，并发调用共享同一 `Future`；失败静默回退到原海报/占位；所有等待有 5–8 秒超时，`finally` 释放 `Player` 和本地 `PlaylistServer`。
- 与播放一致：`resolveEpisode → MediaProbe.prepare → PlaylistServer.open`，广告过滤后的时间用 `CleanPlaylist.fromOriginal` 映射。
- 帧大小 1 KiB–2 MiB 才接受，并复用 `WatchFrames.isMostlyBlack` 防黑帧覆盖。
- `WatchFrames.revision` 在 `remove/clear` 递增；补帧保存前比对 revision 与 `LibraryStore.lastWatch`，保存后再查一次，记录已删就同步 `WatchFrames.remove`。
- `LibraryStore.deleteHistory` / `clearHistory` 现在自己调用 `WatchFrames.remove` / `WatchFrames.clear`（UI 原调用保留）；UI 还调用 `WatchFrameBackfill.forget/forgetAll` 清去重记录。
- 只改数据层与 `WatchThumb`，不触发全站封面抓帧。

## 验证

- `flutter analyze` 无问题；`flutter test` 218 项通过、2 项跳过（新增 `watch_frame_backfill_test.dart` 的资格/去重/共享一次抓帧，`watch_thumb_test.dart` 的补帧回调与已有帧不请求，`watch_frames_test.dart` 的删除/清空同步删帧）。
- 未在真机验证实际网络视频解码抓帧（ADB 设备本轮不在线）；未在 Windows 真机验证该路径。仅覆盖逻辑与 Widget 级测试。
