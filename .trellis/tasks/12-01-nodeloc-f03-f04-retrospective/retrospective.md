# F-03、F-04 复盘记录

复验日期：2026-12-02。用户已授权复盘、分笔提交并推送 F03/F04，取代此前仅复盘的范围约束。

## 结论

本轮没有发现需要修改产品逻辑的问题。F03 默认进入 NodeLoc 节点目录，停用旧站预载、Cookie 恢复、MessageBus、认证深链和旧更新入口；保留主题、字体、日志、窗口和媒体能力。F04 支持目录、搜索、游标翻页、刷新与失败重试，用 ID 建立父子关系并独立保留 slug，丢弃过期搜索及会话响应。

新增账号退出回归测试：退出时立即清空旧目录，旧账号分页响应不能污染匿名结果；匿名请求不携带旧 Authorization。

## 分页契约疑点已关闭

官方 https://docs.nodeloc.com/api-reference/v1/content.md 同时支持 cursor 与 page。先前 page 探测得到 next_page，不能据此认定 cursor 不受支持。

本轮用真实 NodeLocNodesService / NodeLocApiTransport 匿名搜索 q=o，首屏 cursor 为空，连续透传 next_cursor 至末页：14 页、262 个不同节点，无重复 ID 或游标。公共响应及统计见 build/f03-f04-review/live-nodes.json，脚本见同目录 live_nodes_test.dart。此单次实测关闭当前生产分页契约疑点。

## F03 平台边界

Flutter 测试覆盖旧初始深链、运行时深链与认证回调、NodeLoc 旧 Discourse 路径、生命周期切换及退出，未产生额外社区请求。源码核对了 Android 旧微应用、URL 过滤与后台恢复接收器，iOS scheme、后台任务与历史场景，macOS/Linux 协议声明，以及 Windows 旧协议注册/转发的停用。

Windows 已在 Win11 虚拟机完成同 AppId、同安装目录、ALLUSERS 的正式 FluxDO 0.2.29 → 0.2.31 升级。discourse/fluxdo 冷启动及运行中四种 URI 场景均进入候选版 NodeLoc 目录；旧 HKCU/HKCR 关联仍残留，运行中 URI 新增进程/窗口。163 个用户文件升级前后相同，宿主机日常安装和默认关联未改动。

虚拟机目录显示加载失败/重试，不能宣称该环境在线加载成功。每场景约 20 秒中观察到 NodeLoc DNS/TLS，未观察到 Linux.do；观测仅覆盖 IPv4 DNS/SNI，且 netsh 有事件丢失，不能据此保证全部网络路径隔离。详见 ../archive/2026-12/12-01-windows-legacy-protocol-upgrade-validation/validation-result.md。

其他四平台真实升级分派及旧任务恢复仍由平台/设备任务跟踪，不将 F03 五平台验收标为全部完成。节点目录不等同于 F06 最新主题首页。

## 本轮验证

- Flutter 定向测试与全部 test/architecture：46 项通过。
- 真实客户端连续分页集成：1 项通过，14 页、262 个不同节点。
- 定向静态分析无错误/警告，6 条已有窗口 API 弃用 info；新增回归测试单独 analyze 无问题。
- git diff --check 通过；翻译生成校验结果随提交记录补充。
- 未重新运行五平台完整构建；Windows 升级证据引用已完成任务。

## 提交边界

按依赖先提交 F04 再提交 F03。暂存版本剥离 main.dart 的侧装测试开关及 Windows main.cpp 的独立应用身份改动，工作文件保留。侧装安装器、Windows 品牌配置、生成插件文件和 pubspec.lock 不纳入本次提交。60 秒后清理缓存的行为沿用原 HEAD。

最终提交：F04 6aec406b；F03 588c42e9，均已推送 origin/NodeLoc。翻译生成校验通过。F04 与本复盘任务已标记完成；F03 保留平台验收待办。
