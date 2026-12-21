# 直连源超时/主机表修复（历史记录）

> 本文记录 1.1.0.30/1.1.0.26 发布前后的排查和候选源筛选。当时“尚未发版”是相对于该记录时间，当前版本和发布状态以根目录 README 为准。

> 这是 Android 1.1.0.30 / Windows 1.1.0.26 发布时的第一轮修复。同日稍后又在 `main` 追加了 4 个低延迟源（尚未发版），见文末「同日后续」与 [DIRECT-CATALOG-CANDIDATES.md](DIRECT-CATALOG-CANDIDATES.md)。

## 已改（1+3）

- **1 清理失效主机**：本轮 `resourceSites` 只保留实测可用的 `lzzyapi.com`（量子资源）与 `apibfzy.com`（暴风资源），发布时界面「管理资源站」「片源测速」随 `resourceSites` 只剩这两家。移除量子备用 `cj.lziapi.com`、暴风备用 `bfzyapi.com` 两个全 TCP 超时地址，并移除西瓜资源（主站证书过期/跳反诈页，备用 NXDOMAIN）；旧配置里的 `xiguam3u8` 会被导入的有效站点过滤掉。
- **3 超时与退避**：`DirectCatalog` 的 Dio `connectTimeout` 4→2 秒、`receiveTimeout` 5→12 秒，新增 `sendTimeout` 2 秒；`_collect` 总 deadline 7→12 秒。`_load` 的各 host 从顺序等待改为并发 `_tryProvider`、谁先成功用谁；`_tryProvider` 抛 `TypeError`/`Exception` 改走 `_markFailed`：失败退避 5/10/20/40 秒递增（原一次 45 秒硬锁），成功清空失败计数。`_collect` 的 grace 从只对首页扩到全部查询：有任意站点先返回后，首页等 1.2 秒、搜索/分类等 1.5 秒即汇总返回（仍受 12 秒总 deadline 约束）。
- **2 新域名尝试**：公开 MacCMS 列表/帮助页抽样 14 个候选，只有 `api.guangsuapi.com`（光速 gsm3u8）、`api.wujinapi.com`（无尽 wjm3u8）、`360zy.com`（360zy）可返回 `code:1` JSON；三次 ac=list：光速 1.07–2.65s，无尽 0.71–3.26s，360 2/3 成功 1 次 2s timeout；detail：光速 12.1s/157,801B、无尽 1.53s/131,044B、360 4.54s/90,463B。**未写入默认 resourceSites**：稳定性不及现主站、且不属于原三站。只留在本记录供后续选项。
- 测试：`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过（新增“直连资源站只保留实测可用的主机”）；direct_catalog_test 10 项通过；改过受影响测试的旧站点断言。`dart format` 通过。
- 未在真机复测网络（ADB 设备不在线），网络数据来自本轮本机 curl。

## 同日后续：追加四个低延迟源（30/26 发布后，main，未发版）

发布 1.1.0.30 / 1.1.0.26 之后，又从公开 LibreTV 点播源（81 条）和 MacCMS 列表中做了一轮筛选：`ac=list` 81 个候选里 42 个返回 `code:1`，这 42 个各测 4 次 `ac=list` 全部成功；对详情 `ac=detail&pg=1` 做 3 轮后，对领先候选再测 5 轮。最终把前 4 名加入 `resourceSites`，默认直连从 2 站增加到 6 站。

| 资源站 | code | 主入口（实测时） | 5 轮成功 | 中位 | 详情大小 |
| --- | --- | --- | ---: | ---: | ---: |
| 金鹰资源 | `jinyingm3u8` | `http://jyzyapi.com/provide/vod/from/jinyingm3u8` | 5/5 | 0.16s | 98,622 B |
| 森林资源 | `slm3u8` | `http://slapibf.com/api.php/provide/vod` | 5/5 | 0.50s | 39,735 B |
| 最大资源 | `zuidam3u8` | `http://zuidazy.me/api.php/provide/vod/` | 5/5 | 0.57s | 70,514 B |
| 闪电资源 | `sdm3u8` | `http://sdzyapi.com/api.php/provide/vod` | 5/5 | 0.82s | 68,995 B |
| 量子资源（原有） | `lzm3u8` | `https://lzzyapi.com/api.php/provide/vod/` | 5/5 | 1.38s | 188,964 B |
| 暴风资源（原有） | `bfzym3u8` | `https://apibfzy.com/api.php/provide/vod/` | 5/5 | 1.21s | 229,249 B |

- 速播、光速、无尽也 5/5 通过（中位 1.08–1.14s）；光速、无尽本轮 5 轮的中位数优于第一轮抽样时，但仍慢于新增的 4 家，因此未写入默认 `resourceSites`。
- 每个新站同时配置 HTTP 主入口与 HTTPS 备用地址；`ResourceSite.hosts` 现在既可是主机名也可是完整 API 地址，由 `_siteEndpoint` 补全或规整末尾 `/`，不会把 `http://.../from/...` 再拼成 `https://`。
- 抽检 4 个新增源的第一条 m3u8 均返回 HTTP 200 且以 `#EXTM3U` 开头；`vod_play_from` 与所选 code 一致。
- `flutter analyze` 无问题；`flutter test` 220 项通过、2 项跳过（新增“新候选的完整 HTTP 入口不会被再拼成 https 地址”，`session_test` 适配 6 站管理页；旧用例默认用 `_newSiteCodes` 屏蔽新增候选以隔离原断言）。
- 未重新发版，未做真机复测；数据来自 2026-12-20 22:25–22:40 左右本机 Python requests 实测。完整方法与原始数据见 [DIRECT-CATALOG-CANDIDATES.md](DIRECT-CATALOG-CANDIDATES.md) 与 [检查记录](../docs/归档/检查记录/2026-12-20-直连源低延迟候选/README.md)。
- 提交：`93fe4e3 feat: 加入四个低延迟直连源`（已推送）。
