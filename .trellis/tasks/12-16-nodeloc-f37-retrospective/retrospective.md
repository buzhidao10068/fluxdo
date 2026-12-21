# F-37 用户记录复盘

2026-12-16，复盘 NodeLoc 用户主题、帖子和活动记录的未提交实现。核心解析、分页、身份隔离与页面定向回归通过；发现 429 限流缺少等待或提示，应在 F-37 验收前处理。真机验收仍后置。

## 已完成并验证

- 用户资料完整页按需加载全部活动、回复、主题和投票记录；各栏目保留独立列表与分页状态。帖子和主题按 `(isTopic, id)` 区分，回复导航使用 `topic_id` 和 `post_number`。隐私状态与普通空列表分开呈现。实现位于 `lib/models/nodeloc_user_records.dart`、`lib/services/nodeloc/nodeloc_user_records_controller.dart`、`lib/widgets/nodeloc/nodeloc_user_records.dart` 和 `lib/pages/nodeloc_user_profile_page.dart`。
- 使用维护者提供的非空 JSON 固化 `/topics`、`/voted` 解析与游标/偏移字段；网页 HTML 只确认产品栏目含义，不能证明 `/voted` 上下票方向参数。现有服务请求 `/voted` 不带方向参数，因此赞同/反对筛选仍未验收；不要从网页 `tab=up/down` 推断 API 契约。
- 复跑 `flutter test --no-pub test/services/nodeloc/nodeloc_user_records_test.dart test/services/nodeloc/nodeloc_users_service_test.dart test/widgets/nodeloc/nodeloc_user_profile_page_test.dart test/architecture`：34 项通过。相关 Dart 文件定向 `dart analyze`：`No issues found!`；`git diff --check` 通过，仅有既有行尾提示。
- 临时本地探针 3 项通过：分页期间收到 `private:true`、401、403 均移除已显示列表并停止分页；已有记录时换号同步清空；这些探针文件已删除，不纳入正式测试。

## 待处理问题

### 429 缺少等待或提示

`NodeLocUserRecordsController._load` 只对 401/403 做专门处理，其他 `NodeLocApiException`（包括 429）进入通用错误状态。UI 仅显示通用加载失败并允许立即刷新/重试。传输层已从 `Retry-After` 解析时长，但记录控制器没有消费 `retryAfter`。

临时本地模拟返回 `429` 和 `Retry-After: 60`，控制器错误中保留 60 秒，但 `busy` 立即变为 false；再次调用 `refresh()` 立刻产生第二个请求。此问题没有自动重放请求，但不满足 F-01“限流有等待或提示”的验收要求（`workspace/<developer>/docs/nodeloc-api-replacement-tasks.md:25`）。建议后续在当前栏目显示等待时间并禁用重试，到期后由用户手动重试。

### 投票方向和真机范围未完成

非空 `/voted` 样本确认了记录身份和 `viewer_vote` 字段，但没有完整请求 URL 证明方向筛选参数。F-37 当前实现将 `/voted` 展示成合并的投票记录，验收清单要求的其他范围已覆盖，但赞同/反对独立筛选仍待接口契约。真机验收按计划后置。

## 测试证据改进

原有测试“游标透传且循环停止，隐私和拒绝响应清除之前的内容”在请求隐私/拒绝响应前先调用 `refresh()`，而 refresh 已经清空列表；原有换号用例也在发起挂起刷新前清空了旧列表。因此测试名对清理时序的表述强于原断言。临时探针补证了这两个时序，但建议把这些用例并入正式回归时明确断言分页请求发出前列表非空、分页响应后列表清空，以及切号前列表非空。

## 工作区边界

复盘期间没有修改功能实现、暂存或提交。工作区仍包含 F-37 未提交改动和其他已有改动；未触碰无关文件。
