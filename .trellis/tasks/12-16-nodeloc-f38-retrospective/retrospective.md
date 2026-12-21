# F-38 编辑、删除、修订和原文复盘

2026-12-16，对照迁移清单、前序会话和当前未提交实现，复核 F-38。管理相关测试 19 项、架构守卫 10 项通过，9 个相关 Dart 文件定向分析无诊断。本轮检查范围内没有发现新的已证实功能缺陷；实站写入、独立主题删除权限与客户端交互仍待验收，不能将 F-38 标为全部完成。

## 实现与关键决策

- 主题详情逐帖进入原文与修订页面。Markdown 原文与详情 HTML 分开保存，修订的 raw/cooked 等动态字段保留前后值，当前以源码文本展示，不是 HTML 渲染预览。
- 原文需要登录；匿名仅请求修订，实际可见范围仍由服务端决定。编辑按帖子 can_edit，回复删除按 can_delete，修订恢复按 can_restore 及响应中的修订编号放行，权限只认显式 true。
- 页面编辑正文、首帖标题及原因。模型还支持 tags/node/min_trust_level/login_only 差量，但页面没有开放这些字段；不能把模型支持写成完整的主题元数据编辑功能。
- PATCH 只发送已读取且发生变化的允许字段，不整包回传 topic 元数据；正文未变且无其他变化时服务不发请求。
- 回复删除与修订恢复二次确认；成功后管理页返回刷新标记，详情重新读取。拒绝响应不会乐观移除帖子。
- 首帖 can_delete、主题 can_merge 和 permissions.moderate 都不能证明主题删除权限。服务方法要求独立 canDeleteTopic 参数，界面没有主题删除入口；该参数本身也不构成权限来源证据。
- 换号清空原文、修订、输入与错误，迟到响应不回填。管理网络写入纳入详情刷新和 transport 关闭前的等待；等待链只包含网络完成，页面错误处理引发的权限刷新不纳入同一链，避免循环等待。
- 超时、5xx 或异常成功载荷进入写入结果未确认状态，保留输入并阻止直接重发。重新读取原文成功后解除该状态。修订读取失败不会阻止已成功读取原文的编辑。

## 证据与验收边界

历史来源为 Codex 会话 `01a27d22-354f-7cf0-b84d-c7401e1a0b4f`。trellis mem 提示部分压缩前历史只保留用户消息；本记录以可恢复的总结、末尾答复、当前代码和本轮测试交叉核对，不声称恢复了完整开发过程。

维护者提供了真实主题详情、原文和修订 GET 响应，支持读取结构适配；测试使用提取结构的小样本，不是完整真实 fixture。写入测试使用模拟响应：当前预期 PATCH/恢复返回 200 的 post 对象，删除返回 204；尚无实站写入成功响应与角色矩阵证明这些路径已端到端验收。

本轮重新执行：

```powershell
& '.fvm/flutter_sdk/bin/flutter.bat' test test/services/nodeloc/nodeloc_post_management_service_test.dart test/pages/nodeloc_post_management_page_test.dart test/services/nodeloc/nodeloc_topic_reply_controller_test.dart --no-pub --reporter expanded
& '.fvm/flutter_sdk/bin/flutter.bat' test test/architecture --no-pub --reporter expanded
& '.fvm/flutter_sdk/bin/flutter.bat' analyze --no-pub lib/models/nodeloc_post_management.dart lib/services/nodeloc/nodeloc_post_management_service.dart lib/pages/nodeloc_post_management_page.dart lib/models/nodeloc_topic_detail.dart lib/pages/nodeloc_topic_detail_page.dart lib/services/nodeloc/nodeloc_topic_detail_controller.dart test/services/nodeloc/nodeloc_post_management_service_test.dart test/pages/nodeloc_post_management_page_test.dart test/services/nodeloc/nodeloc_topic_reply_controller_test.dart
git diff --check
```

结果为管理相关 19 项、架构守卫 10 项通过；定向 analyze 为 No issues found；diff 检查通过，只有已有行尾转换提示。前序会话报告的回复、投票、采纳回归和全量 analyze 627 项诊断属于历史结果，本轮没有重跑这些范围；不能把定向分析通过写成全仓分析通过，也未在干净 HEAD 比对全部诊断。

## 剩余验证与可改进点

1. 在维护者可处置的测试内容上，核实编辑、回复删除、修订恢复的实际响应与回读；分别验证作者、无权限普通用户和管理角色，不以读取权限代替写入权限。
2. 找到独立主题删除授权来源并核实成功响应后，才能接入主题删除页面流程和确认文案；目前只验证了未授权时服务不发请求。
3. 客户端验收长原文/修订、编辑后刷新、删除后的列表与计数、恢复后的正文、换号及写入期间返回行为；真实设备按既定安排后置。
4. 手动刷新会把编辑框替换为服务端原文，当前页面测试明确断言该行为。写失败时保留输入并不意味着刷新后仍保留本地副本；若要增加比较或保留副本，应作为交互变更单独确认。
5. 页面测试直接覆盖了超时保留输入与禁止重发。服务测试覆盖超时、422 与异常成功载荷，代码也处理写入 5xx，但尚无 5xx/异常成功载荷的页面专项用例；429 等待及恢复同样缺少专项测试。不要将代码分支等同于已独立验证。

## 过程经验与工作区范围

本次的主要经验是权限来源、写入完成时序和验证证据必须分开确认：读取样本不证明写入成功，首帖权限不证明主题权限，网络写入完成也不等于页面错误处理完成。当前实现和定向测试已经体现这些边界，没有证据支持虚构一轮失败修复或给出根因分类。

本轮仅新增本地复盘记录，没有修改功能代码、迁移清单或其他任务状态，没有实站写入、暂存、提交或推送。原有 F-38 与其他并行未提交改动保留。
