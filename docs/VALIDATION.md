# 验证记录

## 正式版验证（2026-12-18）

本轮验证覆盖 Android 第 26 版的签名、对齐和发布附件校验，以及 Windows 第 21 版的本地重建。自动化测试结果和设备验收范围见[正式发布与校验记录](../verification/RELEASE-UPDATES.md#正式发布与校验记录)。以下各节保留对应版本的测试结果。

## 独立仓库迁移时的本地复核（2026-12-16）

- 环境：Windows x64、Flutter 3.47.7 stable、Dart 3.13.5。
- `flutter analyze`：通过，`No issues found!`。
- `flutter test`：111 项通过、1 项跳过。
- 本次复核未执行 APK 构建、Windows 打包或 Android 集成测试，不能视为安装包构建验收。

## 本次上传前复核（2026-10-21）

- flutter analyze --no-pub：通过，No issues found。
- flutter test：4 项单元测试通过。
- git diff --cached --check：通过。
- 已检查提交范围，没有 APK、签名私钥、个人令牌、SDK、构建缓存或 Android 本机配置。

## 已执行的 Android 集成验证

独立 Android 模拟器上已完成两项集成测试：

1. 测试目录、真实在线播放、收藏、历史、MP4 缓存和下载后离线播放。
2. 普通 HLS、AES-128 HLS 的分段下载与离线播放，以及本地 DLNA SOAP 接收端协议验证。

集成结果：All tests passed。测试视频来自 Flutter 官方文档资产，不是原 APK 的影视内容。上传前的后续更改为源码格式、文档和测试资产准备脚本；本轮没有再次执行全部 Android 集成测试。

## 尚未验证或实现

原片源详情及播放适配、完整原 App 功能一致性、真实电视 DLNA、画中画真机行为、账号及评论弹幕等，详见项目 README。该提交是开发快照，不是正式发布验收。
