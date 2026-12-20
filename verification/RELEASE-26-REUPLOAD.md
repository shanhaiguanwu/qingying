# Android 第 26 版重新构建与上传收尾（2026-12-20）

## 结果

- 源码：`main` 提交 `76788bc2025fe88aec9e0d18c9c3321727b3292d`（PR #3 合并后的最新代码）。
- 本地归档：`dist/qingying-1.1.0-26-release.apk`，107,535,501 字节，SHA-256 `3b5a1cd8bee0ec00d6f0c748a183243389d8a4cff29a96e4104439a00f694d95`；`dist/qingying-1.1.0-26-release.apk.sha256` 95 字节。
- GitHub Release：[qingying-v1.1.0-26](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-26)，资产 `qingying-1.1.0-26-release.apk`（107,535,501 字节，digest `sha256:3b5a1cd8…f694d95`）和 `qingying-1.1.0-26-release.apk.sha256`（95 字节）均为 uploaded。
- Release 正文的 APK SHA-256 已从旧包摘要 `ad0d0dc1…20ab25` 更正为 `3b5a1cd8…f694d95`；标签 `qingying-v1.1.0-26` 与 `target_commitish` 已从 `ef3786a` 改为 `76788bc`。

## 验证

- `apksigner verify --verbose --print-certs`：v2 签名通过，1 个签名者，证书 SHA-256 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`，与 2026-10-23 固定签名一致。
- `aapt dump badging`：`app.qingying.qingying`，`versionName=1.1.0`，`versionCode=26`，minSdk 24，targetSdk 36，native-code `arm64-v8a` `armeabi-v7a` `x86_64`。
- `zipalign -c -P 16 -v 4`：`Verification successful`。
- 从 GitHub Release 下载两个资产到 `build/verification/release-v26-reupload/`：APK 的 SHA-256 与本地 `dist` 文件一致，`.sha256` 字节一致；GitHub API 返回的资产 digest 也一致。
- `flutter analyze` 无问题；`flutter test` 206 项通过、2 项跳过（2026-12-20 重建前运行）。本轮未在设备上重新执行覆盖安装或线上更新流程。

## 过程

2026-12-20 13:08 的 Codex 会话执行「构建最新的代码安装包并上传GitHub」：`flutter analyze`、`flutter test`、`flutter build apk --release` 成功并校验 APK；上传 .sha256 成功，APK 的 `gh release upload` 多次未完成登记，改用上传 API 后，该上传在 Codex 会话于 13:26 因额度中断后仍继续，13:32:06（UTC 05:32:06Z）最终完成。本会话 13:40 接手核对：资产已在 Release 中且 digest 与本地一致，随后更正了 Release 正文摘要并同步了标签/目标提交，完成收尾。
