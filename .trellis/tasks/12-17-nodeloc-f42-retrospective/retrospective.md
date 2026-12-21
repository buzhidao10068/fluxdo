# F-42 节点成员、收藏和屏蔽复盘

2026-12-17，对照迁移清单、用户提供的网页登录态请求与响应样本，以及当前未提交实现，复核 F-42。三种节点关系已分别建模并接入 NodeLoc 接口：成员、收藏和屏蔽各自维护状态、请求和错误，不能互相覆盖。本轮完成了实现核对和定向静态分析，没有发现新的已证实功能缺陷；Flutter 运行时测试因本机 Flutter 工具启动环境失败，不能把自动化运行结果写成通过。客户端真机端到端验收继续按既定安排后置。

## 实现与关键决策

- 成员使用 `PUT/DELETE /nodes/{slug}/membership`，成功状态为 `204`。写入完成后重新读取 `GET /nodes/{slug}`，以 `node.joined` 和 `permissions` 更新页面；因此加入申请即使返回 204，也不会被客户端直接显示为已批准。
- 收藏使用 `PUT/DELETE /nodes/{slug}/favorite`，成功状态为 `200`。响应必须包含布尔 `favorite`，且值必须与请求一致；字段缺失、类型错误或状态矛盾均作为协议错误。当前没有确认可用的独立收藏回读字段，进入详情时保持未知，只使用本页收到的有效写入响应。
- 屏蔽使用 `PUT/DELETE /nodes/{slug}/block`，写入成功后通过 `GET /me/node-blocks` 校验 `nodes[].slug`。列表结构和条目字段严格解析；回读失败保持未知并显示错误，不把失败当作未屏蔽，也不从节点通知的 `muted` 状态推断。
- 控制器用 `NodeLocNodeRelation` 和独立的 nullable 状态、请求、错误保存三种关系。每种关系禁止重复提交；拒绝、限流和其他错误不会乐观确认成功，也不会自动重放。切换账号时取消旧请求、清理关系状态并拒收迟到响应。
- 页面在登录态分别显示成员、收藏和屏蔽菜单，匿名用户隐藏所有写入口。撤销操作使用对应的 `DELETE`，菜单和状态文本按关系独立显示。通知等级继续使用自己的状态，不与这三种关系复用。

主要实现位于 `lib/services/nodeloc/nodeloc_nodes_service.dart`、`lib/services/nodeloc/nodeloc_node_detail_controller.dart` 和 `lib/pages/nodeloc_node_detail_page.dart`；关系回归新增于 `test/services/nodeloc/nodeloc_node_relations_test.dart`，页面覆盖扩展于 `test/widgets/nodeloc_node_notification_test.dart`。

## 证据与验收边界

迁移清单记录了维护者提供的真实网页登录态样本：成员加入和退出后的详情回显 `joined` 与 `permissions`，收藏写入返回布尔 `favorite`，屏蔽写入返回 204 并通过节点屏蔽列表读取。清单同时记录了生产站点 API 未由本轮自动访问。上述样本用于核对路径、方法、成功状态和回读字段，不能替代 Flutter 客户端端到端验收。

| 证据 | 已确认的范围 | 不能据此认定的范围 |
|------|--------------|--------------------|
| 用户提供的网页请求/响应样本 | 三种关系的 HTTP 方法、成功状态、收藏响应字段、成员和屏蔽回读契约 | 所有角色、节点权限和异常响应在生产站点均已覆盖 |
| `nodeloc_node_relations_test.dart` 的模拟适配器与断言 | 三种关系独立设置/撤销、成员审批回读、收藏严格校验、屏蔽列表校验、错误状态、重复提交和换号隔离 | 模拟响应不能证明真实站点所有错误载荷和权限组合 |
| 页面测试中的登录/匿名交互 | 三个菜单的独立操作、撤销、请求路径和匿名隐藏入口 | 真机手势、不同屏幕尺寸、真实登录态刷新行为 |
| 当前实现与静态分析 | 相关类型、请求路径和状态隔离没有发现静态问题 | 运行时网络和平台集成已经验收 |

## 本轮验证

- 对以下 6 个文件执行 Dart 定向分析：三个实现文件和三个相关测试文件；结果为 `No issues found!`。
- 执行 `git diff --check` 通过。输出仅包含 Git 关于工作区文件换行符的提示，没有空白错误。
- 尝试执行：`flutter test --no-pub test/services/nodeloc/nodeloc_node_relations_test.dart test/services/nodeloc/nodeloc_nodes_service_test.dart test/widgets/nodeloc_node_notification_test.dart`。Flutter 工具在启动阶段长时间无输出，未产生测试结果；直接运行 Flutter 工具快照时报告访问 `C:\Apps\Android Studio\jbr\bin\java` 的 `CreateFile failed 5`/无法访问文件或目录。因此本轮不记录任何 Flutter 测试项为通过，也未运行 `flutter test test/architecture`。
- 未运行全量测试、全仓分析或完整构建；未重新采集生产站点请求；未执行真机验收。

## 过程经验与剩余事项

1. 关系写入响应和关系状态确认必须分开。成员的 204 只证明写请求被接受，成员是否已加入要以后续详情中的 `joined` 和权限为准。
2. 对没有确认回读字段的收藏状态保持未知，不能用通知等级、网页侧栏或本地历史写入结果补造当前状态。
3. 屏蔽列表回读失败时保持未知比显示“未屏蔽”更安全；列表必须按 slug 匹配，不能按名称或通知 `muted` 推断。
4. 三种关系的请求生命周期、错误和换号隔离应分别验证；一个关系的失败或回读不能清除另一个关系的确认值。
5. 待维护者可运行 Flutter 测试环境后，补跑上述三个定向测试文件和 `test/architecture`，并在真机上验证三种关系的设置、撤销、刷新、错误提示、匿名入口和跨账号切换。

## 工作区边界

本轮只新增这份 F-42 复盘记录，没有修改功能实现、没有暂存、提交或推送。工作区中其他并行未提交改动（包括 F42 实现、l10n、生成文件和未跟踪目录）均保留。
