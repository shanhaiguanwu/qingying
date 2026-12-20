# 2026-12-20 直连源低延迟候选筛选实测

- 时间：2026-12-20 22:27–22:29（列表筛选、详情 3 轮）；随后对前列候选补测 5 轮（约 22:30–22:35，结果见下表与 [DIRECT-CATALOG-CANDIDATES.md](../../../../verification/DIRECT-CATALOG-CANDIDATES.md)）。
- 环境：Windows 本机网络，Python `requests`，UA `curl/8.23.0`；与 app 的 `Dio` 请求路径相同（`ac=list` / `ac=detail&pg=1`），但不是真机 app 内置网络栈实测。
- 候选来源：公开 LibreTV 点播源 gist（81 条）与 MacCMS 公开资源站表（后者 14 条抽样的结果在 [DIRECT-CATALOG-FIX.md](../../../../verification/DIRECT-CATALOG-FIX.md)）。

## 方法

1. 81 个候选各请求 `ac=list`（connect 2s / read 5s），成功条件：HTTP 200 且 `code` 为 `1`/`200` 且 `list` 非空。42 个通过。
2. 这 42 个各重复 4 次 `ac=list`，统计成功次数与中位耗时。
3. 对其中的前列候选（另加当前量子、暴风 2 个现用源）请求 `ac=detail&pg=1`，每源 3 轮；再把领先候选补测 5 轮，取成功轮中位数。详情超时 connect 2s / read 10–12s。
4. 抽检前 4 名候选的第一条 m3u8：均 HTTP 200 且首字节以 `#EXTM3U` 开头。

## 5 轮详情实测（入选 4 个 + 现用 2 个）

| 候选 | 端点（测试时） | 成功 | 中位 | 详情大小 |
| --- | --- | ---: | ---: | ---: |
| 金鹰资源 | `http://jyzyapi.com/provide/vod/from/jinyingm3u8` | 5/5 | 0.16s | 98,622 B |
| 森林资源 | `http://slapibf.com/api.php/provide/vod` | 5/5 | 0.50s | 39,735 B |
| 最大资源 | `http://zuidazy.me/api.php/provide/vod/` | 5/5 | 0.57s | 70,514 B |
| 闪电资源 | `http://sdzyapi.com/api.php/provide/vod` | 5/5 | 0.82s | 68,995 B |
| 量子资源（现用） | `https://lzzyapi.com/api.php/provide/vod/` | 5/5 | 1.38s | 188,964 B |
| 暴风资源（现用） | `https://apibfzy.com/api.php/provide/vod/` | 5/5 | 1.21s | 229,249 B |

其他进入 5 轮对比且 5/5 的候选：速播 1.09s、无尽 1.08s、光速 1.14s；均慢于前 4 名，未加入。

## 3 轮详情对比（前三名示例，原始数据见 detail-repeat）

- 金鹰 3/3 中位 0.16s；森林 3/3 0.53s；闪电 3/3 0.76s；最大 3/3 0.76s。
- 37 行详情对比（30 个前列候选 + 当前 2 源 + 5 个 HTTPS 变体）全部 3/3 成功。

## 原始数据文件

| 文件 | 内容 |
| --- | --- |
| [qy-source-screen.json](qy-source-screen.json) | 81 个候选首轮 `ac=list`：status、耗时、list 条数、是否通过 |
| [qy-source-repeat.json](qy-source-repeat.json) | 42 个通过候选各 4 次 `ac=list`：成功次数、中位耗时 |
| [qy-source-detail.json](qy-source-detail.json) | 32 行详情请求：status、耗时、响应字节数、list 条数、code、play_from、URL |
| [qy-source-detail-repeat.json](qy-source-detail-repeat.json) | 37 行详情 3 轮：成功次数、中位、名称、URL、play_from、逐轮结果 |

## 结论与限制

- 仅加入前 4 名：金鹰（`jinyingm3u8`）、森林（`slm3u8`）、闪电（`sdm3u8`）、最大（`zuidam3u8`）。量子、暴风不变，默认直连共 6 站。
- `flutter analyze` 无问题；`flutter test` 220 项通过、2 项跳过；未真机复测、未发版。
- 公开片源地址与延迟会变化，本机线路数据仅代表 2026-12-20 22:25–22:40 左右。
