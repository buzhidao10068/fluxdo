# 实施计划

1. 已确认 DELETE 为 204、首次网页 PUT revision 0→1、两种 conflict use（held/current）。实现稳定的 `new_topic:<客户端唯一标识>` key；将服务端是否接受此 key 作为网页端首要验收项，失败时保留本地草稿。
2. 设计 NodeLoc 任意 JSON draft 本地持久化，避免变更旧 DraftData/sequence 语义；实现不可变云草稿模型与 NodeLoc 草稿 API service。
3. 先写 service tests：GET list/item、PUT revision 0 创建和更新、DELETE 204、conflict `use: held/current`、409、URI key 编码、身份切换/迟到响应、任意嵌套 data。
4. 接入 F26 新主题编辑页：分离本地和云端状态，处理 key 关联与恢复、debounced 保存、内容快照竞态、会话切换、失败保底和显式冲突选择；为未确认的冲突选择不发送请求。
5. 增加必要 l10n 文案与页面 tests；仅更新 F30 替换任务文档中已有证据且完成的验收项。
6. 运行定向 service/page tests、改动文件 analyze、`flutter test test/architecture`、l10n check（若有 ARB）、`git diff --check`。检查工作区 diff，保留他人预存更改，不暂存或覆盖无关文件。
7. 给出网页端 Network 验证路径；真机验证推迟。未确认的 API 细节在结果中明确标注，不能将 F30 全部验收勾选。

## 风险与回退点

- API 是否接受客户端生成的云端 key 未确认；网页端验收前存在自动云端创建失败风险，但本地草稿仍可恢复。冲突 use 值已有两种网页实测证据。
- NodeLoc data 有动态业务字段，必须任意 JSON 保真；不要借用会裁剪字段的 Discourse DraftData。
- 页面正在 `LocalDraftStore` 用途中的 F26 文件；小步修改，仅替换草稿协调逻辑并保留发帖行为。
- 云端写入始终带 revision 且默认 `force:false`；冲突处理必须由用户操作触发。
