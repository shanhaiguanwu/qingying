# Android 1.1.0.31–1.1.0.33 签名证书不连续问题（2026-12-21）

## 现象

用户在手机上通过应用内更新安装 1.1.0.33 时，MIUI 安装器报：

- 安装失败(-7)
- 失败原因：与已安装应用签名不同
- 版本显示 `1.1.0 -> 1.1.0`

## 原因

Android 要求覆盖安装的 APK 与已安装应用使用同一签名证书。实测核对各正式版 APK 的证书（`apksigner verify --print-certs`）：

| 版本 | 证书 SHA-256 | CN |
| --- | --- | --- |
| 1.1.0.21（及更早公开版） | `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae` | Qingying |
| 1.1.0.26–1.1.0.30 | `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd` | Qingying Release 2026 |
| 1.1.0.31 / 32 / 33 | `fa11be183f0f8c3d9840e4469f547187d7c7d7764958f5fb944de402c55733ae` | Qingying |

- 2026-10-23 的 [RELEASE-10.md](RELEASE-10.md) 记录正式切换为新证书 `9281b4df…`，密钥为 `.local/qingying-release-20261023.jks`，另有外层项目根目录的 `qingying-signing-backup-20261023.zip`（4,784 字节，SHA-256 `d1d5b7cb17343c00742513d105df60d598153e42be895889b4308d1cbeaf22a3`）。26–30 版均按该证书签名。
- 发布 31–33 时，本机 `.local/release-signing.properties` 指向 2026-10-21 的旧密钥 `release-keystore.jks`（`fa11be18…`）。当时没有核对上一正式版的证书指纹，仅与 20/21 版比对，误称“与既有版本一致”，导致 31–33 全部使用旧证书签名。
- 因此：已安装 26–30 版（证书 `9281b4df…`）的设备无法覆盖安装 31–33 版（证书 `fa11be18…`），系统返回 -7；应用内更新提示可更新但安装必然失败。

## 当前状态（2026-12-21 后续更新）

- 此前在旧工作区路径中未找到正确密钥，用户曾决定暂缓打包。本轮已从外层工作区根目录的 `qingying-signing-backup-20261023.zip` 恢复 2026-10-23 密钥与配置到 `.local/`；keytool 核对 `.local/qingying-release-20261023.jks` 的证书 SHA-256 为固定值 `9281b4df…`，`.local/release-signing.properties` 的 `storeFile` 已指向该密钥。私密材料未提交或公开。
- 已用正确密钥构建并发布 [Android 1.1.0.34](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-34)（versionCode 34，Release id `491187585`，tag 指向 `bbfd18a`）。该构建的 v2 证书为 `9281b4df…`，详见 [ANDROID-BUILD-34.md](ANDROID-BUILD-34.md)。26–30 版用户可直接覆盖升级并保留数据；31–33 用户需先卸载一次再安装 34。从 34 起延续固定正式证书，切勿继续发布旧证书 `fa11be18…` 的包。
- 现有 1.1.0.31–33 的源码、文档与 GitHub Release 保持原样；事故经过与恢复要求保留供追溯。
- 2026-12-21 晚间 ADB 进一步确认：手机仍安装 1.1.0.28（正式证书），应用却保留了 1.1.0.33 的已下载缓存；该缓存 SHA-256 与 1.1.0.33 发布记录一致，旧证书无法覆盖安装在 28 版上。旧版只显示缓存为可安装，因而没有请求新版本信息。本地新增的提前证书校验会在恢复缓存时拒绝该旧证书包并继续检查最新版本（测试覆盖，尚未发布到手机）。
- **已实装修复版**：用户纠正“手机只有 1.1.0.33”后，22:15 重新读取手机，实际版本仍为 `versionCode=28`，设备上的 `base.apk` SHA-256 `0363dfd312021b9ab1c449348f5e30541bea49a8526cc83e3c15abe486c35bdb` 与官方 28 包一致。22:16 重新核对官方 34 的 SHA-256 `75ea0db4831932f3183a8ff9085d229722cdd90412302ced9e55386a147915c0` 及 V2 证书 `9281b4df…` 后，用 `adb install -r` 覆盖成功，没有卸载或清数据。升级后 `versionCode=34`，设备上 APK 哈希与官方 34 相同；应用重启后“应用更新”显示“已是最新版本 1.1.0.34”，手动点击检查也返回该结果。

## 恢复要求（已执行，留档）

1. 取回 2026-10-23 的正确私钥及其配置：`.local/qingying-release-20261023.jks` 与 `.local/release-signing.properties`（或从 `qingying-signing-backup-20261023.zip` 恢复）。校验 keystore 证书 SHA-256 必须为 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`。这些文件是私密材料，不得提交或上传。
2. 构建前确认 `.local/release-signing.properties` 已指向正确 keystore；构建命令必须带 `--dart-define-from-file=.local/original-defines.json`（大师兄为默认片源）：
   `flutter build apk --release --dart-define-from-file=.local/original-defines.json`
3. 提升 Android 构建号（建议 34），发布新 Release；发布前用 `apksigner verify --print-certs` 核对新 APK 证书为 `9281b4df…` 且 v2 签名、16 KB 对齐通过。
4. 26–30 版用户可正常覆盖升级到正确签名的修复版并保留数据；已安装 31–33（旧证书 `fa11be18…`）的设备需先卸载一次再安装修复版。旧 ≤21（`fa11be18…`）设备同样需要一次性卸载。发布说明应如实写明。
5. 不要在没有正确密钥时自行生成新密钥或继续用旧密钥发版；发版约定补充：**新 APK 的签名证书必须等于上一正式版的证书指纹**。

## 临时处置（已结束）

- 修复版发布前曾建议已安装 1.1.0.30（或 26–30 之间）的用户暂勿更新到 31–33。现已可下载并安装 1.1.0.34：26–30 用户可直接覆盖升级并保留数据。
- 已安装 31–33 旧证书版本的用户：请先导出需要保留的配置，再卸载并安装 1.1.0.34；卸载会清除本地收藏、历史与下载缓存。从 34 起可正常覆盖升级。
