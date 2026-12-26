# 清影 Windows 桌面版（历史说明）

> 本文保留早期 Windows 安装说明。当前 Windows 构建和安装包流程以根目录 README 的“Windows 构建”章节及 `windows/release/build.ps1` 为准。

支持 Windows 10/11 x64。早期版本可解压完整文件夹后双击 `qingying.exe` 运行。当前发布使用 `windows/release/build.ps1` 生成 Inno Setup 安装程序，安装包说明以对应 GitHub Release 为准。

早期安装到当前用户目录并创建桌面图标的 `Install.ps1` 已不属于当前仓库发布流程。当前安装包由 Inno Setup 生成并按对应 Release 说明安装。

## 桌面功能

- 宽屏侧栏导航，播放页左右分栏；窄窗口自动切换紧凑布局。
- 原片源浏览、搜索、选集、换线、自动找源、收藏、观看记录、账号与互动。
- Windows 原生视频选择，media_kit 本地与在线播放，窗口全屏和置顶小窗。
- 键盘操作：空格播放/暂停，左右方向键跳转 10 秒，上下方向键调节音量，F 切换全屏，Esc 退出全屏。操作播放器后可使用这些快捷键。
- MP4 等直链、HLS 点播缓存与离线播放；请求头保留，AES-128 分片在缓存时解密为本地视频。缓存运行期间需保持应用开启，关闭后的未完成任务下次启动显示为暂停；继续任务会重新下载。
- 收藏与历史使用 Windows SQLite 数据库；账号会话使用当前 Windows 用户的 DPAPI 加密保存。不会保存输入密码。

## 边界

通过跨平台统一下载计划（`hlsPlan`）已支持 `EXT-X-BYTERANGE` 字节范围分片；不支持直播、DRM、`#EXT-X-MAP` 初始化分片、`#EXT-X-GAP` 分片、加密 fMP4 及独立音轨缓存。系统亮度请在 Windows 设置中调整。Android 前台下载服务、Keystore 和画中画均使用各自的平台实现。

初次 Windows 版本未使用 Windows 代码签名证书。Android 正式签名与密钥保持原样，不打包进入 Windows 发行文件。

## 源码构建

需 Flutter 及 Visual Studio C++ 桌面工具、Windows SDK。在工程中执行 `powershell -ExecutionPolicy Bypass -File verification/build-windows.ps1`。脚本读取本机 `.local/original-defines.json`，生成完整 Windows ZIP 并附带 VC++ 运行库及 SHA256；私密配置文件不进入 ZIP。

测试命令：`flutter analyze`、`flutter test`。Windows 集成验收使用 `flutter test integration_test/windows_test.dart -d windows --dart-define=WINDOWS_TEST_VIDEO=<素材目录>/test.mp4`；素材目录需同时包含点播 `index.m3u8` 与它引用的 `segment0.ts`、`segment1.ts`，验证真实解码及 AES-128 离线缓存。测试素材不随源码分发。
