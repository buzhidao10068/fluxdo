# FluxDO 与 NodeLoc 社区 API v1 的差异

**不能只换域名。** FluxDO 直接消费 Linux.do 的 Discourse 接口和网页会话；NodeLoc 有能支撑首页、节点目录、主题详情和发布的接口，但使用自己的会话、字段、权限和分页规则。迁移时可以保留 Flutter 页面和通用组件，为 NodeLoc 单独接入数据层；帖子 HTML 渲染能否直接复用，需要用 NodeLoc 样本验证。

## 对照范围

- **FluxDO**：以仓库提交 `8cf5cf29` 的站点请求为基线。主入口是 [DiscourseService](../../lib/services/discourse/discourse_service.dart)；另纳入直接影响站点功能的网页预加载、会话、消息轮询和 Linux.do 集成。表中按功能归并同类调用，静态资源、用户输入的外部链接和第三方服务不计为社区 API。
- **NodeLoc**：以 [社区 API v1 概览](https://docs.nodeloc.com/api-reference/v1/overview)和[路由索引](https://docs.nodeloc.com/api-reference/v1/routes)为准。索引标明源码版本 `80aae9a`，列出 426 个操作、346 个路径模板。这个数字是文档覆盖范围，不是客户端的迁移清单。表中的 NodeLoc 路径都相对于 `https://www.nodeloc.com/api/v1`；FluxDO 路径相对于 `https://linux.do`。
- **标记**：**对应**表示功能有明确端点，仍需适配协议；**部分**表示只覆盖一部分流程或操作语义不同；**未列出**表示官方 v1 索引未给出等价接口，不代表站点网页一定没有该功能；**待确认**表示有候选端点，但文档不足以确定请求或行为是否能满足现有功能。下文是源码和文档对照，不包含线上 API 实测。

## 共同协议差异

| 关注点 | FluxDO 当前做法 | NodeLoc v1 接入约定 |
| --- | --- | --- |
| 会话 | 依赖 Discourse 网页 Cookie 和 CSRF；也有 User API Key 授权及会话恢复流程。 | 原生客户端用 `Authorization: Bearer <session_token>`，令牌保存在系统安全存储。不要混带 `nl_session` Cookie：有非空 Cookie 时服务端优先使用它，即使它已过期。普通原生请求无需额外 CSRF 令牌；会话创建后有效 60 天，日常活动不续期。 |
| 请求、响应与错误 | 写操作混用表单和 JSON；例如回帖使用表单编码，并处理 `errors`、`action=enqueued` 和 `draft_sequence`。 | 多数写操作发送明确字段的 JSON，标准解码器拒绝未知字段，请求体上限 1 MiB；上传用 multipart。返回体按接口解析，`204` 无响应体。按 HTTP 状态和 `error.code` 分支，用 `error.fields` 展示字段错误；限流按 `Retry-After` 等待。 |
| 翻页 | 列表常用 `page`、`topic_list.more_topics_url`；详情有 `post_stream.stream` 和 `post_ids[]`，各功能另有偏移量和锚点。 | 按端点传回 `next_cursor`、`next_offset`、`next_after`、`next_before` 或 `next_page`，同时保持筛选和排序不变。末页可能返回 `null` 或省略字段，不能统一假设 `page + 1`。 |
| 标识与权限 | 分区请求常用分类数字 ID、slug 或父分类路径；帖子 ID 与楼层号分别使用；界面依赖 Discourse 的站点配置与各资源的权限字段。 | Node 路由及发布使用 `slug`，节点仍有 `id` / `parent_id`；主题 ID、帖子 ID、楼层号、聊天会话 ID、消息 ID 各有不同用途。公开接口仍按读者过滤，列表可见不保证正文可读。写入前读取相应权限，写入时仍以服务端判定为准。缓存需区分匿名和登录账号，避免把受限内容显示给其他读者。 |

## 账号与设备

依据：[账号与设备路由](https://docs.nodeloc.com/api-reference/v1/routes/identity)、[账号与会话](https://docs.nodeloc.com/api-reference/v1/accounts)、[显示头衔](https://docs.nodeloc.com/api-reference/v1/display-titles)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 登录、当前用户、退出 | [登录](../../lib/services/discourse/_login.dart) `POST /session.json`、`POST /hcaptcha/create.json`；[会话](../../lib/services/discourse/_auth.dart) `GET /session/current.json`、`DELETE /session/{username}`；[User API Key](../../lib/services/user_api_key_service.dart) `/user-api-key/*`、`/session/otp/{token}`。 | **对应**：`POST /auth/login`、`GET /me`、`POST /auth/logout`；客户端读取登录返回的 `token` 并发送 Bearer，`GET /me` 取 `user`，退出返回 `204`。用 `GET /auth/captcha` 获取实际验证配置；同一登录接口处理 `code` 和 `captcha`，区分 `second_factor_required`、`captcha_required`、`invalid_credentials` 和受保护接口的 `unauthorized`。Discourse 的 User API Key/OTP 恢复在 NodeLoc 没有等价流程。 |
| 网页授权登录 | [旧站授权登录](../../lib/services/user_api_key_login_flow.dart)使用 Discourse `/user-api-key/new` 授权。 | **部分**：内嵌窗口截获 `nodeloc://auth`，以 PKCE 调用 `POST /auth/app/exchange` 换社区 `user` / `token`；窗口联调待验收。当前没有独立系统浏览器回调支持，不注册官方协议。开放登录的 OAuth access token 不等于社区会话，详见下方契约。 |
| 个人资料、账号与偏好 | [资料](../../lib/services/discourse/_users.dart) `GET /u/{username}.json`、`/card.json`、`/summary.json`；[偏好](../../lib/services/discourse/_preferences.dart) `/u/{username}.json`、`/u/{username}/preferences/*`、`/user-status.json`、`/u/*second_factor*` 等。 | **部分**：`GET /users/{username}` 返回 `user`、`stats`，隐私设置可省略段位字段；`GET/PUT /me`、`GET /me/account`、`GET/PUT /me/settings`、`/me/status`、`/me/sessions`、`/me/two-factor`、`POST /me/reauth` 分别承接相关能力。`PUT /me` 写 `bio`、读 `bio_raw`，省略资料字段可能清空，不能当成旧版局部更新。通知偏好、头像与头衔需按新模型；旧 API Key 管理、置顶个人主题及日历订阅未找到等价路由。 |
| 用户组、邀请与导出 | [群组](../../lib/services/discourse/_groups.dart) `GET /groups.json`、`/g/{name}.json`、`/g/{name}/members.json` 和加入、退出、组活动；[邀请](../../lib/services/discourse/_users.dart) `GET /u/{username}/invited/pending`、`POST /invites`；[设置](../../lib/services/discourse/_preferences.dart) `/export_csv/export_entity.json`。 | **部分**：只读接入 `GET /groups`、`GET /groups/{name}`、`GET /groups/{name}/members`，成员列表用 `page` 和 `more`；用户组加入、申请、退出以及组活动、提及、权限和组主题不纳入当前客户端范围。邀请通过 `GET /invites`、`GET /invites/me` 分别读取列表和个人概览；仅在 `can_change: true` 时通过 `GET /invites/code/check` 检查可用性，再用 `PUT /invites/code` 更新自定义码。过期时间和撤销状态只读，不开放创建、设置过期或撤销。导出为 `GET/POST /me/export` 和 `GET /me/export/{id}/download`，下载格式为 ZIP。 |

`GET /mobile/flags`、`GET /mobile/update`、`/mobile/devices`、新手任务和显示头衔选择属于 NodeLoc 能力。注册设备前先确认第三方客户端能否获得适用的推送配置；`/mobile/update` 不应直接接管第三方客户端版本发布。头衔样式应读取 `title_style` / `author_title_style`；站点已有段位展示且来源为 `tier` 时，避免重复展示。

### 应用登录交换

依据：[账号与认证](https://docs.nodeloc.com/api-reference/v1/accounts)、[官方 Android 授权实现](https://github.com/nodeloc/nodeloc-android/tree/bf80170cb177914d4528c0693572b521f4eb0eab)、站点维护者对固定 `nodeloc://` 回调的确认，以及维护者手动验证的应用交换结果。

网站授权入口是 `/login?app=android&redirect_uri=nodeloc://auth&code_challenge=...`。`app=android` 是现有服务端协议参数，桌面窗口也使用它。客户端生成 32 字节安全随机 verifier，发送其 SHA-256 的 Base64URL challenge，并附 `code_challenge_method=S256` 和随机 `state`。提供商选择交给网站登录页，`apple_native` 不代表桌面支持原生 Apple 登录。

网站通过 `/app-login` 返回固定 `nodeloc://auth?code=...`，目前忽略独立回调地址且未回传 `state`。内嵌登录只消费当前窗口的回调；普通导航必须为主框架，Windows 外部协议事件还需确认发起源是本站。回调严格匹配协议与目标，拒绝用户信息、端口、额外路径、片段、重复或空 code、错误或重复 state。缺失 state 只在这个内嵌流程内兼容，不能把该规则用于操作系统任意深链。

单个控制器同时只允许一个认证操作。verifier 仅在内存中保留，取消、窗口失败或 15 分钟超时后失效，收到回调先消耗尝试再兑换。服务端 code 的两分钟有效期独立于客户端等待窗口的时限。兑换失败不自动重试，也不重放旧 code；重新登录必须生成新 verifier。请求发送 `{code, code_verifier, device}`，使用匿名 API transport，不携带网页 Cookie、已有 Bearer 或旧站 CSRF。返回的用户和 token 共用密码登录的安全存储流程，存储成功后才发布登录身份；恢复时仍通过 `/me` 验证。

窗口使用临时 Cookie 环境，不读取、同步或向系统浏览器导出 Cookie；重新打开通常需要再次登录。退出社区 Bearer 会话也不等于退出系统浏览器的网站会话。新窗口与外部协议不交给系统，部分提供商会因此无法完成登录；不能承诺 Google、Apple、Telegram 等全部可用。WebView 默认 URL 调试日志关闭，避免记录授权码。Windows 复用现有 WebView2 environment，不销毁进程级环境。

保留授权协议与窗口启动逻辑的分离，以便服务端支持第三方独立回调后接入系统浏览器。当前不提供会跳入官方 App 的系统浏览器入口，也不注册或抢占 `nodeloc://`。普通网页无法接收此自定义协议回调，因此浏览器控制台只能验证 API 交换，不能替代内嵌窗口联调。若 CSP 在窗口拦截前阻止自定义协议导航，需要站点调整回调支持；客户端不移除 CSP、不读取授权页面里的凭据作为绕过手段。

## Node 与频道

依据：[Node 与频道路由](https://docs.nodeloc.com/api-reference/v1/routes/nodes)、[节点、主题与回复](https://docs.nodeloc.com/api-reference/v1/content)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 分类目录、详情和列表 | [分类](../../lib/services/discourse/_categories.dart) `GET /site.json`、`GET /c/{id}/show.json`；[主题列表](../../lib/services/discourse/_topics.dart) `GET /c/{slug}.json` 及含分类 ID、父分类的筛选路径。 | **对应**：`GET /nodes` 返回 `nodes`，支持 `q`，可用 `cursor`/`next_cursor` 或 `page`/`next_page`，两种分页不要混用。`GET /nodes/{slug}` 返回 `node`、`posting`、`rules` 和 `permissions`；分区主题走 `GET /topics?node={slug}`。不能从同一个响应沿用 `/site.json` 的分类、标签和全站设置。 |
| 分类订阅 | [分类](../../lib/services/discourse/_categories.dart) `POST /category/{id}/notifications`，发送数字 `notification_level`。 | **部分**：`PUT /nodes/{slug}/notification` 接受字符串 `level`，返回 `level`、`muted`；取值及各级通知的实际行为需核实。加入、收藏、屏蔽是独立状态，分别用 `/nodes/{slug}/membership`、`/favorite`、`/block`，不能从旧通知等级直接推断。 |

NodeLoc 另有节点推荐、广场、入组审批、节点版主、访问规则、模板、挂件与外部频道绑定。这些功能不属于普通分类浏览；`/nodes/{slug}/channels` 管的是节点外部内容源绑定，不等于站内 `/chat/channels/{id}`。

## 主题与帖子

依据：[主题与帖子路由](https://docs.nodeloc.com/api-reference/v1/routes/publishing)、[节点、主题与回复](https://docs.nodeloc.com/api-reference/v1/content)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 首页、热门和筛选 | [列表](../../lib/services/discourse/_topics.dart) `GET /latest.json`、`/hot.json`、`/top.json`、`/new.json`、`/unread.json`、`/unseen.json` 及分类或标签列表，含多标签、`period` 和 `topic_ids` 查询。 | **部分**：`GET /topics` 返回 `topics`，默认按最后活动；`sort=fresh` 按发帖时间，两者用 `next_cursor`；`sort=hot` / `rising` 用 `next_offset`。支持 `node`、`tag`，另有 `joined`、`featured`；未列出与 Discourse 新帖、未读、未见、周期 Top、多标签交集或按 ID 批取一一对应的查询。 |
| 详情、楼层和嵌套回复 | [主题](../../lib/services/discourse/_topics.dart) `GET /t/{id}.json`、`/t/{id}/{postNumber}.json`、`/t/{id}/posts.json`；[帖子](../../lib/services/discourse/_posts.dart) `GET /posts/{id}.json`、`/posts/by_number/{topicId}/{postNumber}`、`/reply-history`、`/replies`、`/reply-ids.json`；[嵌套](../../lib/services/discourse/_nested.dart) `GET /n/topic/{id}...`。 | **部分**：`GET /topics/{id}` 返回 `topic`、`posts`、`permissions`、`next_after`；按楼层用 `after` 分页，`html` 对应渲染正文，首楼和回复不再从旧 `post_stream` 取。`GET /topics/{id}/replies` 排除首帖和系统记录、可排序并用 `next_offset`；`GET /topics/{id}/thread` 支持子树查询。未列出旧版按帖子 ID 任意批取及通用单帖详情的等价接口；深链楼层、缺楼层、受限正文和主题合并跳转需验证。 |
| 发主题、回复与编辑 | [发主题](../../lib/services/discourse/_topics.dart)、[回复](../../lib/services/discourse/_posts.dart) `POST /posts.json`；编辑 `PUT /posts/{id}.json`、`PUT /t/-/{id}.json`；删除 `DELETE /posts/{id}.json`。 | **对应**：`POST /topics` 传 `node`（slug）、`title`、`raw`、`tags`，`POST /topics/{id}/posts` 传 `raw` 和可选 `reply_to_post_number`。检查节点 `posting.min_tags` / `tag_options` 和 `permissions`；成功 `201`，`held` 表示待审核。编辑为 `PATCH /posts/{id}`，删除区分 `DELETE /posts/{id}` 与 `DELETE /topics/{id}`，返回 `204`。不要复用旧表单或回复的 `draft_sequence` 回写逻辑。 |
| 草稿、预览和修订 | [草稿](../../lib/services/discourse/_drafts.dart) `GET/POST /drafts.json`、`GET/DELETE /drafts/{key}.json`；[修订](../../lib/services/discourse/_revisions.dart) `GET /posts/{id}/revisions/{revision}.json` 及隐藏、显示、还原和永久删除；[正文](../../lib/services/discourse/_posts.dart) `GET /posts/{id}/cooked.json`。 | **部分**：`GET /drafts`、`GET/PUT/DELETE /drafts/{key}`，草稿保存用 JSON `data`、`device`、`revision`、`force`，另有 `POST /drafts/{key}/conflict`，不能透传旧版 `sequence`。`POST /preview` 返回 Markdown 转换后的 `html`；`GET /posts/{id}/raw` 读原文。`GET /posts/{id}/revisions`、`POST /posts/{id}/revisions/{n}/restore` 可承接查看和还原；旧版逐条管理动作未见完整对应。 |
| 收藏、标签与阅读 | [收藏与标签](../../lib/services/discourse/_categories.dart)、[帖子操作](../../lib/services/discourse/_posts.dart)、[阅读](../../lib/services/discourse/_presence.dart) `/bookmarks.json`、`/bookmarks/{id}.json`、`/bookmarks/bulk.json`、`/tags.json`、`/tag/{name}/notifications.json`、`/topics/timings`、`/read.json`，另有主题重置和批量操作。 | **部分**：`PUT/DELETE /posts/{id}/bookmark` 操作帖子，列表 `GET /bookmarks` 用 `before`；笔记、提醒和批量移除是独立操作，聊天书签没有明确等价项。标签走 `GET /tags`、`GET /nodes/{slug}/tags`、`PUT/DELETE /tags/{name}/follow`，二态关注不能照搬原通知等级。`PUT /topics/{id}/read` 接受 `post_number`、`seconds`、`end`；`GET /history` 是浏览历史，不能用来重现未读和批量清除逻辑。 |
| 赞、采纳、投票、用户活动 | [操作](../../lib/services/discourse/_posts.dart) `/post_actions`、`/discourse-reactions/*`、`/solution/*`、`/discourse-boosts/*`；[投票](../../lib/services/discourse/_voting.dart) `/polls/vote`、`/voting/*`、`/post_voting/*`；[用户](../../lib/services/discourse/_users.dart) `/user_actions.json`、`/topics/created-by/{username}.json` 和按人查询反应、投票、解答。 | **部分**：帖子投票只有赞同和反对，`PUT /posts/{id}/vote` 返回 `viewer_vote`，请求及撤回规则见 [F-34](nodeloc-api-replacement-tasks.md#f-34--帖子投票与能量值)。`PUT /posts/{id}/accepted` 用 `accepted` 布尔值；`GET /posts/{id}/polls`、`PUT /polls/{id}/votes` 以投票 ID 和 `option_ids` 操作。不把 Boost 当作 NodeLoc 投票或能量打赏。`GET /users/{username}/activity`、`/posts`、`/topics`、`/voted` 可覆盖部分活动，但分页和隐私规则各自定义。 |

节点置顶、主题状态、合并、转发、标签组、表情包和视频流均有独立接口。对于带 `404 merged` 的旧主题链接，读 `error.merged_into.topic_id` 和 `post_number`，不要只当资源不存在处理。

## 搜索与信息流

依据：[搜索与信息流路由](https://docs.nodeloc.com/api-reference/v1/routes/discovery)、[搜索、上传与通知](https://docs.nodeloc.com/api-reference/v1/client-workflows)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 搜索、补全和提及 | [搜索](../../lib/services/discourse/_search.dart) `GET /search.json`、`/u/search/users`、`/tags/filter/search`、`/composer/mentions`、`/u/recent-searches.json`；语义搜索 `/discourse-ai/embeddings/semantic-search`。 | **部分**：`GET /search` 按 `q`、`type`、`node` 查询，返回类型分组数组；`all` 是预览，完整翻页使用对应类型；用 `has_more` / `next_page`，`page` 从 1 起，帖子和主题还可用 `offset` / `limit`。`GET /search/suggest`、登录态 `GET /mention-candidates` 和 `GET /tags` 可替代部分补全。搜索语法、云端历史、语义检索和旧搜索筛选不能直接映射。 |
| 上传、头像与附件 | [上传](../../lib/services/discourse/_uploads.dart) `POST /uploads.json`、`POST /uploads/lookup-urls`；[偏好](../../lib/services/discourse/_preferences.dart) 头像选择 `/u/{username}/preferences/avatar/pick`。 | **对应**：`POST /uploads` 发送 multipart `file`，附件再加 `kind=attachment` 且需 `uploads.attach` 权限。单文件上限 15 MiB，成功 `201` 返回 `upload`，使用以站点为基准解析的 `upload.url`，不用 Discourse 的上传短链回查。头像用 `PUT /me/avatar` 提交 `upload_id`；封面有独立接口。媒体预览和旧短链无需照搬。 |
| 网页引导、链接预览与点击 | [网页预加载](../../lib/services/preloaded_data_service.dart)从站点 HTML 读取内嵌配置和首屏数据；[Onebox](../../lib/services/discourse/_onebox.dart) `GET /onebox`、`/inline-onebox`；[链接](../../lib/services/discourse/_posts.dart) `POST /clicks/track`。 | **部分**：没有 `/site.json` 或预载 HTML 的等价契约，应按需读取 `/sidebar-links`、`/permissions`、`/announcements/home` 等。`GET /link-previews` 接受 1–20 个 `url` 查询参数，返回 `previews`，不复用 Onebox HTML 响应。`POST /link-clicks` 是独立的点击记录协议，不照搬旧上报行为。 |

`GET /feed/personal`、`/custom-feeds`、`/live/topics`、`/l10n/*`、`POST /posts/{id}/translation` 和独立视频接口属于可按需求接入的能力。`/live/topics` 提供增量提示，不能当成通用实时消息总线或按主题 ID 批量取详情的替代品。

## 消息与社区互动

依据：[消息与社区互动路由](https://docs.nodeloc.com/api-reference/v1/routes/participation)、[私信与聊天](https://docs.nodeloc.com/api-reference/v1/inbox)、[搜索、上传与通知](https://docs.nodeloc.com/api-reference/v1/client-workflows)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 通知和实时更新 | [通知](../../lib/services/discourse/_notifications.dart) `GET /notifications`、`PUT /notifications/mark-read`；[轮询](../../lib/services/message_bus_service.dart) `POST /message-bus/{clientId}/poll`。 | **部分**：`GET /notifications` 用 `filter` 和 `before`，返回 `notifications`、`unread`、`next_before`；通知分组读 `kind`。`POST /notifications/read` 传 `id`、`up_to_id` 或空对象，实现单条、截至某条或全读，返回 `204`，并无旧 `dismiss_types` 的等价参数。`GET /notifications/stream` 的 SSE 提供未读总数，重连后可再取列表；它不推送通用 MessageBus 事件，也不等于系统推送。 |
| 私信、频道与群聊 | [私信](../../lib/services/discourse/_users.dart) `GET /topics/private-messages{后缀}/{username}.json`；[主题](../../lib/services/discourse/_topics.dart)发送与归档私信、添加允许成员；[聊天](../../lib/services/discourse/_chat.dart) `GET /chat/api/me/channels`、`POST /chat/api/direct-message-channels`、`GET /chat/api/channels/{id}/messages`、`POST /chat/{id}`，另有线程、引用、置顶、编辑与成员管理。 | **部分**：`GET /chat` 取会话总览，`GET /messages` 的私信列表翻页同时传 `before` 时间和 `before_id`；单人私信用 `GET/POST /messages/{username}`，频道与群聊用 `GET/POST /chat/channels/{id}/messages`。消息用 `before` 或 `after`、正文 `html`、发送 `raw` 和可选 `reply_to`。读取最新页默认推进已读；预取可用 `read=0`，实际读到后用 `PUT /chat/conversations/{id}/read` 提交 `message_id`。线程、消息搜索、置顶、编辑、消息恢复及旧主题型私信的归档未见等价接口。 |
| 关注、屏蔽、在场状态 | [用户](../../lib/services/discourse/_users.dart) `/follow/{username}`、`/u/{username}/follow/*`、`/u/{username}/notification_level.json`；[主题](../../lib/services/discourse/_topics.dart) `POST /t/{id}/notifications`；[在场](../../lib/services/discourse/_presence.dart) `/presence/get`、`/presence/update`。 | **部分**：`PUT/DELETE /users/{username}/follow`、`GET /users/{username}/followers`、`/following`、`PUT/DELETE /users/{username}/block`。主题关注改为 `PUT /topics/{id}/follow`，发送字符串 `level`。屏蔽不能自动等同于旧 Discourse 的静音或忽略；没有等价的通用输入状态广播。 |
| 举报、审核、恢复和徽章 | [帖子操作](../../lib/services/discourse/_posts.dart) `/post_action_types.json`、`/posts/{id}/recover.json`；[审核](../../lib/services/discourse/_reviewables.dart) `/posts/{username}/pending.json`、`/review/{id}`；[用户徽章](../../lib/services/discourse/_users.dart) `/user-badges/*`、`/user_badges/*`、`/badges/*`。 | **部分**：`GET /report-reasons` 和 `POST /posts/{id}/reports` 使用 `reason`、`note`；恢复为 `POST /posts/{id}/restore`。节点审核用 `/nodes/{slug}/review` 及其处理动作，作用域、角色和旧审核队列不同；`GET /achievements`、`GET /users/{username}/achievements`、`PUT/DELETE /achievements/{key}/pin` 是成就体系，不映射旧徽章 ID 和等级。 |

能量、签到、声望、抽奖、红包属于 NodeLoc 自己的业务。`POST /posts/{id}/tips` 不等价于 Linux.do Credit 打赏；`POST /points/transfers` 和 `POST /lotteries/{id}/tickets` 需要 `Idempotency-Key`，同一笔操作重试复用同一键。Telegram 和邮件回调由服务商按文档鉴权，不由客户端发起。

## 交易与应用接入

依据：[交易与应用接入路由](https://docs.nodeloc.com/api-reference/v1/routes/integrations)、[开放登录](https://docs.nodeloc.com/api-reference/introduction)、[能量支付](https://docs.nodeloc.com/api-reference/payment)、[小程序](https://docs.nodeloc.com/miniprogram/introduction)。

| 功能 | FluxDO 调用 | NodeLoc 对应与接入影响 |
| --- | --- | --- |
| 担保交易、推广、钱包、商户管理 | 没有对应的 Discourse 社区交易层。FluxDO 的 [Credit 打赏](../../lib/modules/ldc_reward/services/ldc_reward_service.dart)调用 `credit.linux.do`，不属于 Linux.do 的社区 API。 | **无旧功能对应**：`/posts/{id}/trade`、`/trades/*`、`/trade-orders/*`、`/promo/*`、`/wallet`、`/pay/apps/*` 是独立业务。若以后接入，要独立设计费用、状态和重试；例如创建担保订单需要 `Idempotency-Key`。商户签名 `/payment/*` 与用户会话认证是两套协议。 |
| 登录应用、Linux.do 生态与小程序 | [LDC OAuth](../../lib/services/ldc_oauth_service.dart)、[CDK OAuth](../../lib/services/cdk_oauth_service.dart)面向 `credit.linux.do`、`cdk.linux.do`、`connect.linux.do`；[小程序](../../lib/modules/mini_apps/mini_app_service.dart)面向旧站的 `/mini-app-api/*`。 | **未列出**旧服务等价接口。NodeLoc 的 `/oauth/apps/*`、`/oauth/grants` 用于应用和授权管理；开放登录协议在 `/oauth-provider/*` 等入口，不给社区 API 提供登录会话。NodeLoc 小程序有独立接口、凭据和运行约定，“小程序”同名不表示旧协议兼容。 |
| 第三方同步及上传宿主 | [Notion 客户端](../../lib/services/notion/notion_client.dart)访问 Notion API；用户正文中的外站链接及媒体可能指向独立宿主。 | **不属社区 API 对照**。Notion 若保留，需要的是同步来源适配：标题、正文和分享链接从 NodeLoc 模型读取；不要把第三方服务地址改为 `/api/v1`。 |

另有少量 Discourse 插件专用调用，如[指派](../../lib/services/discourse/_assign.dart)、[政策确认](../../lib/services/discourse/_policy.dart)、[模板](../../lib/services/discourse/_templates.dart)、AI 摘要和语义检索。NodeLoc 节点模板或帖子 `acknowledgment` 与其中部分概念接近，但没有可直接迁移的插件契约。首版可隐藏相应入口，不把相近功能当成已兼容。

## 迁移顺序与待验证事项

1. **先做匿名浏览。** 接入 `GET /topics`、`GET /topics/{id}`、`GET /nodes` 和 `GET /nodes/{slug}`；建立 NodeLoc 响应模型并保留端点各自的分页状态。先检查首页翻页、详情楼层、受限正文、合并跳转和 HTML 相对链接。给 Flutter 页提供本地样例数据，可先在模拟器用 Hot Reload 调整页面，不依赖登录或网络。
2. **再接登录和发布。** 实现 Bearer 会话、错误分类、退出清理，再接节点发帖规则、发主题、回帖和上传。优先验证真实返回字段、验证码与二步验证开关、`held` 待审状态以及草稿冲突；访问令牌和旧站 Cookie 不互用。
3. **随后接入高频功能。** 搜索、收藏、阅读位置和通知优先。私信和聊天要先确认会话与消息 ID、分页和自动已读副作用。系统浏览器登录、推送资格、NodeLoc 独有业务及旧站插件单独评估，避免成为只读版本的前置条件。

优先检查文档中未给出完整模型的字段，以及生产站点的实际开关和账号可见范围。带权限、写入副作用或外部回调的流程，应在有明确权限的测试环境验证；本报告未验证生产接口是否启用或对哪些账号开放。
