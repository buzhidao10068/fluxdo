# NodeLoc F31 收藏列表与帖子收藏

## 目标

登录用户可以收藏或取消收藏某个具体帖子，并从自己的收藏列表找回该楼层。切换账号后只展示当前账号的收藏。

## 已确认的依据

- `workspace/<developer>/docs/nodeloc-api-replacement-tasks.md:430` 的 F-31 依赖 F-19 和 F-11，接口差异见 `workspace/<developer>/docs/nodeloc-api-differences.md:68`。
- [NodeLoc 发布接口文档](https://docs.nodeloc.com/api-reference/v1/routes/publishing)列出三个需登录的接口。`GET /api/v1/bookmarks` 支持 `before` 和 `limit`，成功响应含 `bookmarks` 和 `next_before`。`PUT` 和 `DELETE /api/v1/posts/{id}/bookmark` 成功返回 204，无响应正文。
- 用户提供的 `GET /api/v1/bookmarks?limit=1` 网页样本确认 `id` 为收藏记录标识，`post_id` 为操作目标，`topic_id` 和 `post_number` 指向主题与楼层。非空 `next_before` 为整数。条目还含 `author`、`topic_title`、`created_at` 和 `html`。
- `test/fixtures/nodeloc_authenticated_topic.json:37` 展示帖子级 `viewer_bookmarked` 布尔值。现有详情页支持从指定楼层打开。

## 需求

- 在 `NodeLocAuthPage` 登录后的账号操作区提供「我的收藏」。列表显示主题标题、作者和楼层号，点击进入详情。在 `NodeLocTopicDetailPage` 主帖和各回复操作区提供收藏开关，独立于回复权限。未登录时隐藏入口和开关。
- 支持列表首屏、空态、刷新、继续加载、失败重试和打开收藏所在楼层。翻页沿用服务端返回的游标。
- 同一帖子操作期间抑制重复请求。写入后依据服务端状态核对详情与列表，避免丢失当前楼层。给出无权限、帖子已删除和请求失败的反馈。
- 会话变化时清空旧账号内容，丢弃旧请求返回的列表、操作结果和错误。

## 验收条件

- [ ] 用帖子 ID、主题 ID、楼层号各不相同的样本验证写入路径和跳转目标。同一主题的不同帖子能独立收藏与取消。
- [ ] 验证空列表、多页、末页、失败后重试和刷新。重复记录不重显，游标循环不重复加载。收藏与取消后返回列表，内容与服务端一致。
- [ ] 快速重复点击同一帖子只触发一次在途写请求。处理 204 空响应，回读状态与预期不符时以服务端为准。
- [ ] 无权限、已删除及回读失败均不会误报成功。请求途中及已展示后切换账号或退出均不会泄露旧账号数据。
- [ ] 分别记录自动化、网页和真机验证结果。真机验证按用户要求推迟。

## 范围外

收藏提醒、笔记、批量操作、节点收藏和聊天书签。保留旧站代码边界，NodeLoc 收藏不调用旧站书签接口。
