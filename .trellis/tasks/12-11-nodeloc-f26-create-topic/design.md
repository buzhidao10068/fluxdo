# 设计

## 变更边界

F26 的行为应落在 NodeLoc 独立链路中，而不是给旧 `CreateTopicPage` 增加协议分支。旧页面依赖 Discourse category、远端草稿 sequence、featured link 与 post voting，继续复用会把旧协议语义带入 NodeLoc。

预计改动：

- `lib/services/nodeloc/`：新增创建主题 service 与响应模型/校验，负责登录会话、`POST /topics` 和返回解析。
- `lib/pages/`：新增 NodeLoc 发主题页面，读取节点详情、执行界面约束、管理本地草稿并提交。
- `lib/pages/nodeloc_topics_page.dart`：增加最小发主题入口，成功后刷新列表，必要时进入主题详情。
- `lib/l10n/modules/`：仅新增 F26 必需文案，保持现有视觉 token 与布局风格。
- `test/services/`、`test/pages/`：覆盖请求契约、校验、失败草稿、普通成功和 `held`。

明确不做：旧 Discourse composer 重构、F27 回复、生产 API 自动访问、真机验收、无关视觉调整。

## 服务层

新增 NodeLoc 创建主题 service：

- transport 必须带 `NodeLocSession`；调用时捕获当前 scope，且 `scope.userId` 必须非空。
- 在请求前后依靠 session/transport 的 scope 校验，避免旧会话响应污染新会话。
- `POST topics`，`expectedStatus: 201`，JSON 仅传 `node/title/raw/tags`。
- 返回模型保留 `held` 和可确认的主题 ID。解析只接受明确的正整数 ID 位置；未确认的响应形状不做猜测。

客户端校验独立成纯函数/值对象，便于 service/page 共用测试：

- `createTopic == false` 返回权限错误。
- `minTags` 检查去重后的标签数量。
- `tagsRestricted == true && tagOptions != null` 时检查每个标签都在选项中。
- permission 为 `null` 不阻断提交。

## 页面与草稿

新增独立 NodeLoc composer：

- 目标节点由调用方传入 slug/name；打开后拉取节点详情。
- 标题、正文和标签使用现有 Flutter 表单组件/Markdown editor，不引入新的主题颜色、字号、圆角或动效。
- 标签选择来自节点 `tag_options`；非受限节点允许输入自由标签。
- 使用 `LocalDraftStore` 保存纯本地草稿，draft key 进入 NodeLoc 命名空间并包含 node slug，避免与 Discourse `new_topic` 冲突；sequence 固定为本地值，不参与服务器同步。
- 自动保存发生在编辑变化与页面退出前；失败不删除草稿；只有成功（普通或 held）删除。

NodeLoc topics 页仅在已选节点且存在登录会话时提供创建入口。打开 composer 后：普通成功且有主题 ID 时进入详情；held 时只提示待审核；两种成功都刷新列表。

## 错误展示

优先显示 `NodeLocApiException.message`；若 `fields` 存在，则把字段错误转换为可读提示。客户端校验错误使用本地化文案。所有错误都不清空编辑器。
