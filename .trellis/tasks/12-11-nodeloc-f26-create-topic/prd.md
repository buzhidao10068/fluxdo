# NodeLoc F26 发起主题

## Goal

接入 NodeLoc 原生 `POST /topics` 发起主题能力。提交前使用节点详情中的 `posting` 与 `permissions` 做客户端约束，服务端仍作为最终裁决；提交失败时保留本地草稿；成功处理 `201` 与 `held` 待审核状态。

## Requirements

- 请求必须使用 JSON，字段仅包含 `node`（slug）、`title`、`raw`、`tags`。
- 不再通过旧 Discourse `POST /posts.json` 发主题，不提交 category ID、`draft_key`、`draft_sequence`、featured link、post voting 或 archetype。
- 发主题前读取节点详情，使用 `permissions.create_topic`、`posting.min_tags`、`posting.tag_options`、`posting.tags_restricted` 做界面侧校验。
- `permissions.create_topic == false` 时阻止提交；权限缺失时不自行推断为允许或拒绝，允许服务端最终裁决。
- `tags_restricted == true` 且服务端提供 `tag_options` 时，只允许提交选项内标签；不维护硬编码标签白名单。
- 服务端返回字段错误、最少标签错误、非法标签错误、权限不足或其他提交失败时，标题、正文和标签保持可继续编辑，并保留本地草稿。
- `201` 成功后清理对应本地草稿。若响应表示 `held`，显示待审核结果；只有获得可确认的主题 ID 时才跳转主题详情。
- NodeLoc composer 只使用本地草稿，不接入旧 Discourse 远端草稿 sequence 回写。
- 真机验证后置；本任务不主动访问生产站点 API。

## Acceptance Criteria

- [ ] 允许发帖的节点可构造并发送 `POST /topics`，请求体不含旧 category ID 或 Discourse draft 字段。
- [ ] 最少标签不足在客户端被拦截，草稿不丢失。
- [ ] 受限标签节点选择非法标签时在客户端被拦截；服务端字段错误也能保留草稿并显示失败信息。
- [ ] 明确无发主题权限的节点被客户端阻止；权限未知仍由服务端裁决。
- [ ] `201` 普通成功清理草稿并刷新列表/打开可确认的主题。
- [ ] `held` 待审核成功清理草稿并提示待审核，不把它当普通失败。
- [ ] NodeLoc 发主题链路不调用旧 `POST /posts.json`，也不使用 category ID 提交。
- [ ] 定向 service/page 测试和相关 analyze 通过；真机验收明确后置。

## Notes

- 最小行为缺口：NodeLoc 首页目前只能浏览，发主题入口仍属于旧 Discourse composer，协议和数据模型均不匹配。
- 本任务不实现 F27 回复、不重构旧 Discourse composer、不做视觉重设计、不自动探测生产 API。
