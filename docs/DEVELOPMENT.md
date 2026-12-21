# 新手开发流程

这套流程适合在多台电脑上开发清影。把 `main` 当作稳定的发布线，每项工作使用一个短期分支。不要在 `main` 上直接开发。

## 第一次使用一台电脑

安装 Git、Flutter、Android SDK。Windows 开发还需要 Visual Studio 的 C++ 桌面开发工具。

```powershell
git clone https://github.com/shanhaiguanwu/qingying.git
cd qingying
flutter pub get
flutter analyze
flutter test
```

本地片源配置、签名文件和其他 `.local/` 文件不会随 Git 同步。需要这些文件时，从可信位置安全复制到本机，不要提交到仓库。

## 开始一项新工作

每次开始工作前先同步远端 `main`：

```powershell
git switch main
git pull --ff-only origin main
git switch -c feat/简短主题
```

修复问题时使用 `fix/简短主题`，文档工作可以使用 `docs/简短主题`。主题使用英文短名更适合命令行，例如 `feat/player-retry`。

## 开发过程中

先查看改动，再提交一组有明确目的的变更：

```powershell
git status
git diff
flutter analyze
flutter test
git add README.md lib/ui/movie_page.dart
git commit -m "docs: reorganize README"
```

提交应当小而完整。不要把构建产物、密钥、`.local/` 配置或无关格式化一起提交。

## 换到另一台电脑继续工作

如果工作已经提交并推送：

```powershell
git fetch origin
git switch feat/player-retry
git pull --ff-only origin feat/player-retry
```

如果分支还没有推送，先在原电脑推送：

```powershell
git push -u origin feat/player-retry
```

没有提交的改动不会被 Git 同步。换电脑前先提交，或者使用 `git stash` 暂存后再处理。更稳妥的方式是先提交一个清楚标注“进行中”的本地提交，再推送到自己的功能分支。

## 什么时候提交 PR

功能已经完成到可以让别人检查时就提交 PR。至少应满足以下条件：

- 改动范围和目标清楚。
- `flutter analyze` 通过。
- 相关测试通过，或在 PR 中说明无法运行的测试和原因。
- README、版本号或验收文档已经同步更新（如果改动涉及这些内容）。
- 没有提交密钥、片源配置、构建产物和无关文件。

PR 的目标分支选择 `main`。标题说明结果，正文说明改了什么、如何验证、还有什么限制。开发还没完成时可以先推送分支，但不必急着提 PR。需要提前讨论设计或希望保存审查记录时，可以提一个标记为 Draft 的 PR。

推送并创建 PR 前：

```powershell
git fetch origin
git rebase origin/main
flutter analyze
flutter test
git push -u origin feat/player-retry
```

如果远端分支已经有其他人的提交，不要强制推送。先和对方确认，再通过合并或变基解决冲突。

## 合并 PR 之后

在本机更新 `main`，确认合并结果：

```powershell
git switch main
git pull --ff-only origin main
flutter analyze
flutter test
```

确认不再需要旧分支后删除本地分支：

```powershell
git branch -d feat/player-retry
git fetch --prune origin
```

远端分支删除由仓库维护者在确认 PR 已合并后执行。当前仓库中已有的历史 `feat/*` 分支说明见 [`BRANCHES.md`](BRANCHES.md)。

## 日常最短流程

```powershell
git switch main
git pull --ff-only origin main
git switch -c feat/my-change
# 编码和测试
git add .
git commit -m "feat: describe the change"
git push -u origin feat/my-change
# 在 GitHub 创建 Draft 或正式 PR，目标为 main
```

开发中遇到冲突、测试失败或不确定是否应提交 PR，先保留当前分支和提交记录，再处理问题。不要直接删除分支或重置 `main`。
