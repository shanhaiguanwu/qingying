# Android 1.1.0.36 与 Windows 1.1.0.31 数据库迁移热修复记录（2026-12-21 夜）

## 问题与修复

- 用户反馈 Windows 1.1.0.30 启动显示「启动未完成」，错误为 `table ad_markers already exists`。只读检查原数据库：`PRAGMA integrity_check=ok`、`user_version=3`，但 `ad_markers` 已存在（收藏、历史、广告标记当前均为 0 条）。这是数据库表结构领先于 `user_version` 的残留状态。
- 原因：`LibraryStore.open` 的 v4 迁移无条件执行 `CREATE TABLE ad_markers`，遇到上面这种 v3 数据库就因表已存在而报错，导致启动被拦住。数据库文件并未损坏，问题在迁移语句不幂等。
- 修复提交 `a2f9ec9` 将 v4 迁移改为 `CREATE TABLE IF NOT EXISTS ad_markers`；后续 sqflite 仍会把 `user_version` 更新到 4，已有数据不动。版本提交 `c0a2ddcb7dcd8f40a6d5c0be2ccea80b9deb94fb` 将 Android 构建号升到 36、Windows 升到 31。
- `test/library_migration_test.dart` 新增回归：构造 `user_version=3` 且已有 `ad_markers` 的数据库，放入收藏与广告标记，调用 `LibraryStore.open`；验证不抛错、`user_version` 变为 4、收藏与广告标记数据保留。这个回归也验证了原数据不是靠删除数据库恢复的。
- 既有未提交的 `lib/data/hls_ads.dart`、`lib/ui/movie_page.dart`、`test/hls_ads_regression_test.dart`、Windows 桥接等改动不属于本次修复，被保留原样且未进入热修复提交/安装包。

## 热修复产物

- Android：[`qingying-v1.1.0-36`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-36)，Release id `491404828`，标题「清影 Android 1.1.0.36」，发布 `2026-12-21T15:15:13Z`，非草稿、非预发布。归档 `dist/release-36-31/qingying-1.1.0-36-release.apk`：107,978,217 字节，SHA-256 `df983c2b1c5108e835adef6cd95e536bbc4e998af279371395e32630742508c7`；同名 `.sha256` 97 字节。
- Windows：[`qingying-windows-v1.1.0-31`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-31)，Release id `491405782`，标题「清影 Windows 1.1.0.31」，发布 `2026-12-21T15:15:15Z`，非草稿、非预发布，设为仓库 Latest。归档 `dist/release-36-31/Qingying-1.1.0-windows-x64-setup.exe`：28,969,249 字节，SHA-256 `16e20a07d7180b53522e67cc910d319986cd2cbc2d1c22cfa82e29dbd6fdbea4`；`SHA256SUMS.txt` 104 字节、`THIRD-PARTY-NOTICES.txt` 1384 字节。
- 两个 tag 都指向发布提交 `c0a2ddc`。上传后 GitHub API 报告的五个资产 size 与 sha256 digest 均与本地复算一致；未修改旧版 35/30 的资产，改为在其 Release 说明顶部追加已知问题与热修复链接。

## 验证

- 干净发布提交上 `flutter test`：**237 项通过、2 项跳过**；`flutter analyze lib test integration_test`：`No issues found!`。
- Android 36：`aapt2` 确认 `app.qingying.qingying`、versionName `1.1.0`、versionCode `36`、minSdk 24、targetSdk 36，universal 含 `arm64-v8a`、`armeabi-v7a`、`x86_64`；`apksigner` 的 V2 证书为固定正式证书 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16` 通过。三个 ABI 的 `libapp.so` 含 original-defines 的密钥与签名摘要字符串。
- Windows 31：安装程序与 `qingying.exe` 的 ProductVersion 为 `1.1.0+31`；安装程序/主程序均为 `NotSigned`；`data/app.so` 仍含本地片源密钥与签名摘要参数。
- **真机外的最关键验证（Windows 本机原地升级）**：安装前将原 `qingying.db` 备份到临时目录；原安装为 `1.1.0+30`，数据库 `user_version=3`、完整性 ok、三张业务表均 0 条。运行 Windows 31 安装程序覆盖成功，卸载注册项 DisplayVersion 变为 `1.1.0+31`；安装后的 `qingying.exe` 与 `data/app.so` 哈希均与构建产物一致。重新启动后进程 Responding，主窗口标题「清影」；数据库 `user_version=4`、`PRAGMA integrity_check=ok`，收藏/历史/广告标记计数仍均为 0。**未卸载、未删除数据库，原库已通过新迁移成功打开。**
- 回归测试中用非零数据单独验证了迁移前后收藏和广告标记保留；本机这份数据库原本没有业务记录，不能把本机计数为 0 说成业务记录保留的证明。

## 未验证

- 发布前没有重新下载大资产（沿用上传后 GitHub API 的 digest 与本地 SHA-256 对账）。未重跑 Android 集成测试，也未对 Android 真机/模拟器安装 36（设备当时不在线）；Android 36 与 Windows 31 的代码差异只来自共享迁移修复和版本号。
- Windows 31 只在本机进行了 **30→31 原地覆盖与启动验证**，未做完整应用内自更新、真实片源在线播放验收。

## 构建环境注记

- 从 `c0a2ddc` 建立独立干净工作树构建；复用并校对先前正式构建缓存的 media-kit JAR、sqlite 原生库、libmpv/ANGLE 归档（哈希已对上），避开 GitHub 下载超时。构建完成后清理独立工作树，未将其中的本地签名/片源配置带入 Git。
