# 项目文档索引

## 当前使用

- [开发流程](DEVELOPMENT.md)：多台电脑同步、分支、提交和 PR。
- [分支说明](BRANCHES.md)：当前分支策略和已清理的历史分支。
- [验证说明](../verification/README.md)：本地夹具、模拟服务和集成测试命令。
- [播放恢复中心规划](PLAYBACK_RECOVERY_CENTER_PLAN.md) 与[验收标准](PLAYBACK_RECOVERY_CENTER_ACCEPTANCE.md)：恢复状态机、播放接入、界面与分阶段验收要求。
- [HLS 清晰度与播放器画质档位规划](VIDEO_QUALITY_PLAN.md)：HLS 变体选择、mpv 缩放档位、播放器接入和分阶段验收要求。
- [HLS 清晰度与播放器画质档位验收标准](VIDEO_QUALITY_ACCEPTANCE.md)：测试环境、清晰度切换、mpv 档位、性能门槛和证据要求。
- [发布更新记录](../verification/RELEASE-UPDATES.md)：Android 和 Windows 发布、校验和签名状态。
- [Android 签名事故记录](../verification/ANDROID-SIGNING-INCIDENT-20261221.md)：1.1.0.31–33 的证书问题与 1.1.0.34 签名修复。

## 审查与历史记录

以下文档记录了历史代码审查与早期验证过程，内容中的历史版本号与旧环境状态不代表当前发布基线：

- [代码审查与真机测试记录（2026-10-21）](CODE_REVIEW_2026-10-21.md)：附 2026-12-26 整改跟踪状态表。
- [历史验证记录](VALIDATION.md)：早期版本的功能与设备验证记录（最新验证见 [`verification/`](../verification/README.md)）。

`docs/归档/` 下的对话记录和检查记录只用于追溯历史过程；开发环境、目录导览与 Git 协作流程请直接查阅根目录 [README](../README.md) 与 [开发流程](DEVELOPMENT.md)。
