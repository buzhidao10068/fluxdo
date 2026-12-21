# Windows 旧协议升级验证

## Goal

当前结论：2026-12-02 已在获批临时 Windows 虚拟机完成真实原位升级及四场景验收，详见 `validation-result.md`、`guest-validation-result.json`。下方早期环境与侧装章节是历史记录，其中“待执行”“未完成”已被本次真实来宾结果取代。

确认安装旧版 FluxDO 的 Windows 用户原位升级到移除协议注册代码的版本后，两个历史 URL scheme 的注册表状态和运行行为。

## Background

注册表卸载项和系统开始菜单快捷方式把 FluxDO 指向 `D:\Apps\FluxDO\fluxdo.exe`，卸载记录位于 HKLM，显示版本为 `0.2.29`；HKCU `discourse` 与 `fluxdo` 的命令值也指向该路径。用户已说明此安装是其 Linux.do 客户端，因此不得将 NodeLoc 候选包覆盖到此路径。旧版安装器与候选版使用相同 AppId。候选安装包哈希 `85D64E75CA91FCB818D59DABF7FD2155FB18B348DE0F6C49987B4F59DA420811` 内的 exe 与工作区 Windows 构建 exe 哈希同为 `48B7DFC748AE72D64535226DFC179BE84DB297E21652337C68130CBE977C54CB`，产品版本为 `0.2.31+2026112011`，因此候选程序包含本分支的 Windows 启动改动。

## Requirements

- 候选版实际升级前采集 HKCU `discourse`/`fluxdo` 完整基线、安装版本/路径、系统默认处理程序与恢复来源。
- 使用同一 AppId 的真实安装器执行同目录、同全用户安装范围（HKLM）的原位更新；分别验证冷启动和应用运行中收到两个旧协议 URI 的可观测行为。
- 清晰区分注册表残留、协议能否启动候选客户端、候选客户端是否显示旧社区或请求旧站三个问题。仅检出代码删除不算升级验证。
- 不由测试删除历史键、重新创建 handler 或改变系统默认应用选择。没有可恢复备份时不覆盖现存客户端。
- 保留脱敏操作步骤、版本数据、注册表基线/结果和 URL 行为的任务证据。

## Acceptance Criteria

- [x] 可重现地确认真实旧版到候选版本的原位安装升级结果。
- [x] `discourse://` 与 `fluxdo://` 在候选版冷启动和已运行状态均有独立记录。
- [x] 升级后两个协议键及处理程序指向各自具有机器证据；不能宣称删除代码后自动解除了关联。
- [x] 在此次观察窗口内未见旧 Linux.do 社区页面或旧站 DNS/TLS SNI。加密载荷、其他网络路径、全部 URI 及长期行为不在证明范围，详见结果说明；未发现需恢复的旧站回归。
- [x] 测试前后用户文件、全用户安装范围和协议键具备可核对的证据。

## Out of scope

- 实施自动清理历史注册表的升级迁移。
- 清除用户历史协议、修改默认 handler，或把失效绑定重绑定给新的应用。
- 以模拟 URL 测试代替真实 Windows 升级路径。

## Open questions

- Flutter 当前解析配置关闭 Windows 桌面构建；如果批准继续构建，需要临时启用该用户配置并在构建完成后还原，或使用受控 Windows 构建产物。
- 这台真实主机在默认路径已有用户安装。开始安装升级前需确认有可用候选版来源和可恢复的旧版安装方式或隔离环境。

## 实体机侧装复现材料

`physical-test-runbook.md` 说明在现有 Windows 账户使用两个隔离安装器的流程。它们共用 AppId `{6D46580D-DC9D-4F51-BF51-08F145AF8C19}`（不同于正式 FluxDO），固定安装到 `D:\Apps\FluxLocUpgradeTest`，在执行安装前检查 HKCU 协议基线、`UserChoice` 和安装目录状态。安装包使用无 Setup Loader 的 `.exe` + `.bin` 分卷。

实机测试包位于 `build/windows-upgrade/physical-test/`，两个安装器及分卷的哈希见 `manifest.json`。脚本采集并校验现有协议树，分别记录旧夹具和候选版安装后的 HKCU、有效 HKCR 和 `UserChoice`；恢复时只还原夹具改写的值，再与原 HKCU 树比较。

实机侧装已完成：旧版夹具 `0.2.29` 安装后，候选版 `0.0.1+1` 安装成功，两个协议的快照在候选安装前后相同，命令均指向测试程序。首次自动恢复失败，随后同一账户使用修正脚本手动恢复并验证两棵 HKCU 协议树与基线一致；当前两个命令已指回 `D:\Apps\FluxDO\fluxdo.exe`。证据见 `evidence.json`。未启动候选应用或实际派发旧 URI。正式 FluxDO 同 AppId 原位升级未执行，原验收项保持未完成。

## Guest 验证材料

隔离执行步骤见 `guest-runbook.md`，可执行脚本为 `verify-guest-upgrade.ps1`。脚本先在干净 Windows 虚拟机中安装真实 0.2.29，并启动旧客户端让应用本身生成历史协议键；之后采集升级前状态、对相同 AppId 和安装目录原位升级到候选 0.2.31，并记录四种 URI 派发。脚本会核验包和已安装 exe 哈希、卸载版本、HKCU/HKCR handler、进程命令行，并拒绝实体机、已有安装或用户 handler 选择。实际虚拟机执行和界面/网络观察仍待完成。

Guest 脚本语法解析通过，并在当前 Windows 实机执行到保护检查后停止，没有启动正式安装器。该脚本仅用于可还原的 Windows 虚拟机；用户选择实机路线，不能用这套脚本覆盖日常使用的 `D:\Apps\FluxDO`。当前正式客户端仍为 `0.2.29`，两个协议注册表键已恢复到侧装前基线。

## 2026-12-02 环境复核

机器证据见 `host-recheck-2026-12-02.json`。候选安装器和已解包 exe 的 SHA-256 与既有记录一致；现有正式客户端产品版本仍为 `0.2.29+2026102016`。两个协议的 HKCU 与有效 HKCR 命令均指向 `D:\Apps\FluxDO\fluxdo.exe`，均未发现 `UserChoice`。

本次系统报告 `HypervisorPresent=true`，与此前环境记录不同；这不等于已有可用 Windows 来宾。未发现 Windows Sandbox 程序、已检查的虚拟机管理命令或已安装的完整虚拟机软件。既有会话已排除 Sandboxie 对本任务 HKLM 全用户安装及 UAC 上下文的可靠隔离保证，不能据此执行正式升级。

Guest 脚本再次通过 PowerShell 语法解析，并在实体机保护检查处停止；没有启动安装器或派发协议 URI。任务继续保持 `in_progress`，等待可恢复的 Windows 测试环境。仍需完成正式同 AppId、同范围、同目录升级，四种协议派发，以及界面、网络、用户文件和注册表前后证据；原验收项不勾选。

用户确认没有现成虚拟机或备用 Windows 机器。进一步直接调用 `WinHvPlatform.dll` 的 `WHvGetCapability(WHvCapabilityCodeHypervisorPresent)` 返回成功且能力值非零，说明本机 Windows Hypervisor Platform 接口可用，不能将 WMI 的虚拟化标志为 false 解读为无法运行虚拟机。探测时可用内存约 19.8 GB，D 盘可用约 40.9 GB，C 盘可用约 9.4 GB；任务构建目录未发现现成系统磁盘或 ISO。可研究在 D 盘准备使用 WHPX 的临时虚拟机，但尚未下载虚拟机工具、系统镜像或创建来宾；实际启动兼容性与磁盘预算仍待验证。

## 获批临时虚拟机执行

用户随后同意在 D 盘下载工具和微软评估镜像并创建临时虚拟机。已下载并校验 QEMU 与微软 Windows 11 LTSC 评估 ISO，在 `build/windows-upgrade/vm/` 使用 WHPX、8 GiB 内存、4 vCPU 和 64 GiB 动态磁盘启动 `FLUXDO-VM`。系统安装已进入首次启动配置；应用安装前创建磁盘增量层 `validation-overlay.qcow2`，保留基础盘以便重新验证。

来宾使用独立测试账户，未共享主机目录或复制用户凭据。仅通过 loopback HTTP 服务向来宾提供固定映射的验证脚本和两个安装包，并接收证据；虚拟网卡侧已开始抓包。主机正式客户端及协议不作为本轮操作对象。真实应用升级和四场景结果仍待来宾执行及审阅，不以虚拟机启动成功代替验收。
