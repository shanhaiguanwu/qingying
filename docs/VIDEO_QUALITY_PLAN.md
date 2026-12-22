# HLS 清晰度与播放器画质档位规划

## 1. 目标

为点播视频增加两类相互独立的设置：

- HLS 清晰度选择，决定播放器实际请求的源视频变体，例如自动、1080p、720p 和 480p。
- mpv 渲染画质档位，决定解码后的视频如何缩放到播放器窗口。

首版继续使用现有的 `media_kit`、`media_kit_video` 和 libmpv。基础档位使用 mpv 内置缩放，另外设计 `锐化增强` 和 `FSR 放大` 两个实验性 shader 档位。Anime4K、Real-ESRGAN 和新的原生渲染后端仍不接入。

清晰度选择解决源视频码率和分辨率问题。渲染档位只处理缩放、下采样和放大过程。原始视频没有包含的细节仍受源文件质量限制。

## 2. 范围

### 纳入范围

- 普通点播 HLS 主清单中的多个视频变体。
- `BANDWIDTH`、`AVERAGE-BANDWIDTH` 和 `RESOLUTION` 的展示与排序。
- 播放中切换 HLS 变体，并尽量保留当前播放位置。
- `标准`、`高清`、`锐化增强` 和 `FSR 放大` 四个 mpv 渲染档位。
- 普通播放页和全屏播放器使用同一组设置与状态。
- Android 真机和 Windows 播放路径。
- 无法切换时保留当前可播放线路，并向用户显示失败提示。

### 暂不纳入范围

- 直播 HLS、自适应直播策略重写和手动锁定直播码率。
- DRM、SAMPLE-AES、加密 fMP4 和当前版本未支持的 HLS 结构。
- Anime4K、FSRCNNX、Real-ESRGAN、RIFE 或其他未列入本轮的 AI 超分与插帧。
- 下载任务单独选择清晰度。
- DLNA 电视端的画质处理。
- 按影片或片源长期记忆清晰度偏好。

## 3. 当前实现基础

- `HlsManifestParser` 已解析 `BANDWIDTH`、`AVERAGE-BANDWIDTH`、`RESOLUTION`、编码信息和相对 URL。
- `MediaProbe` 当前对 HLS 主清单选择最高带宽变体，用于分片探测和下载计划。
- 播放时 `_open` 仍把原始媒体 URL 交给 media_kit，播放器可以继续使用主清单的自动选择能力。
- `MoviePage` 使用一个 `Player` 和一个 `VideoController`，播放页和全屏页共享同一个视频输出。
- `VideoOutput.configuration()` 在 Android 模拟器上使用 `mediacodec_embed` 和 `mediacodec`，其他平台使用 media_kit 默认输出。
- `Player` 初始化时设置了 64 MB 缓冲区，当前项目没有显式暴露 mpv 缩放档位。

重点文件见：

- `lib/data/hls_manifest.dart`
- `lib/data/media_probe.dart`
- `lib/ui/movie_page.dart`
- `lib/ui/player_controls.dart`
- `lib/platform/video_output.dart`
- `lib/app_state.dart`

## 4. 用户体验

### 4.1 清晰度入口

在播放页的播放设置和全屏播放器控制栏提供“清晰度”入口。入口只在当前媒体识别出多个可播放 HLS 变体时显示。

选项顺序如下：

1. 自动
2. 按分辨率从高到低排列的变体
3. 没有分辨率字段时按带宽从高到低排列

推荐显示格式如下：

- `自动`
- `1080p · 5.8 Mbps`
- `720p · 2.4 Mbps`
- `480p · 900 Kbps`

相同分辨率的多个变体只显示一项，优先保留平均带宽较高的变体，再比较峰值带宽。无法解析分辨率时显示带宽，无法解析带宽时显示“未知清晰度”。

### 4.2 切换行为

用户选择新的 HLS 变体后：

1. 记录当前播放位置、播放状态、影片、线路和集数。
2. 取消正在进行的自动恢复任务。
3. 对选中的变体执行现有的媒体探测和广告过滤流程。
4. 播放新地址并恢复到原位置。
5. 新媒体连续推进至少约 500 毫秒后，才把新变体标记为当前选择。
6. 新变体失败时恢复原播放状态，保留原线路和原清晰度。

切换清晰度期间显示短暂的“正在切换清晰度”状态。用户不能在同一时间发起第二次清晰度切换。

`自动` 保留主清单 URL，让 mpv 继续负责主清单的变体选择。手动选项使用对应的子清单 URL。切换集数、线路或自动恢复成功后，清晰度选择回到自动，避免把旧清单的子 URL 带到新的媒体。

### 4.3 渲染画质入口

在同一个播放设置面板中提供“画质”入口，首版包含：

- `标准`
- `高清`
- `锐化增强（实验）`
- `FSR 放大（实验）`

“画质”表示播放器的渲染处理，不代表源视频的清晰度。当前档位应显示在入口旁边，便于用户确认设置是否生效。

默认使用“标准”，实验档位不自动启用。用户选择的渲染档位保存为全局偏好，清晰度选择首版只在当前播放页生效。实验档位不可用时，菜单显示原因并保留上一个可用档位。

## 5. 建议的数据模型

建议新增 `lib/platform/video_quality.dart` 或 `lib/data/video_quality.dart`，集中保存清晰度和渲染档位模型。

```dart
enum HlsQualityMode { automatic, fixed }

enum VideoRenderProfile {
  standard,
  highQuality,
  sharpenEnhanced,
  fsrUpscale,
}

class HlsQualityOption {
  final Uri uri;
  final int? width;
  final int? height;
  final int bandwidth;
  final int? averageBandwidth;
  final String? codecs;
  final bool hasIndependentAudio;
}
```

建议为每个渲染档位增加不可变的 shader 描述，包括资源文件名、平台门槛、是否需要真实 GPU 输出和第三方许可标识。运行时状态只保存档位枚举和实际生效状态，不把绝对 shader 路径写入用户设置。

`HlsQualityOption` 不应直接使用字符串作为 UI 身份。建议使用规范化后的 URI 加分辨率和带宽生成稳定 key，避免相同变体因 URL 写法不同而重复显示。

`CheckedEpisode` 或等价的媒体探测结果需要携带当前主清单的质量目录。当前 `HlsDownloadPlan.selectedVariant` 只代表下载探测时选中的最高带宽变体，不能直接作为播放器的完整清晰度目录。

建议把以下状态放在 `MoviePage` 的播放会话状态中：

- `List<HlsQualityOption> qualityOptions`
- `HlsQualityMode qualityMode`
- `HlsQualityOption? selectedQuality`
- `VideoRenderProfile renderProfile`
- 当前媒体是否来自主清单

首版不把 HLS 子清单 URL 写入观看历史，也不改变 `WatchEntry` 的结构。

## 6. HLS 探测和播放接入

### 6.1 探测结果

`MediaProbe` 需要在识别主清单时保留完整变体列表，同时继续执行当前的：

- URL 重定向处理
- 主清单和子清单解析
- 首段与中段分片探测
- 广告过滤判断
- `HlsDownloadPlan` 生成

建议将 `_playlist` 当前的多值返回结果改为内部不可变结果对象，避免继续增加位置敏感的 tuple 字段。外部 `MediaProbe.check` 和 `MediaProbe.prepare` 的调用方式保持不变。

### 6.2 有独立音轨或字幕组的主清单

当主清单包含独立 `#EXT-X-MEDIA` 音轨或字幕组时，首版只提供“自动”。这样可以继续让 mpv 从主清单维护视频、音频和字幕的关联，避免手动跳到子清单后丢失独立音轨。

当主清单没有独立音轨和字幕组时，才提供手动变体选择。现有 `HlsMasterPlaylist.hasMediaRenditions` 和 `HlsVariant.audioGroup`、`subtitlesGroup` 可以用于这个判断。

### 6.3 广告过滤

手动变体仍然必须经过 `MediaProbe.prepare`。如果该变体生成了 `CleanPlaylist`，继续使用现有的 `PlaylistServer`，不要绕过广告过滤路径。

切换成功后再关闭旧的 `PlaylistServer`。切换失败时继续使用旧的 server 和旧 URL，避免出现播放器已经停止但页面状态仍显示旧清晰度的情况。

### 6.4 恢复和失败处理

清晰度切换属于用户主动播放操作，行为应与切换线路和切换集数一致：

- 取消活动中的播放恢复任务。
- 递增播放 epoch 或使用同等的会话标识。
- 所有探测、播放确认和 UI 回调提交前验证媒体身份仍然匹配。
- 失败时不触发自动换线路，除非原有 `_open` 逻辑已经判定当前线路整体不可播放。

## 7. mpv 渲染档位

### 7.1 标准档位

标准档位保持当前项目的兼容优先行为，建议明确设置：

- `scale=bilinear`
- `cscale=bilinear`
- `dscale=bilinear`
- `correct-downscaling=no`
- `sigmoid-upscaling=no`

### 7.2 高清档位

高清档位先使用 mpv 内置缩放，不引入 shader 文件：

- `scale=spline36`
- `cscale=spline36`
- `dscale=mitchell`
- `correct-downscaling=yes`
- `sigmoid-upscaling=yes`

首版不启用 `deband`、自定义 GLSL shader、插帧和强制 Vulkan。它们会增加设备差异和功耗，后续需要独立实验。

### 7.3 锐化增强实验档位

`锐化增强` 使用 `CAS-scaled.glsl`，用于源分辨率接近输出窗口、画面轻微发糊或需要有限放大的场景。它负责自己的缩放和锐化处理，不与 `高清` 档位的高质量内置放大叠加，避免重复放大和过度锐化。

该档位首先面向 Windows 和 Android 真机。Android 模拟器的 `mediacodec_embed` 路径不启用它。Android 真机需要在实际 OpenGL ES 能力和硬解互操作路径上验证后才能显示为可用。

### 7.4 FSR 放大实验档位

`FSR 放大` 使用 FSR mpv GLSL shader。它包含空间放大和 RCAS 锐化，面向普通真人影视和低于窗口分辨率的片源。它负责自己的放大处理，不与 `高清` 档位叠加，也不与 `锐化增强` 同时启用。

Windows 作为首批 FSR 验收平台。Android 真机保留实验入口，但只有通过 shader 编译、首帧和连续播放检查的设备才标记为可用。Android 模拟器不启用 FSR。

### 7.5 Shader 资源和运行时接入

Flutter asset 不能直接作为 mpv shader 路径。应用启动或首次选择实验档位时，需要把 shader asset 复制到应用可读目录，例如应用支持目录下的 `shaders/`，并复用已存在且哈希匹配的文件。

当前 media_kit 版本导出了 `NativePlayer`。接入层应在 `player.platform` 为 `NativePlayer` 时调用 mpv 命令，逐个追加绝对路径：

```dart
await native.command([
  'change-list',
  'glsl-shaders',
  'append',
  shaderPath,
]);
```

切换档位前先清除上一个实验 shader，再设置新的内置 mpv 参数和 shader。逐个追加路径，避免在 Dart 层拼接平台相关的路径列表分隔符。WebPlayer、Android 模拟器兼容输出和无法取得 `NativePlayer` 的环境直接回退到内置档位。

shader 资源必须保留原始许可头，并在项目第三方许可清单中记录 AMD FSR 和 CAS 的许可信息。资源文件名、版本、来源 URL 和 SHA-256 需要写入项目维护记录。

### 7.6 应用时机和失败回退

渲染档位需要在 `VideoController` 创建完成后、第一次 `player.open` 前应用。运行中切换档位时不重新请求媒体，也不重置观看进度。切换 shader 时可以短暂暂停渲染，成功加载后继续播放。

设置失败、shader 编译失败、首帧未出现或连续播放确认失败时，清除实验 shader，恢复上一个可用档位，并显示“当前设备不支持该实验画质”。画质失败不能触发换线路和播放恢复。

Android 模拟器的 `mediacodec_embed` 路径不强制应用任何实验 shader。高清内置档位、锐化增强和 FSR 的首批实际渲染验收平台分别是 Android 真机和 Windows。

## 8. 界面改动范围

### 播放页

- 在现有播放设置菜单增加“清晰度”和“画质”。
- 清晰度没有多个变体时隐藏或置灰，并说明当前片源只有一个清晰度。
- 切换中禁止重复点击和线路切换。
- 切换失败显示短消息，原播放继续保持。

### 全屏播放器

- `PlayerControls` 增加清晰度和画质入口回调。
- 全屏和普通播放页复用 `MoviePage` 的切换方法。
- 控件栏只显示当前档位摘要，详细选项使用底部弹层或菜单。
- 播放锁定状态下隐藏或禁用这两个入口。

### 画中画与投屏

- 画中画继续使用当前播放器的渲染状态，不额外创建播放器。
- 投屏使用当前 `openedUrl`。手动选择清晰度后，投屏会使用当前已选择的媒体 URL。
- DLNA 设备自身的清晰度能力不在首版控制范围内。

## 9. 代码改动范围

### 第一阶段，模型和探测

- 新增 HLS 清晰度目录和渲染档位模型。
- 扩展媒体探测结果，保留主清单的完整变体列表。
- 增加变体规范化、去重、排序和标签格式化逻辑。
- 保持当前下载计划的最高带宽选择行为不变。

### 第二阶段，播放器接入

- 在 `MoviePage` 中增加播放会话质量状态。
- 让 `_open` 支持主清单 URL、手动子清单 URL 和切换时的续播位置。
- 接入切换期间的取消、epoch 校验、旧 server 延迟释放和失败回滚。
- 增加 mpv 标准、高清、锐化增强和 FSR 放大档位的应用逻辑。
- 新增 shader asset 复制、哈希校验、NativePlayer 命令接入、清理和失败回退逻辑。
- 在 `AppState` 或独立设置类中保存全局渲染档位。

### 第三阶段，界面和测试

- 修改 `PlayerControls` 和播放页设置面板。
- 增加切换状态、当前档位标签和失败提示。
- 增加单元、Widget 和集成测试。

预计重点文件：

- `lib/data/hls_manifest.dart`
- `lib/data/media_probe.dart`
- `lib/platform/video_quality.dart`
- `lib/platform/video_shader_store.dart`
- `lib/ui/movie_page.dart`
- `lib/ui/player_controls.dart`
- `lib/app_state.dart`
- `test/hls_manifest_test.dart`
- `test/media_probe_test.dart`
- `test/player_controls_test.dart`

## 10. 测试计划

### 单元测试

- 解析带 `RESOLUTION` 和不带 `RESOLUTION` 的主清单。
- 变体相对 URL 在重定向后的主清单地址下正确解析。
- 相同分辨率变体按平均带宽和峰值带宽去重。
- 变体排序从高到低稳定且不会丢失自动选项。
- 含独立音轨或字幕组的主清单只提供自动选项。
- 无效带宽、无效分辨率和缺少子 URL 时仍能生成安全标签。
- 清晰度选择不会改变下载计划的最高带宽行为。
- 清晰度切换失败时保留旧媒体、旧 server、旧位置和旧选择。
- 画质档位映射到预期 mpv 属性。
- shader 文件复制到应用可读目录并保持哈希稳定。
- `NativePlayer.command` 逐个追加和清除 shader 的命令序列正确。
- 锐化增强和 FSR 放大不会与彼此或高清档位叠加。
- shader 加载失败时恢复上一个可用档位。

### Widget 测试

- 多清晰度媒体显示清晰度入口和完整选项。
- 单清晰度媒体不显示误导性的可选菜单。
- 全屏和普通播放页显示同一当前清晰度和画质档位。
- 切换过程中禁用重复操作。
- 切换失败后仍能点击播放、拖动进度和切换线路。
- 播放锁定时两个入口不可用。

### 集成测试

- 本机 HLS 主清单包含 1080p、720p 和 480p 三个变体，默认自动播放成功。
- 运行中从自动切到 720p，播放位置误差不超过 1 秒。
- 从低清晰度切回高清晰度，视频尺寸和播放状态恢复正常。
- 选中的子清单返回 403 时，原清晰度继续播放并显示错误提示。
- 含独立音轨的主清单不会因手动切换丢失音轨。
- Android 真机的标准、高清和锐化增强档位均能播放 MP4、普通 HLS 和 AES-128 HLS。FSR 以通过设备能力检查为准。
- Android 模拟器继续走现有兼容输出，不因高清档位导致 EGL 错误。
- Windows 播放 MP4、HLS 和全屏视频时四个档位均能稳定输出，实验档位需要保存 shader 编译和连续播放证据。
- 切换清晰度、切换集数、切换线路和播放恢复并发发生时，迟到结果不能覆盖新状态。

## 11. 验收标准

- 多清晰度 HLS 播放时，用户能看到自动和可用的手动清晰度选项。
- 手动切换后实际请求地址对应选中的 HLS 子清单，播放位置基本保持。
- 选中的变体不可用时，原播放不会被清空，也不会错误触发换线。
- 高清档位使用 mpv 内置高质量缩放，锐化增强使用 CAS-scaled，FSR 放大使用 FSR shader，不引入 Anime4K 或 Real-ESRGAN。
- 实验 shader 资源有明确来源、版本、SHA-256 和许可记录。
- 实验档位失败时自动回退到上一个可用档位，不影响媒体 URL、线路和恢复逻辑。
- 高清档位切换不改变源 URL、集数、线路、广告过滤和观看历史身份。
- 普通播放、全屏、画中画和投屏不会出现状态不一致。
- 默认标准档位不引入已验收场景的卡顿、黑屏、首帧超时或恢复回归。
- `flutter analyze`、相关单元测试、Widget 测试和 Android/Windows 播放集成测试通过。

## 12. 实施顺序

1. 先完成质量模型、主清单变体目录和纯 Dart 测试。
2. 再接入播放页的手动子清单切换，完成位置保持和失败回滚。
3. 接入 mpv 标准与高清档位，先提供代码级开关和日志。
4. 接入 shader 资源管理、锐化增强和 FSR 放大，先在 Windows 验证，再扩展到 Android 真机。
5. 加入普通播放页和全屏入口，补齐状态同步。
6. 在 Android 真机和 Windows 完成 A/B 验收后，再决定实验档位的可见范围和默认策略。

## 13. 参考

- [media-kit](https://github.com/media-kit/media-kit)：当前项目使用的 Flutter/Dart 播放器封装和 libmpv 集成。
- [mpv 视频输出与 GPU 缩放说明](https://github.com/mpv-player/mpv/blob/master/DOCS/man/vo.rst)：GPU 输出、缩放、色彩处理和硬件解码相关选项。
- [mpv 播放器选项文档](https://github.com/mpv-player/mpv/blob/master/DOCS/man/options.rst)：`scale`、`dscale`、`correct-downscaling` 和 `sigmoid-upscaling` 等选项的定义。
- [AMD CAS mpv 移植](https://gist.github.com/agyild/bbb4e58298b2f86aa24da3032a0d2ee6)：`CAS-scaled.glsl` 实验 shader 来源。
- [AMD FSR mpv 移植](https://gist.github.com/agyild/82219c545228d70c5604f865ce0b0ce5)：FSR 与 RCAS 实验 shader 来源。
