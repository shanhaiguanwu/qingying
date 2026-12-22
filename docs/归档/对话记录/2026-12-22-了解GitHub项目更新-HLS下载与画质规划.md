# 2026-12-22 了解 GitHub 项目更新：HLS 下载统一与画质规划

## 为什么

用户要求了解 GitHub 项目相对本地的新更新。本次为只读调查，不修改业务代码，不拉取或合并提交。

## 发现

- GitHub API 显示远端 `main` 最新为 `c1cc1fb`（2026-12-22），本地 `main` 仍为 `6f4b0ba`，**落后 2 个提交**。`git fetch` 连续遭遇连接重置/超时，本地 `origin/main` 跟踪引用未刷新；远端状态以 GitHub API 为准。
- `41722a9`（2026-12-22T08:14:19Z，作者 `shanhaiguanwu`）`feat: unify HLS download plans across platforms`：14 个文件，+1271/−261。
  - 新增共享 `lib/data/hls_manifest.dart`（HLS 主/媒体清单解析、加密信息和 `HlsDownloadPlan` JSON v1；506 行）与 Android `HlsPlanDownloader.kt`（227 行）。
  - 调整 `DownloadService.kt`、`MainActivity.kt`、`desktop_downloads.dart`，并小改 `media_probe.dart`、`movie_page.dart`、`app_state.dart`、`library_store.dart`、`main.dart`、`native_bridge.dart`，让 Android/Windows 的 HLS 下载共用下载计划；扩充 `app_test.dart`，新增 `test/hls_manifest_test.dart`。
- `c1cc1fb`（2026-12-22T09:22:25Z，作者 `shanhaiguanwu`）`docs-video-quality-docs`：3 个文档文件，+691。
  - 新增 `docs/VIDEO_QUALITY_PLAN.md` 与 `docs/VIDEO_QUALITY_ACCEPTANCE.md`，并更新文档索引；主题是 HLS 清晰度选择（自动/1080p/720p/480p）与 mpv 画质档位（标准/高清/锐化增强/FSR）。
  - 验收文档明确标注 **当前状态为待实施，功能尚未实现/未验收**；新增的是规划，不是已发布功能。

## 发布与同步状态

- GitHub Releases 最新仍为 Windows `1.1.0.32`（Latest）和 Android `1.1.0.37`，即本地提交 `72d31ff` 的发布；**上述两个新提交尚未提升版本号，也没有新 Release/安装包**。
- 远端仅 `main` 分支；没有开放 PR，没有开放 Issue；GitHub API 对 `c1cc1fb` 无状态检查/检查运行记录。
- 本地上一轮发布提交与文档提交仍为 `72d31ff`/`6f4b0ba`；原未提交 `.gitignore`、`windows/.gitignore`、`windows/runner/desktop_bridge.cpp` 等改动未触碰。

## 没验证什么

- 因 `git fetch` 失败，未把新提交拉到本地，未在本地运行新提交的 `flutter analyze`/`flutter test`，也未验证新 HLS 下载实现的运行质量或双端实际下载。
- 本次未拉取、合并、构建或发布新版本；根目录 README 的当前发布信息仍对应 Android 37 / Windows 32，与新提交无冲突。
