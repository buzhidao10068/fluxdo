# 设计

## 变更边界

F30 接入 NodeLoc 独立云草稿链路，在现有 F26 新主题编辑流程中增加云端恢复、同步与冲突状态。旧 Discourse `Draft`、本地 `sequence`、同步控制器均不作为 NodeLoc wire model 使用。

预计改动：

- `lib/models/`：增加 NodeLoc 草稿与任意 JSON data 模型，完整保留未识别字段。
- `lib/services/nodeloc/`：新增草稿 API service，负责列表、读取、PUT、DELETE、冲突解决、状态码与 revision 更新。
- `lib/pages/nodeloc_create_topic_page.dart`：将云草稿与本地快照作为分开的恢复/保存层，提供冲突选择；不重构其他编辑器。
- `lib/l10n/modules/`：增加必要的冲突、云同步状态文案。
- `test/services/nodeloc/`、`test/pages/`：覆盖 API 契约、会话隔离、保存竞争、冲突以及页面恢复行为。
- `workspace/<developer>/docs/nodeloc-api-replacement-tasks.md`：只更新 F30 验收记录，且仅当相应行为实测通过。

明确不做：旧 Discourse 草稿协议迁移、回复编辑器草稿接入（当前 F27 回复页没有自动草稿）、真机验证、猜测未确认的 NodeLoc 协议行为、生产站自动 API 探测。

## 数据模型与 API 服务

- `NodeLocDraft.data` 使用深度不可变的 JSON map（支持 null、bool、number、string、array、object），而不是 `DraftData`，确保 game、poll 及未来字段往返不丢失。
- 单条响应读取 `{draft: ...}`；列表读取 `drafts` 和保留的策略元信息。保留 `key/revision/device/updated_at/publish_at/conflict/expires_at`。
- 将 key 编码为一个 URI 路径段，避免冒号等字符影响路由。
- 每篇新主题草稿生成一次 `new_topic:<客户端唯一标识>` key 并持久关联，首次保存传 `revision: 0`、`force:false`。网页样本确认该 key 形状和 revision 规则，但服务端是否接受客户端生成 key 仍需网页端验收；若拒绝则保留本地草稿并显示错误。
- 所有请求接收发起时 `NodeLocSessionScope` 并验证已登录；跨 await 由 transport/session 丢弃旧身份的返回。
- PUT 显式传 `data/device/revision/force`；一般同步使用 `force:false`。成功回执更新 server revision 与 updatedAt。409 且 code 为 `draft_conflict` 转为冲突结果/异常，不自动重试或 force。
- 手工样本确认“用电脑上这个版本”调用 POST conflict body `{"use":"held"}`，“保留这个”调用 `{"use":"current"}`。两者成功的 revision 回执更新服务状态；只能由明确的用户选择触发。
- DELETE 成功状态为 204 No Content，使用 transport 的 expected-status 204，成功空响应不做 JSON 解码。

## 编辑页面与本地持久化

- 页面进入时，登录态下按 NodeLoc key 读取云草稿；恢复过程捕获账号 scope，账号切换清除云内容并取消旧结果。
- 保留 `LocalDraftStore` 的本地自动保存，并将 NodeLoc 任意 JSON 持久化到独立 store/record，避免 `DraftData` 字段裁剪。云 revision 不写入本地 sequence。
- key 需要稳定关联客户端创建的云草稿与节点编辑上下文；禁止假定当前 `nodeloc:create_topic:<node>` 本地 key 等于服务器 key。客户端 key 使用已观察到的 `new_topic:<随机标识>` 形式，首次 PUT 能否接受作为网页端验收项。
- 云端加载与本地快照冲突时显式保留两个版本供用户选择，不静默覆盖。本地变更在网络失败时仍能恢复。
- PUT 成功只确认提交时同一份本地内容；如果输入在 await 期间更新，不能将较新本地内容标为已同步。
- 删除云草稿不隐式删除本地恢复数据；成功发布后仅按一致内容清理本地缓存。

## 失败与冲突处理

- `draft_conflict` 显示明确的两版本选择 UI，任何选择必须由用户触发。
- “用电脑上这个版本”使用 `use: held`，“保留这个”使用 `use: current`。
- 网络错误、权限错误和协议异常均保留本地快照与编辑器内容。
- 草稿列表、详情或同步结果仅在会话仍为当前账号时展示。

## 验证

- service 定向单测验证序列化、任意 JSON 往返、各路由、路径编码、请求 body、revision 递增、409 处理与 scope 失效。
- 页面测试验证云端恢复、本地保底、编辑过程中账号切换、同步失败、本地输入竞态及冲突不自动覆盖。
- 运行涉及的 NodeLoc service/page 定向测试、对应文件 analyze、architecture tests、l10n check 与 `git diff --check`。真机按用户要求后置；提供网页 Network 手动验证步骤。
