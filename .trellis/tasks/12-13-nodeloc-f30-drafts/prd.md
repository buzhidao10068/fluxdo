# NodeLoc F30 个人草稿与冲突处理

## Goal

让已登录的 NodeLoc 用户在 FluxDO 中创建、继续编辑、恢复和删除个人云端草稿，同时保留本地自动保存作为独立恢复来源。并发修改时明确呈现冲突，避免静默覆盖另一设备的版本。

## Background and confirmed contracts

- F30 依赖 F19，覆盖 `GET /drafts`、`GET/PUT/DELETE /drafts/{key}` 和 `POST /drafts/{key}/conflict`；云端 revision 与本地自动保存状态分开管理，不迁移旧 `sequence` 协议。
- `GET /drafts` 返回 `drafts`、`lifetime_days`、`limit`、`warn_days`。列表项包含 key、任意 JSON `data`、`updated_at`、`revision`、`device`、`publish_at`、`conflict` 和 `expires_at`。
- `GET /drafts/{key}` 返回 `{ "draft": ... }`。
- 网页 PUT 样本确认请求体为 `{data, device, revision, force}`；`data` 是原样 JSON。正常保存使用 `force: false`，成功响应 `{revision, updated_at}`。
- 网页首次 PUT 样本使用 `new_topic:<随机标识>` key 和 `revision: 0`；成功响应 revision 为 1。客户端为每篇新主题草稿生成独立 `new_topic:<客户端唯一标识>` key，以便稳定恢复同一草稿，不与按节点复用的本地 key 混淆。
- 网页 DELETE 样本确认成功响应为 HTTP 204 No Content。
- 手工网页样本确认旧 revision 保存返回 HTTP 409，错误码为 `draft_conflict`，提示用户选择保留版本。
- 用户选择“电脑上的版本”时，网页发送 `POST /drafts/{key}/conflict`，body 为 `{"use":"held"}`；成功响应 `{revision, updated_at}`。
- 用户选择“保留这个”时，网页发送 `POST /drafts/{key}/conflict`，body 为 `{"use":"current"}`；成功响应 `{revision, updated_at}`。
- NodeLoc 新主题目前用本地 key `nodeloc:create_topic:<node>`，本地 `DraftData` 是 Discourse 特定模型，无法无损保存 NodeLoc 任意 JSON。
- 生产站 API 路径曾被 robots.txt 拒绝自动读取；协议证据仅采用用户提供的网页 Network 样本。

## Requirements

- NodeLoc 草稿使用独立、可无损往返的 JSON 数据模型；不得将云端 revision 填入旧 sequence。
- 只在当前登录账号会话范围内读写云草稿；账号切换时清除页面显示的旧账号数据，并丢弃旧会话的迟到响应。
- 支持云草稿列表、按 key 读取、创建/更新、删除和恢复进入编辑器；URL key 必须作为单一路径段正确编码。客户端 key 与网页各自创建的草稿独立，不假设二者自动共享。
- 编辑器继续本地自动保存。云端同步失败或冲突不得删除本地副本；云端保存确认不能覆盖较新的本地编辑。
- 409 `draft_conflict` 应转成明确的冲突状态，不得自动 force 覆盖。用户确认选择后才能调用冲突处理接口。
- 已确认冲突解决选择“用电脑上这个版本”映射为 `use: "held"`，选择“保留这个”映射为 `use: "current"`；两者均须用户明确选择。
- 保留 NodeLoc 网页返回的数据字段，包括尚未被 Flutter 编辑器理解的字段。

## Acceptance Criteria

- [ ] 服务能解析草稿列表与单条 `{draft}` 响应，并无损保留任意嵌套 `data`、nullable 元信息和 revision。
- [ ] 网络测试验证列表、按 key GET、PUT 请求字段及 revision 回执、DELETE、路径 key 编码、账号隔离和旧会话迟到响应丢弃。
- [ ] 编辑流程从云端恢复草稿，后续本地自动保存仍可用；云端失败时本地内容可恢复。
- [ ] 409 `draft_conflict` 显示冲突并提供“用电脑上这个版本”和“保留这个”两种明确选择；分别发送 `use: "held"`、`use: "current"`，处理后更新云端 revision。
- [ ] 首次创建使用 revision 0、成功后记录服务端 revision；DELETE 接受 204 空响应。
- [ ] 定向服务与页面测试通过；真机验证推迟，网页端 Network 样本仅作站点接口契约证据。

## Out of scope

- 不在没有用户确认的情况下 force 覆盖服务器版本。
- 不把 Discourse 草稿列表或 sequence 同步协议复用于 NodeLoc。
- 按用户要求推迟真机验证。

## Deferred validation

- 维护者已确认客户端生成的唯一 `new_topic:<32位标识>` key 可由首次 PUT（revision 0、force false）创建，返回 HTTP 200、revision 1；随后 DELETE 返回 HTTP 204 空响应，临时草稿已清理。
- FluxDO 客户端实际界面与 Bearer 会话端到端验收仍待完成；真机验证按要求推迟。
