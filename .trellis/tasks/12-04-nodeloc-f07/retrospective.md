# F-07 新主题排序复盘

复盘日期：2026-12-04。

## 结果

首页支持默认最后活动排序和创建时间排序。默认请求省略 `sort`，创建时间排序请求发送 `sort=fresh`。切换排序复用控制器的刷新路径，清空列表、游标和去重状态，并使旧请求失效。分页沿用服务端游标，刷新与错误重试保留当前排序。首页通过 SharedPreferences 恢复选择，首次使用回落到默认排序。四种语言均有对应菜单文案。

## 实现与验证

- `NodeLocTopicSort` 将排序值和 API 查询值集中在主题模型中，服务层负责传递参数，控制器负责排序切换和列表生命周期，页面负责菜单与偏好存取，边界清楚。
- 服务测试覆盖默认与 fresh 参数、排序切换、游标透传、迟到首屏和分页响应、刷新与分页失败重试。首页测试覆盖菜单、自动分页、刷新、页面重建、节点页往返、transport 替换和语言切换。
- 复盘时重跑 `flutter test test/architecture test/services/nodeloc/nodeloc_topics_service_test.dart test/widgets/nodeloc_startup_test.dart --no-pub --reporter expanded`，26 项通过。
- F-07 涉及的 6 个 Dart 文件定向 `flutter analyze` 通过。`dart run tool/gen_l10n.dart --check` 和 `git diff --check` 通过。
- 以相同 Flutter 3.50.0 SDK 和 `flutter analyze --no-pub` 对照 HEAD 与当前工作区，HEAD 为 646 项，当前为 645 项。`lib/main.dart` 中的 `windowManager` 弃用提示在两边均存在，行号变化来自新增代码。当前工作区另有 `pubspec.yaml` 证书资源目录缺失警告，HEAD 没有该警告，属于工作区其他改动，不计入 F-07。F-07 涉及的 Dart 文件没有新增 analyze 诊断。全量 analyze 本身仍未通过，差异项均不属于 F-07。

## 经验与边界

- 复用既有控制器刷新和请求失效机制，让排序切换自然继承游标清理及迟到响应隔离；服务层测试和页面入口测试分别验证数据流两端。
- 页面重建测试验证偏好值被读取并应用到新控制器。它使用测试中的 SharedPreferences mock，没有覆盖真实进程冷启动和平台存储恢复。真实设备上的排序交互也尚未验证。
- Trellis 的任务 `package` 字段用于选择包级规范。F-07 改动位于应用根目录，而仓库未配置该应用根目录为独立包，因此任务元数据不指定 package，避免错误套用 `packages/fluxdo_render` 的规范。
- 验收清单文件的当前工作区 diff 同时含 F-01、F-02、F-03、F-04、F-06 等段落变更。无法仅凭工作区 diff 确定这些改动的归属，F-07 复盘不将其算作本任务产出。

## 后续

F-07 的功能和定向自动化检查已通过，提交包含功能实现、测试和复盘记录。真实设备交互与冷启动持久化仍待验收，任务保留为 `in_progress`。
