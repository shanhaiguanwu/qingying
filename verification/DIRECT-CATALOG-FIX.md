# 直连源超时/主机表修复（2026-12-20）

## 已改（1+3）

- **1 清理失效主机**：`resourceSites` 只保留实测可用的 `lzzyapi.com`（量子资源）与 `apibfzy.com`（暴风资源）。移除量子备用 `cj.lziapi.com`、暴风备用 `bfzyapi.com` 两个全 TCP 超时地址，并移除西瓜资源（主站证书过期/跳反诈页，备用 NXDOMAIN）。界面「管理资源站」「片源测速」随 `resourceSites` 自然只剩这两家；旧配置里的 `xiguam3u8` 会被导入的有效站点过滤掉。
- **3 超时与退避**：`DirectCatalog` 的 Dio `connectTimeout` 4→2 秒、`receiveTimeout` 5→12 秒，新增 `sendTimeout` 2 秒；`_collect` 总 deadline 7→12 秒。`_load` 的各 host 从顺序等待改为并发 `_tryProvider`、谁先成功用谁；`_tryProvider` 抛 `TypeError`/`Exception` 改走 `_markFailed`：失败退避 5/10/20/40 秒递增（原一次 45 秒硬锁），成功清空失败计数。`_collect` 的 grace 从只对首页扩到全部查询：有任意站点先返回后，首页等 1.2 秒、搜索/分类等 1.5 秒即汇总返回（仍受 12 秒总 deadline 约束）。
- **2 新域名尝试**：公开 MacCMS 列表/帮助页抽样 14 个候选，只有 `api.guangsuapi.com`（光速 gsm3u8）、`api.wujinapi.com`（无尽 wjm3u8）、`360zy.com`（360zy）可返回 `code:1` JSON；三次 ac=list：光速 1.07–2.65s，无尽 0.71–3.26s，360 2/3 成功 1 次 2s timeout；detail：光速 12.1s/157,801B、无尽 1.53s/131,044B、360 4.54s/90,463B。**未写入默认 resourceSites**：稳定性不及现主站、且不属于原三站。只留在本记录供后续选项。
- 测试：`flutter analyze` 无问题；`flutter test` 219 项通过、2 项跳过（新增“直连资源站只保留实测可用的主机”）；direct_catalog_test 10 项通过；改过受影响测试的旧站点断言。`dart format` 通过。
- 未在真机复测网络（ADB 设备不在线），网络数据来自本轮本机 curl。
