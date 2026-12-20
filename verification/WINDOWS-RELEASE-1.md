# Windows 1.0.0+1 验收记录

日期：2026-10-25。

## 交付

- Windows 10/11 x64 原生 Flutter 桌面程序，发行包：工程根目录上一级 `qingying-windows-1.0.0.zip`，约 34.1 MB。
- ZIP SHA256：`4635404a12d70b763000a736aed3db3bedd2225b04ac63b18a52b3f2eda863c2`。
- 本机安装：`%LOCALAPPDATA%\Programs\Qingying\qingying.exe`。
- 桌面快捷方式：`%USERPROFILE%\Desktop\清影.lnk`，目标、工作目录及图标均指向安装目录；已核对安装 EXE 与发行版 EXE 的 SHA256 一致。
- 打包包含 Flutter 引擎、libmpv、ANGLE、SQLite、VC++ 运行库和安装脚本。已检查 40 个 ZIP 条目，不含 JKS、签名配置、原片源配置文件或 `.local` 目录。

## 实现

- Windows 工程与原生平台桥：DPAPI 会话加密、原生文件选择、系统全屏及置顶小窗。
- 自适应侧栏；宽屏播放左侧视频、右侧选集与详情；窄窗口使用紧凑布局。
- 空格播放/暂停，方向键跳转及音量调整，F 全屏，Esc 退出全屏，鼠标移动唤出播放器控制。
- Windows SQLite 收藏与历史；原片源、账号、互动、云同步复用现有业务层。
- 桌面直链与 HLS 点播缓存。AES-128 下载时解密，支持显式 IV 和由媒体序号生成的隐式 IV；完成的本地列表不依赖远端密钥。
- 全屏进入小窗时先退出全屏页面并恢复窗口，避免遮住小窗恢复入口。

## 已完成验证

- `flutter analyze --no-pub`：无问题。
- 72 项单元与界面回归：通过；新增缓存用例覆盖直链请求头、持久化/删除、HLS 主列表、AES-128 隐式 IV 解密、拒绝直播、下载中断后恢复为暂停并重新下载。
- `integration_test/windows_test.dart -d windows`：2 项通过。MP4、HLS、AES-128 下载后均实际解码，进度超过 1 秒且有视频尺寸；另验证 SQLite、DPAPI 密文、侧栏、空格暂停、F 全屏、全屏转小窗及退出小窗。
- `verification/build-windows.ps1`：Windows release 编译成功，版本 `1.0.0+1`；读取现有本机原片源配置并打包。
- 安装版启动：窗口正常响应，真实原片源分类及海报正常加载。
- 安装版真实在线播放：点击“尚公主”，详情、线路与选集正常加载，出现实际视频画面；验收后返回主页。

## 范围与限制

桌面缓存运行时需保持应用开启；中断后继续会重新下载。暂不支持 DRM、字节范围 HLS、独立音轨或加密 fMP4。实体 DLNA 电视与真实账号写入操作未在此次 Windows 验收中重复测试。Windows 发行版未配置 Authenticode 证书。

本次不生成 Android APK，也未修改或更换 Android 正式签名与密钥。
