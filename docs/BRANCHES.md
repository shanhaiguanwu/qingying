# 分支说明

## 当前分支地图

当前远端只保留发布和开发基线 `main`：

| 分支 | 用途 | 当前状态 |
| --- | --- | --- |
| `main` | 当前开发基线和发布线 | 活跃，`origin/HEAD` 指向此分支 |

以下三个功能分支已经合并到 `main` 并从远端删除：

| 已删除分支 | 用途 |
| --- | --- |
| `feat/android-in-app-update` | Android 应用内更新功能 |
| `feat/windows-in-app-update` | Windows 应用内更新功能 |
| `feat/ui-refresh` | 界面刷新和 Windows 观看帧文件修复 |

## 当前工作方式

- 新功能从 `main` 创建短期 `feat/<topic>` 分支。
- 修复从 `main` 创建短期 `fix/<topic>` 分支。
- 分支合并后，以 `main` 上的合并结果和测试结果为准。
- 合并确认后删除本地分支和远端分支，避免已完成分支继续出现在工作列表中。
- 发布只从 `main` 打标签。Android 使用 `qingying-v<版本名>-<构建号>`，Windows 使用 `qingying-windows-v<版本名>-<构建号>`。

## 清理已合并分支

以下命令用于未来仍存在的已合并分支。当前列出的三个分支已经删除，无需重复执行。

删除前可再次确认分支已经合并：

```bash
git fetch --prune origin
git branch --merged main
git log --oneline main..origin/feat/android-in-app-update
git log --oneline main..origin/feat/windows-in-app-update
git log --oneline main..origin/feat/ui-refresh
```

这三个功能分支已经完成清理。以后新工作按短期功能分支处理：

```bash
git switch main
git pull --ff-only origin main
git switch -c feat/<topic>
```

合并后删除远端分支：

```bash
git push origin --delete feat/android-in-app-update
git push origin --delete feat/windows-in-app-update
git push origin --delete feat/ui-refresh
```
