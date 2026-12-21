# F14 NodeLoc 主题权限与受限状态

## Goal

接入已确认的 reply/moderate 权限、受限提示、权限失效刷新及回归测试；投票契约和真实写操作联合验收待后续任务

## Requirements

- 使用已确认的 reply、moderate 字段，缺失权限保守禁用。
- 详情页区分登录、信任等级、成员限制、关闭主题和一般访问拒绝。
- 分页访问拒绝清除旧内容，写操作拒绝提供带身份校验的权限刷新入口。
- 用户已确认投票权限契约、真实写操作接入与设备验收留待关联任务。

## Acceptance Criteria

- [x] 覆盖权限缺失、拒绝后刷新失败、旧请求晚到、会话切换。
- [x] 四语言文案生成和定向测试、静态分析通过。
- [x] F14 清单记录覆盖范围与联合验收待办。

## Notes

- 全项目 flutter analyze 报告 647 项诊断，包含 devtools_extension 缺少依赖、Windows 探针缺少文件、其他测试回调类型错误。此次页面的两处 lint 已修复，五个改动 Dart 文件定向分析通过。
- 定向测试 36 项、架构守卫 10 项通过。本地化生成与校验通过。
- 用户随后确认继续排查全项目分析问题。已解析 DevTools 扩展和 Linux 示例依赖，修正旧回调签名、无效导入、冗余非空检查及字体测试的 Windows 路径断言。
- Windows 探针入口改为 main.dart.template，由 prepare.py 生成独立工程。生成后的 lib 分析通过，模板和生产环境管理类的复制内容已核验。
- 扩展验证中，快捷回复、字体、Cookie、架构守卫和 NodeLoc 共 109 项通过。
- 用户确认继续排查编辑器后，定位到 Node 输出 UTF-8 被 Windows 系统编码解码，中文经过 token 导入和 cook 往返后产生乱码。用 HEAD 导入链路与辅助函数的隔离副本复现 mismatch，渲染子模块版本与 HEAD 一致。此对照复用了当前依赖环境，未建立完整干净工作树。
- test/helpers/discourse_cook_node.dart 的两个 Process.run 显式使用 UTF-8 解码 stdout/stderr。编辑器操作序列与真实 bundle 往返共 91 项通过，其中原失败的 55 项全部恢复。共享辅助函数相关测试默认并发出现超时，使用 --concurrency=2 复测 223 项全部通过。
- 两个编辑器改动文件定向分析通过。最终全项目分析为 0 error、0 warning、622 info，默认命令因 info 返回 1。git diff --check 通过。
