# Windows 旧协议原位升级验证结果

2026-12-02 已完成真实安装升级及四场景审阅，结论为 `completed_with_observation_limits`。原始程序的 `evidence_collected_review_required` 保持不变，审阅结论另存于 `guest-validation-result.json`。

## 升级与注册表

在独立 Windows 11 LTSC 评估虚拟机 `FLUXDO-VM` 中，以真实安装器将 `0.2.29+2026102016` 原位升级为 `0.2.31+2026112011`。两次均为 `C:\Program Files\FluxDO`、HKLM 全用户安装、相同 AppId `{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}_is1`，安装日志均记录 Administrative install mode: Yes 和 Installation process succeeded。候选已安装 exe SHA-256 为 `48B7DFC748AE72D64535226DFC179BE84DB297E21652337C68130CBE977C54CB`，与预核验产物一致。

旧版运行后自然生成 HKCU `discourse` 和 `fluxdo`。升级前、升级后与最终快照均保留两个协议，其 HKCU 及有效 HKCR 命令均为 `"C:\Program Files\FluxDO\fluxdo.exe" "%1"`；未设置 UserChoice。测试没有手工创建、删除 handler 或改变默认选择。删除注册代码不会自动解除已有绑定。

## 四种实际派发

时间均为 +08:00，每个场景观察约 20 秒。URI 分别为 `discourse://linux.do/t/-/1?f03=f04-upgrade` 和 `fluxdo://topic/1?f03=f04-upgrade`。

| 场景 | 派发时间 | 新进程 PID | 观察结果 |
| --- | --- | --- | --- |
| 冷启动 discourse | 15:36:16 | 2636 | 启动候选，显示 NodeLoc 页面 |
| 冷启动 fluxdo | 15:36:39 | 1616 | 启动候选，显示 NodeLoc 页面 |
| 运行中 discourse | 15:37:01 | 1760 | 已有 1616 保留，新增进程和窗口 |
| 运行中 fluxdo | 15:37:24 | 6960 | 已有 1616、1760 保留，再新增进程和窗口 |

四份派发记录均无派发错误，命令行保留原始 URI，候选有可见窗口。终态截图及各场景抽查的中间截图均显示 NodeLoc、Search nodes、Failed to load、Retry，未见旧 Linux.do 页面。运行中派发没有单实例转发；本任务记录行为，不实施单实例或协议清理改造。

页面加载失败原因未能从此次应用日志确定，不能将本次结果当成 NodeLoc 在线功能验收。应用日志包含旧版启动及四次候选启动事件，没有完整请求诊断。旧版基线截图部分被开始菜单遮挡，候选四场景截图无遮挡。

## 网络与文件

QEMU 独立 PCAP 使用回传服务两次 POST /status 的来宾时间对齐，首尾偏移差约 0.075 秒。`linux.do` DNS 查询只出现在旧版运行阶段；四次候选启动各有 `www.nodeloc.com` DNS/TLS SNI，对齐后约为 15:36:30、15:36:40、15:37:02、15:37:24。候选升级后的观察记录未发现 `linux.do` DNS/TLS SNI。

解析范围是 IPv4 DNS 查询及重组 TCP ClientHello SNI，不解码 TLS 载荷、IPv6、QUIC 或 ECH。netsh ETL 虽成功停止并保存，但提示高流量丢事件，不单独作为无旧站流量的证明。进程 TCP 采样也可能漏掉短连接。结论限于此次 URI、未登录测试账户及观察窗口，不能推导为全部用户状态或长期行为绝无旧站请求。

停进程采集的升级前后用户文件各 163 项，路径、大小、SHA-256 全部一致，无新增、删除或哈希缺失。运行期间部分 `logs\app_log.jsonl` 被锁定，Get-FileHash 输出错误并留下空 hash，清单的 error 字段仍可能为 null；这些快照不作为完整哈希证据。原始日志及空值均保留，详见机器摘要。没有覆盖老用户登录态与长期缓存迁移。

## 环境与收尾

首轮干净系统缺少 `MSVCP140.dll`，旧版不能启动，脚本在升级候选前停止。保留失败证据后，从应用安装前基础盘另建增量盘，安装微软官方且签名有效的 VC++ x64 Redistributable，再成功执行本轮。运行库前提已记入手册；安装包在干净系统的运行库部署问题需独立评估。

主机正式 `D:\Apps\FluxDO\fluxdo.exe` 的产品版本、SHA-256、HKCU/HKCR 两协议命令及 UserChoice 状态与测试前一致，见 `host-after-vm-2026-12-02.json`。临时 QEMU 与 loopback 回传服务已停止。镜像、基础盘、两次增量盘和原始证据保留在 D 盘，未删除。

## 证据入口

以下路径相对于仓库根；大文件只保留本地，不提交到产品文档。

- 本任务 `guest-validation-result.json`：机器摘要、进程、网络时间对齐、产物哈希及证据限制。
- `build/windows-upgrade/vm/guest-evidence.zip`：第二轮完整回传，SHA-256 `931A563BE6D98874E877E72B7430D4A3AC5A39674590DBD08B3BF4ED379E2132`。
- `build/windows-upgrade/vm/attempt-2/evidence/20261202-153349/`：安装日志、注册表、截图、用户清单、派发记录、ETL/CAB 和应用日志。
- `build/windows-upgrade/vm/guest-runtime-network.pcap`、`network-summary.json`：独立抓包及解析输出。
- `build/windows-upgrade/vm/attempt-2/bootstrap.log`、`attempt-2-server.log`、`attempt-2-status.txt`：执行和回传记录。
- `build/windows-upgrade/vm/attempt-1-evidence.zip`：缺少运行库的首轮失败证据。

脚本已通过 PowerShell 5.1 语法与关键 AST 检查，以及实体机拒绝运行检查；Python 解析器和汇总脚本通过语法解析，汇总断言全部通过。本任务未修改产品代码，因此未重新运行 Flutter 构建或全量测试。
