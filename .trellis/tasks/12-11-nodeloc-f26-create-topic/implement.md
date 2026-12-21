# 实施计划

1. 增加创建主题请求/响应模型、校验函数和 `NodeLocCreateTopicService`，先写 service 定向测试固定 JSON 契约、登录态、201/held 与错误行为。
2. 增加 NodeLoc composer，接入节点详情、标签约束与 `LocalDraftStore` 本地草稿，写 widget 测试覆盖最少标签、非法标签、权限拒绝、服务端错误保留草稿、成功清理草稿。
3. 在 `NodeLocTopicsPage` 增加最小创建入口，并在成功后刷新/导航；保持现有主题与交互入口。
4. 按 `fluxdo-l10n` 流程只插入必要 ARB 文案并生成/校验本地化。
5. 运行最小验证：相关 Flutter tests、改动文件 analyze、`flutter test test/architecture`、l10n check（若涉及）、`git diff --check`。真机验证后置，并给出网页端人工验收步骤。
