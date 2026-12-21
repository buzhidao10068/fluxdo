# F-31 实施与验证

## 开始前

- [ ] 确认维护者认可账号页入口、列表信息和帖子开关位置及实施范围，随后启动 Trellis 任务。
- [ ] 核对工作区现有修改，尤其是已有变动的 `workspace/<developer>/docs/nodeloc-api-replacement-tasks.md`。仅补充 F-31 对应证据。

## 顺序

1. 编写合成列表样本及服务测试，区分收藏、帖子、主题、楼层和游标。覆盖无登录、204、异常格式、403、404 和会话切换。
2. 实现收藏模型和服务，接入详情 `viewer_bookmarked` 解析并保留老样本兼容性。
3. 实现分页控制器和详情开关。用延迟响应测试连点、刷新竞态、服务端状态不一致、回读失败、跨页楼层保留、退出和换号。
4. 接入登录账号页、列表、详情和四语文案。验证无回复权限时的开关、未登录隐藏、列表定位、返回刷新、空态与实际重试操作。
5. 执行定向验证，更新任务清单，不修改无关文件。详情控制器需重点回归既有翻页、合并主题和回复处理。回退时先移除两个界面入口，再撤销本任务独有的模型和服务改动。

## 验证

- 运行 `just l10n` 和 `just l10n-check`。使用仓库配置的 Flutter 执行 `flutter test`，覆盖新增收藏测试以及 `test/widgets/nodeloc_auth_page_test.dart`、`test/services/nodeloc/nodeloc_topic_reply_controller_test.dart`、`test/widgets/nodeloc_startup_test.dart` 相关用例。
- 对变更的 Dart 文件运行 `flutter analyze`，执行 `flutter test test/architecture` 与 `git diff --check`。记录阻塞或既有失败，不默认完整构建。
- 已获得网页首屏样本。需要进一步网页验证时，另行提出用浏览器核对下一页及可撤销的收藏操作。遇到需要用户操作或 robots.txt 拒绝即停止说明。推迟真机验证，不把自动化结果记为线上或真机通过。
