# Android 1.1.0.37 与 Windows 1.1.0.32 发布记录（2026-12-22）

## 发布内容与提交

- 功能提交：`12d70e5`（播放恢复中心验收补齐与候选去重）；发布提交：`72d31ff211be60c6ef22214e3f3b70fe1514f3c0`（Android 36→37、Windows 31→32）。
- 本版包含播放恢复中心的共享状态机与界面、当前线路优先且相同受限地址不重复请求、候选事件/失败分类、取消/重试/继续搜索/手动选线/选集、线路偏好与健康冷却；同批包含 HLS 广告结构过滤增强和来源广告标记。
- 发布前对照：本地 `main` 与 `origin/main` 在发布提交上一致；原 `.gitignore`、`windows/.gitignore`、`windows/runner/desktop_bridge.cpp` 既有未提交改动保留原样，未进入提交或构建。

## GitHub Release

- Android：[`qingying-v1.1.0-37`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-v1.1.0-37)，Release id `491538821`，发布于 `2026-12-21T16:54:24Z`，非草稿、非预发布。两个资产：`qingying-1.1.0-37-release.apk`（108,306,229 字节，SHA-256 `11a5040bfb8fce7279b3022003d2b7944e768ffb22a1146e76686846d6948418`）、同名 `.sha256`（97 字节）。
- Windows：[`qingying-windows-v1.1.0-32`](https://github.com/shanhaiguanwu/qingying/releases/tag/qingying-windows-v1.1.0-32)，Release id `491539973`，发布于 `2026-12-21T16:54:40Z`，非草稿、非预发布，已为仓库 Latest。三个资产：`Qingying-1.1.0-windows-x64-setup.exe`（28,990,213 字节，SHA-256 `8b13a23e6b40210f3a307d30243d8b6fbb306526220463a1cea4bccb703d0564`）、`SHA256SUMS.txt`（104 字节）、`THIRD-PARTY-NOTICES.txt`（1,384 字节）。
- 两个 tag 均指向 `72d31ff211be60c6ef22214e3f3b70fe1514f3c0`。发布后 GitHub API 回读：五个资产 `state=uploaded`，size 与 sha256 digest 均与本地复算一致。

## 验收与构建验证

- 从 `72d31ff` 建立独立干净 worktree（仅复制本地签名/片源配置和已校验的第三方下载缓存）构建；未使用 `PUBLIC_BUILD=true` 或 `--split-per-abi`。
- 干净发布提交上：`flutter analyze lib test integration_test` 无问题；`flutter test` **270 项通过、2 项跳过**。首次完整运行有 2 个 Windows 临时目录文件锁偶发失败，单独重跑两项通过，随后全量复跑 270 项通过。
- Android 16/API 36 模拟器上，当前代码的恢复专项加相关回归共 **14 项通过**：同片搜索成功/重入映射、全失败停止并保留历史、真实 HTTP 403 换线、超时后刷新新媒体地址、媒体检查失败跳下一条、恢复中切集/退出/后台/切源，以及播放器控制回归。`ACCEPT_PROMPT visible_ms=1377`，小于 2 秒。日志见[检查记录目录](../docs/归档/检查记录/2026-12-22-播放恢复中心完整验收与双端发布/)。
- Android APK 经 `aapt2` 确认：`app.qingying.qingying`、versionName `1.1.0`、versionCode `37`、minSdk 24、targetSdk 36，包含 `arm64-v8a`、`armeabi-v7a`、`x86_64`。`apksigner` V2 签名通过，证书 SHA-256 为固定正式证书 `9281b4df94ee2c487613c47da74b135542a6a5abc8496ac593abf2e455bcbbbd`；`zipalign -c -P 16` 通过；现有的 `verify-full-release.py` 验证三个 ABI 的 `libapp.so` 均含本地 `original-defines` 参数、ZIP CRC 正常、签名配置与 APK 证书一致。
- 正式 APK 已在同一 Android 模拟器安装并冷启动：`dumpsys package` 返回 versionCode 37 / versionName 1.1.0，`topResumedActivity=app.qingying.qingying/.MainActivity`，进程存活且 logcat 无 `FATAL EXCEPTION`。启动截图显示真实混合片源首页（含“大师兄 · 多源补充”）。截图和日志位于检查记录目录。未在实体 Android 手机上安装。
- Windows 安装程序与 `qingying.exe` 的 ProductVersion 均为 `1.1.0+32`；两者均为 `NotSigned`（沿用 Windows 未代码签名发布）。安装程序内置 `SHA256SUMS.txt` 与之一致；`data/app.so` 含本地片源参数（2/2）。
- Windows 本机从 1.1.0.31 静默覆盖升级到 1.1.0.32：注册表 DisplayVersion 为 `1.1.0+32`，退出码 0，安装后的 `qingying.exe` 与构建产物 SHA-256 一致（`65a511f123f57866f4349cb5bb6e16d4b2d582a6ba048a876f5f81e213f09c2b`）；启动后主窗口标题「清影」且 Responding。升级前备份数据库；升级后 `user_version=4`、`integrity_check=ok`，收藏/历史/广告标记计数均保持 0（该用户库原本无业务记录）。未执行卸载，避免移除用户安装。

## 未验证与已知边界

- 验收文档第 10.1 节的 10 个必测场景已由自动化用例覆盖并通过，但“进入后台”场景是用 Flutter 生命周期事件模拟，不是实体手机切到后台的完整 OS 级录制；没有真实手机在线，未进行真机安装、真实源在线播放故障注入或长时间性能录制。
- 回归自动化覆盖：播放器控制、全屏/手势/倍速/线性切换、正常播完自动下一集、画中画、应用首页在线/离线缓存/HLS+AES、DLNA SSDP 发现与 SOAP。`app_test.dart` 两个用例单独运行均通过；同一文件连续运行时第二个用例曾因前一用例的应用状态导致点击未命中，单独重跑通过。
- 旧有账号互动集成用例 `social_test.dart` 与 `account_edges_test.dart` 在本轮临时模拟器的本地账号流程中未通过（停留在登录/注册校验步骤，返回文本与断言不匹配）；本轮未改动账号页代码，未将其计作恢复中心验收项通过，也未据此定位根因。
- `integration_test/windows_test.dart` 在提供预期测试视频与 HLS/AES 夹具后仍以“did not complete”提前结束，未取得全量通过记录；Windows 已另行完成正式安装包的升级、启动和原生 `data/app.so` 校验，但完整 Windows 自动化播放/键盘回归仍需人工或后续排查。
- 未做 Android 真机覆盖安装（无在线真机）或实体电视投屏；模拟器与本地虚拟 DLNA 设备结果不等同于实体设备。
