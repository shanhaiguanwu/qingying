# 2026-12-20 除「大师兄」外直连源连接/延迟排查（REA）

对象：`qingying-1.1.0-29-release.apk`（SHA-256 `52bd47f8…514c9`）。
REA：`inspect_artifact` 对 APK 做容器清点（evidence `ev_be99109b…404ad8`，parent `ev_d54171c1…d7643`），`extract_artifact` 取出 `lib/arm64-v8a/libapp.so`（`ev_3afb5470…47070fd`，sha256 `48538198…3e4b`）；直接字节检索确认其中编入 `lzzyapi.com`、`cj.lziapi.com`、`apibfzy.com`、`bfzyapi.com`、`caiji.xgzyapi.com`、`beiyong.xiguazyapi.com`、`api.php/provide/vod/`，说明线上包就是 `lib/data/direct_catalog.dart:22-29` 的这份主机表。REA 的 Windows PTY `capture_process_scenario` 在 Windows host 上报 `capability_unavailable`，所以网络实测用本机 curl 完成（下）。

## 实测（2026-12-20 21:50–22:00，本机网络）

DNS 解析：

- `lzzyapi.com` → 104.21.74.77、172.67.200.116（Cloudflare）
- `cj.lziapi.com` → 104.244.43.128
- `apibfzy.com` → 104.21.28.68、172.67.144.153（Cloudflare）
- `bfzyapi.com` → 199.16.156.75
- `caiji.xgzyapi.com` → 106.74.25.198
- `beiyong.xiguazyapi.com` → 无此域名（NXDOMAIN）

`https://<host>/api.php/provide/vod/?ac=list`（小响应，5 次）与 `?ac=detail&pg=1`（首屏浏览实际调用）的 curl 观测：

- **lzzyapi.com（量子主站）**：ac=list 5 次均 200，总 0.89–0.93 秒（13,055 B）；detail 3 次 200，1.17–1.80 秒（94,205 B）。但早先多次出现总 6.1 秒才首字节、18 秒 0 字节、单独指定 104.21.74.77 时 3 次中 1 次 4 秒 connect timeout；指定 172.67.200.116 时 3 次 0.88–0.93 秒。**同一域名不同 Cloudflare 地址、不同时刻忽快忽慢。**
- **apibfzy.com（暴风主站）**：ac=list 5 次：2.09 秒、3.41 秒 200；另 1 次 7 秒只收到 11,181 B 被截、2 次 4 秒 connection timeout。detail 3 次全部 7 秒截断（67,671 B 或 0 B）或 connect timeout。**详情页几乎必超时，列表也 2/5 失败。**
- **cj.lziapi.com（量子备用）**：3 种 query 共 9 次全部 4 秒 TCP connection timeout（0 字节，连接都未建立）。
- **bfzyapi.com（暴风备用）**：3 种 query 共 9 次全部 4 秒 TCP connection timeout。
- **caiji.xgzyapi.com（西瓜主站）**：TLS 验证失败——证书 subject 是 `fzyj.chinaunicom.cn`，SAN 也只有它，有效期 2023-05-26 至 2024-05-26（到期）；Python SSL 报 Hostname mismatch。用 `-k` 绕过证书后，HTTPS 返回 302 → `http://caiji.xgzyapi.com/`，该 HTTP 页是「国家反诈中心、工信部反诈中心、中国联通联合提醒」；`.../api.php/provide/vod/?ac=list` 也 302 到首页。**该主站已不是可用的 API。**
- **beiyong.xiguazyapi.com（西瓜备用）**：DNS 不存在（curl: (6) Could not resolve host）。

## 为什么会「总是连接不上或者延迟高」

1. **源站本身大部分已失效**：6 个地址中 4 个已确定不可用——量子备用、暴风备用 TCP connect 不通，西瓜主站证书过期/主机名不符并跳反诈页，西瓜备用已无 DNS。可用候选实际只剩 lzzyapi.com 与 apibfzy.com 两个 Cloudflare 入口，而且两个入口都会间歇性 TLS/首字节拖 6–18 秒或直接 connect timeout。不是用户网络单独的问题，主机表长期没更新是主因。
2. **客户端预算比源站正常波动更紧，且会锁死 45 秒**：`DirectCatalog` 共用 `Dio` 是 connectTimeout 4s / receiveTimeout 5s（`direct_catalog.dart:97-105`），`_collect` 外层总 deadline 7s（`:64`、`:316-321`）。上面 lzzy 的 6.1s 首字节、apibfzy 的详情 7s 截断都跨不过这一刀；超时后 `_load` 的 `catch` 把该 endpoint 写进 `_failed` 45 秒（`:263-267`），期间不再尝试。一个小抖动就会让用户连续一分钟「全部连不上」；7s 外层到点就返回也没有取消底层请求，慢请求会在后台继续跑。
3. **搜索/分类要等最慢的站**：`_collect` 的 grace 只对首页/直连详情生效，搜索和分类会等所有 pending 到 7 秒 deadline 才返回（`direct_catalog.dart:296-320`）；只要量子或暴风任一家连接 hang，结果整页就拖满 7 秒，即使另一家 1 秒已回。
4. **探测/熔断粒度粗**：`_failed` 按「整条 endpoint」记 45 秒，不区分 DNS、TCP、TLS、首字节慢、慢流；没有对多个 DNS 地址做健康权重，也没有更新主机的机制。两家有备用地址的站点，备用地址全是死路，等于无备可用。

## 建议（尚未改代码）

- 立即更新 `resourceSites`：去掉已死的备用域名并把西瓜的失效主机换为已核实的新接口，或先隐藏；不要继续把所有站当 3 个「主+备」候选。
- 把 7s 全局硬截止拆成：单请求短 connect（1–2s）+ 首字节/流式预算（可到 10–15s）；超时仅禁用这一轮该 host，不立刻 45s 熔断；搜索/分类按已返回结果先评（与首页同样 grace），不要等最慢者。
- 对 lzzyapi.com 的两个 Cloudflare IPv4 先做按地址健康探测/轮换，坏地址降权；apibfzy 的 detail 响应平均过慢，先改请求 `ac=list` 小负载获取片单/ID，再按需详情。
- UI「片源测速」应显示每站失败阶段（DNS/TCP/TLS/HTTP/首包/超时），避免只显示「暂不可用」让用户误以为是本地网络。
- 排查仅测本机网络；未拿真机复测。
