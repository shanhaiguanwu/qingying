# 分支说明

## 当前分支地图

截至当前仓库状态，远端存在以下分支：

| 分支 | 用途 | 当前状态 |
| --- | --- | --- |
| `main` | 当前开发基线和发布线 | 活跃，`origin/HEAD` 指向此分支 |
| `feat/android-in-app-update` | Android 应用内更新功能 | 已完成，分支尖端已包含在 `main` |
| `feat/windows-in-app-update` | Windows 应用内更新功能 | 已完成，分支尖端已包含在 `main` |
| `feat/ui-refresh` | 界面刷新和 Windows 观看帧文件修复 | 已完成，分支尖端已包含在 `main` |

三个 `feat/*` 分支都已经是 `main` 的祖先。它们保留的是历史开发入口，不代表当前仍在进行中的工作，也没有独立于 `main` 的未合并提交。

## 当前工作方式

- 新功能从 `main` 创建短期 `feat/<topic>` 分支。
- 修复从 `main` 创建短期 `fix/<topic>` 分支。
- 分支合并后，以 `main` 上的合并结果和测试结果为准。
- 合并确认后删除本地分支和远端分支，避免已完成分支继续出现在工作列表中。
- 发布只从 `main` 打标签。Android 使用 `qingying-v<版本名>-<构建号>`，Windows 使用 `qingying-windows-v<版本名>-<构建号>`。

## 清理已合并分支

删除前可再次确认分支已经合并：

```bash
git fetch --prune origin
git branch --merged main
git log --oneline main..origin/feat/android-in-app-update
git log --oneline main..origin/feat/windows-in-app-update
git log --oneline main..origin/feat/ui-refresh
```

当前三个功能分支相对 `main` 均无未合并提交。删除本地引用：

```bash
git branch -d feat/android-in-app-update
git branch -d feat/windows-in-app-update
git branch -d feat/ui-refresh
```

删除远端分支需要明确确认后再执行：

```bash
git push origin --delete feat/android-in-app-update
git push origin --delete feat/windows-in-app-update
git push origin --delete feat/ui-refresh
```
