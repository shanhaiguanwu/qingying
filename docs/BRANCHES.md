# 分支说明

## 当前分支地图

当前远端只保留发布和开发基线 `main`：

| 分支 | 用途 | 当前状态 |
| --- | --- | --- |
| `main` | 当前开发基线和发布线 | 活跃，`origin/HEAD` 指向此分支 |

以下功能/修复分支已经合并到 `main` 并完成清理：

| 已删除分支 | 用途 |
| --- | --- |
| `feat/android-in-app-update` | Android 应用内更新功能 |
| `feat/windows-in-app-update` | Windows 应用内更新功能 |
| `feat/ui-refresh` | 界面刷新和 Windows 观看帧文件修复 |
| `fix/code-review-and-docs` | 代码审查 P1/P2 隐患收口与文档修复 |
| `feat/video-quality` | HLS 清晰度切换与画质档位基础实现 |
| `feat/player-ui-shadcn` | 响应式 Zinc 播放页与无边框控件改版 |
| `feat/player-ui-drawer-polish` | 全屏边缘进度条与统一右侧抽屉 |
| `feat/video-quality-real-render` | mpv 渲染画质档位与 CAS/FSR GPU shader 实效修复 |
| `feat/line-probe-closeout` | 播放线路探测收尾、双端适配与盲审返修 |

## 当前工作方式

- 新功能从 `main` 创建短期 `feat/<topic>` 分支。
- 修复从 `main` 创建短期 `fix/<topic>` 分支。
- 分支合并后，以 `main` 上的合并结果和测试结果为准。
- 合并确认后删除本地分支和远端分支，避免已完成分支继续出现在工作列表中。
- 发布只从 `main` 打标签。Android 使用 `qingying-v<版本名>-<构建号>`，Windows 使用 `qingying-windows-v<版本名>-<构建号>`。

## 清理已合并分支

新工作统一按短期分支处理，合并确认后再清理已合入分支：

```bash
git switch main
git pull --ff-only origin main
git switch -c feat/<topic>
```

合并后核对并删除本地和远端分支：

```bash
git fetch --prune origin
git branch --merged main
git branch -d feat/<topic>
git push origin --delete feat/<topic>
```
