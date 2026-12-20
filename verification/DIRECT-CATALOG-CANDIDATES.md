# 直连源低延迟候选筛选（2026-12-20）

## 数据与候选

- 来源：公开 LibreTV 点播源 gist（81 条）＋ MacCMS 公开资源站表；不是官方承诺，地址会变。
- 第一轮 `ac=list` 81 个候选里 42 个返回 `code:1` 与 20 条 `list`；42 个再各测 4 次均成功。
- 详情页（app 实际 `ac=detail&pg=1`）对 37 个候选做 3 轮；对 top 再 5 轮。全程 2026-12-20 22:25–22:40 左右本机网络，结果只代表当时线路。

## 5 轮详情对比（中位，成功轮/5）

| 候选 | 端点（测试时） | 成功 | 中位 | 详情大小 |
| --- | --- | ---: | ---: | ---: |
| 金鹰资源 | `http://jyzyapi.com/provide/vod/from/jinyingm3u8` | 5/5 | 0.16s | 98,622 B |
| 森林资源 | `http://slapibf.com/api.php/provide/vod` | 5/5 | 0.50s | 39,735 B |
| 最大资源 | `http://zuidazy.me/api.php/provide/vod/` | 5/5 | 0.57s | 70,514 B |
| 闪电资源 | `http://sdzyapi.com/api.php/provide/vod` | 5/5 | 0.82s | 68,995 B |
| 速播资源 | `https://subocj.com/api.php/provide/vod` | 5/5 | 1.09s | 142,366 B |
| 无尽 | `https://api.wujinapi.com/api.php/provide/vod/` | 5/5 | 1.08s | 131,044 B |
| 光速资源 | `https://api.guangsuapi.com/api.php/provide/vod` | 5/5 | 1.14s | 157,801 B |
| 当前量子 | `https://lzzyapi.com/api.php/provide/vod/` | 5/5 | 1.38s | 188,964 B |
| 当前暴风 | `https://apibfzy.com/api.php/provide/vod/` | 5/5 | 1.21s | 229,249 B |

## 加入方式与验证

- 仅加入前 4 名：`金鹰资源`（code `jinyingm3u8`）、`森林资源`（`slm3u8`）、`闪电资源`（`sdm3u8`）、`最大资源`（`zuidam3u8`）。每个站放 HTTP 主入口和 HTTPS 备用入口，走现有 host 并发、首个成功返回。
- `ResourceSite.hosts` 现在既可是主机名（补 `https://<host>/api.php/provide/vod/`）也可是完整 API URL（不再二次拼协议）；新候选完整入口均为 URL。`DirectCatalog` 用 `_siteEndpoint` 规整末尾斜杠。
- 抽检 4 个候选第一条 m3u8 均 HTTP 200 且以 `#EXTM3U` 开头；`vod_play_from` 与所选 code 一致。
- `flutter analyze` 无问题；`flutter test` 220 项通过、2 项跳过（新增“新候选的完整 HTTP 入口不会被再拼成 https 地址”测试，session 测试适配 6 站管理页）。旧测试默认用 `_newSiteCodes` 屏蔽新增候选以保持原断言隔离。
- 未在真机复测；未重新发版。

原始数据（81 条首轮、42 条 4 次列表、32 行详情、37 行 3 轮详情）与更完整的字段说明见 [检查记录](../docs/归档/检查记录/2026-12-20-直连源低延迟候选/README.md)。
