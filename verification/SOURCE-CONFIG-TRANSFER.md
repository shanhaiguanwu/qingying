# 片源配置导出 / 导入（2026-12-20）

入口：我的 → 片源 → 导出 / 导入片源配置。

## 格式

导出的 JSON 带格式标识与版本号，便于将来校验和升级：

```
{
  "format": "qingying-source-config",
  "version": 1,
  "source": { "name": "我的片源", "endpoint": "https://…/api.php/provide/vod/", "kind": "maccms", "headers": {} },
  "disabledSites": ["xiguam3u8"],
  "usePrimary": true,
  "autoUpdateSource": true
}
```

- `source` 是当前选中的片源（名称、接口地址、类型、请求头）。
- `disabledSites` 是被停用的资源站代码，`usePrimary` 是大师兄优先开关，`autoUpdateSource` 是片源失效时自动更新开关。
- 不包含账号会话、收藏、观看历史和播放设置。
- 请求头可能含认证信息，导出内容只应分享给可信的人。

## 行为

- 导出：打开对话框，点「复制导出内容」把上述 JSON 写进剪贴板；提示「片源配置已复制到剪贴板」。
- 导入：粘贴 JSON（或点「从剪贴板粘贴」）后点「导入并保存」。解析并校验后恢复当前片源、停用资源站和两个开关；错误时在对话框内显示中文提示，不改变当前状态。
- 校验：`format` 必须是 `qingying-source-config`，`version` 必须是 1；`source.endpoint` 需为完整 HTTP(S) 地址；只接受 `maccms` / `direct` / `original` 类型；请求头必须为字符串键值。

## 验证

- `flutter analyze`：无问题。
- `flutter test`：211 项通过、2 项跳过；新增 `test/source_config_transfer_test.dart` 5 项，覆盖配置 JSON 往返、错误输入、AppState 导入恢复，以及设置页的复制导出和导入流程。
- 未做真机或模拟器的剪贴板实测。
