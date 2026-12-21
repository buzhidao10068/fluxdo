# Windows 旧协议升级隔离验证

这份运行说明和 `verify-guest-upgrade.ps1` 只用于一次性、交互式 Windows 虚拟机。当前真实电脑上的 `D:\Apps\FluxDO` 是 Linux.do 客户端；不得在该主机运行安装器，也不得将候选安装包安装到其真实用户环境。

## 虚拟机前提

- 干净 Windows 11 LTSC 评估系统可能缺少 `MSVCP140.dll`。先安装微软官方 `https://aka.ms/vs/17/release/vc_redist.x64.exe`，核验 Authenticode 有效且签名者为 Microsoft Corporation；保留安装日志。首次失败结果不得覆盖，重试从应用安装前快照创建独立增量盘。

- 从干净 Windows 11 x64 快照开始。脚本检查固件报告的虚拟机厂商/型号、虚拟机名、AppId、安装目录、协议键和 `UserChoice`；任一检查不符会在安装器启动前停止。
- 使用可通过 UAC 提权的交互式测试账户。普通 PowerShell 启动脚本，两个安装器由脚本分别以 `RunAs` 启动并等待退出。测试账户须能在 Windows 用户级运行客户端。
- 自动执行使用已提升的交互式 PowerShell 加 `-Unattended`，真实安装器带 `/VERYSILENT /ALLUSERS /NORESTART`。该模式拒绝 Session 0、未提升会话以及与 `-ObserveUi` 同时使用；脚本须保存为 UTF-8 BOM，保证 Windows PowerShell 5.1 正确解析中文注释后的代码。
- 将仓库中的旧版 `old-0.2.29-setup.exe` 和经核验的候选版 `candidate-0.2.31-setup.exe` 拷入 VM 仓库路径 `build\windows-upgrade\`，确保脚本检查的候选包 SHA-256 是 `85D64E75CA91FCB818D59DABF7FD2155FB18B348DE0F6C49987B4F59DA420811`。脚本将两版安装到同一 `C:\Program Files\FluxDO`，旧版使用 HKLM 全用户卸载项及相同 Inno AppId `{A1B2C3D4-E5F6-7890-ABCD-EF1234567890}_is1`。
- 运行安装器前创建 VM 快照。VM 内仍只用测试数据；脚本不清除注册表、不改 `UserChoice` 或默认应用、不卸载程序，也不会恢复快照。

## 执行

在 VM 的仓库根目录打开普通 PowerShell：

```powershell
Set-ExecutionPolicy -Scope Process Bypass
& .\.trellis\tasks\12-01-windows-legacy-protocol-upgrade-validation\verify-guest-upgrade.ps1 `
  -ExpectedGuestName $env:COMPUTERNAME `
  -ObserveUi
```

确认显示的计算机名是 VM 名称后运行。出现 UAC 提示时确认；安装界面需保持 `/ALLUSERS` 全用户范围及默认目录。脚本会等待每个安装进程退出并检查候选 exe 哈希 `48B7DFC748AE72D64535226DFC179BE84DB297E21652337C68130CBE977C54CB`、产品文件版本和 HKLM 卸载版本。失败时保留日志并停止后续步骤。

`-ObserveUi` 会在旧版启动时暂停，供测试者观察旧版初次运行行为；之后候选版按冷启动和已有进程两种状态分别触发 `discourse://`、`fluxdo://`。每次确认可见窗口表现后按 Enter。协议实际行为要结合生成的 `dispatch-*.json`（请求 URI、命令行、PID、窗口标题/句柄）和测试者观察填写，不能把 ShellExecute 成功或注册表残留写成“旧页面已显示”或“协议已经解除”。

所有运行材料写入任务目录下 `guest-evidence\<run-id>\`。手工检查与填写 `observations.md` 模板后，把整份证据目录从 VM 拷回工作区。证据可能含本机账户名和路径，分享前先脱敏。

自动模式默认每种场景观察 20 秒，可通过 `-SettleSeconds` 设置 15–60 秒。脚本保留旧版运行基线和每次派发前、期间、后的截图，记录进程、窗口与 TCP 连接；运行中场景要求已有候选进程和可见窗口。用户文件目录由文档目录与实际 exe 版本资源推导，并在升级后继续采集旧版目录。`evidence_collected_review_required` 仅表示采集完成，必须审阅截图、日志和网络后才能填写验收结论。

## 网络证据边界

已知采集限制：运行中的 `app_log.jsonl` 可能被锁定，Get-FileHash 输出错误后 hash 为空而 error 字段仍为 null；必须检查空 hash 和 transcript，不能仅检查 error。升级前后停进程清单可独立比较，运行中快照不能声称完整。netsh stop 的丢事件警告也必须保留在结论中。此次实测和证据索引见同目录 `validation-result.md`。

若系统允许无需额外配置的 `netsh trace scenario=InternetClient`，脚本保存其 ETL 和启动/停止状态。ETL 是 VM 级网络时间线，未必能单独归因进程。它与应用日志及时间戳结合用于确认是否观察到 NodeLoc/旧 Linux.do 请求，不可单独宣称某一请求来自某 PID。若命令因权限、组件或系统策略无法启动，脚本记录原因；不要为此更改系统审计策略、证书代理、代理设置或防火墙规则。

## 预期证据

- `run.json`：测试 VM、PowerShell 版本、安装器哈希、结束状态及失败原因。
- `host-before.json`、`old-installed.json`、`pre-upgrade.json`、`post-upgrade.json`、`final-state.json`：HKLM 卸载值、exe 文件版本/哈希、HKCU 历史协议键、合并视图 HKCR 的有效命令及用户选择、快捷方式和用户资料摘要。
- `*-discourse.reg`、`*-fluxdo.reg`：HKCU 协议原始导出；不存在的键会由文本记录表明。
- 安装器日志，四份 URI 分发记录，尽可能生成的 `network.etl`，以及 `observations.md`。

如果 VM 的 Windows 版本或 Inno 安装器行为没有自然生成两个 HKCU 协议键，脚本会停止而不会手动创建它们；该结果只能说明这次旧版安装未复现历史注册，不能用于声称升级清除了键。
