# NodeLoc Android 2.0.2 API 迁移参考

本文根据 NodeLoc Android **v2.0.2** 网络层源码及维护者于 2026-11-28 手动执行的匿名只读请求整理，适用于 FluxDO 的 `NodeLoc` 分支接口迁移。线上请求没有由本工具执行。手动记录确认 `/nodes`、首批 `/topics`、`/topics/{id}` 和 `/search` 在当时返回 200，并验证其外层字段；分页后续页、认证和写操作仍未验证。

## 依据与边界

- [NodeLoc Android v2.0.2 源码版本](https://github.com/nodeloc/nodeloc-android/tree/9bbddb2b175978e82d2418c10b53b8171e76f98f)：主要依据是 [`NodelocApi.kt`](https://github.com/nodeloc/nodeloc-android/blob/9bbddb2b175978e82d2418c10b53b8171e76f/app/src/main/java/com/nodeloc/app/core/network/NodelocApi.kt)、[`DiscourseClient.kt`](https://github.com/nodeloc/nodeloc-android/blob/9bbddb2b175978e82d2418c10b53b8171e76f/app/src/main/java/com/nodeloc/app/core/network/DiscourseClient.kt)、[`ApiModels.kt`](https://github.com/nodeloc/nodeloc-android/blob/9bbddb2b175978e82d2418c10b53b8171e76f/app/src/main/java/com/nodeloc/app/core/network/ApiModels.kt)、[`AuthService.kt`](https://github.com/nodeloc/nodeloc-android/blob/9bbddb2b175978e82d2418c10b53b8171e76f/app/src/main/java/com/nodeloc/app/core/network/AuthService.kt) 和 [`MessageBus.kt`](https://github.com/nodeloc/nodeloc-android/blob/9bbddb2b175978e82d2418c10b53b8171e76f/app/src/main/java/com/nodeloc/app/core/network/MessageBus.kt)。
- Android 2.0.0 的[发布说明](https://github.com/nodeloc/nodeloc-android/releases/tag/v2.0.0)提到适配新的 `/api/v1` 后端；2.0.2 沿用这套接口。
- Android 客户端将旧界面模型映射到新 DTO，所以本表里的返回外层字段对应新 API 模型，不应照搬 FluxDO 目前按 Discourse JSON 结构解析的代码。
- 手动验证记录位于工作区外的 `D:\Learn\Github\Fork\NodeLoc.txt` 和 `NodeLoc1.txt`；主题列表 cursor 和详情 `after` 均已验证返回不同的下一页，搜索 `offset=0` 与 `offset=2` 却返回相同的五条帖子。
- 旧的 Discourse 路由（例如 `/latest.json`、`/categories.json`、`/topics/{id}.json`、`/session` 和 `/chat/api/*`）不应假定仍可用。新 API 路由都相对 `https://www.nodeloc.com`，完整前缀为 `https://www.nodeloc.com/api/v1`。

## 通用约定

- Android 客户端使用 `User-Agent: NodeLoc/<版本> (Android <系统版本>; <版本号>)`；其源码注释说明默认 `okhttp/...` 会被当成旧版客户端并可能收到 410。
- 登录后请求带 `Authorization: Bearer <token>`。`GET /api/v1/me` 返回 `{ "user": ... }`，登录成功返回 `{ "user": ..., "token": "..." }`。
- JSON 写请求使用 `Content-Type: application/json`。错误响应按 `{ "error": { "code": "...", "message": "...", "fields": {...} } }` 解析。
- DTO 使用 snake_case JSON 字段，例如 `next_cursor`、`reply_count`、`trust_level`。下面例子只列核心字段。

## FluxDO 常用能力接口

| 能力 | 请求 | 核心请求/响应形状（按 Android 源码） |
| --- | --- | --- |
| 节点目录 | `GET /api/v1/nodes` | `{ "nodes": [{ "id", "slug", "name", "parent_id", "description", "topic_count", "member_count", "joined" }] }` |
| 当前用户节点 | `GET /api/v1/me/nodes` | 认证后获取；与节点目录合并以还原用户加入状态。 |
| 节点主题 | `GET /api/v1/topics?node={slug}&limit={n}&cursor={cursor}` | `{ "topics": [...], "next_cursor": "..." }`；游标从上一页响应取得。置顶精选筛选加 `featured=1`。 |
| 首页最新 | `GET /api/v1/topics?limit={n}&cursor={cursor}` | 同主题列表形状；`next_cursor` 表示下一页。 |
| 热门/上升 | `GET /api/v1/topics?sort=hot&limit={n}&offset={n}`；`sort=rising` 类似 | 使用 offset 分页，响应可能有 `next_offset`。`top` 在 Android 中映射为 `sort=hot`。 |
| 个人推荐 | `GET /api/v1/feed/personal?limit={n}&offset={n}` | 认证后；使用 offset 分页。 |
| 主题详情与首批帖子 | `GET /api/v1/topics/{id}?limit={n}` | `{ "topic": { "id", "title", "node_slug", ... }, "posts": [{ "id", "post_number", "author", "html", "upvotes", "downvotes", ... }], "next_after": n, "permissions": { "reply", "moderate" } }`。帖子正文由 API 返回 HTML。 |
| 主题线程 | `GET /api/v1/topics/{id}/thread?...` | Android 使用该路由获取嵌套回复；响应 DTO 为 `{ "posts": [...], "max_depth", "next_cursor", "next_offset", "has_more" }`。具体查询组合应跟随客户端的线程排序/分页逻辑。 |
| 搜索 | `GET /api/v1/search?q={query}&offset={n}&limit={n}` | `{ "topics": [...], "posts": [...], "users": [...], "nodes": [...], "has_more": true }`。手动测试里 offset=0 和 offset=2 响应内容重复且 `has_more=false`，客户端暂时关闭搜索续页。 |
| 登录 | `POST /api/v1/auth/login` | JSON `{ "login", "password", "device", "trust_device", "code?", "captcha?" }`；成功 `{ "user": {...}, "token": "..." }`。服务端可先返回 `second_factor_required`，2FA/验证码需按服务器挑战流程处理。 |
| 注册 | `POST /api/v1/auth/register` | JSON `{ "username", "name", "email", "password", "device", "captcha?", "invite_code?" }`。响应可能需要邮箱激活；不能假定一定返回登录 token。 |
| 用户资料 | `GET /api/v1/me` | `{ "user": { "id", "username", "name", "avatar_url", "trust_level", ... } }`。 |
| 发新主题 | `POST /api/v1/topics` | JSON `{ "node": "节点 slug", "title": "...", "raw": "Markdown/原始正文", "tags": ["..."]? }`；响应含 `topic` 和 `post`。注意使用节点 slug，不是 Discourse category id。 |
| 回复主题 | `POST /api/v1/topics/{id}/posts` | JSON `{ "raw": "...", "reply_to_post_number": n? }`；响应含 `post`。 |
| 编辑帖子 | `PATCH /api/v1/posts/{id}` | JSON `{ "raw": "...", "reason": "..."? , "title": "..."? }`。 |
| 投票/书签 | `POST /api/v1/posts/{id}/vote`；`PUT/DELETE /api/v1/posts/{id}/bookmark` | 投票体字段需参照 Android `castVote`；书签按 post id 操作，不沿用旧 bookmark id。 |
| 上传图片/附件 | `POST /api/v1/uploads` | multipart，字段 `kind=image` 或 `kind=attachment`，文件字段名 `file`；响应 `{ "upload": { ... } }`。视频使用 `POST /api/v1/videos`。 |
| 通知列表/已读 | `GET /api/v1/notifications?limit={n}`；`POST /api/v1/notifications/read` | 列表 `{ "notifications": [...], "unread": n }`；已读请求可传 `{ "id": n }`。 |
| 通知实时流 | `GET /api/v1/notifications/stream` | SSE，Android 处理 `unread`、`chat` 等事件。不能继续假设旧 Discourse MessageBus 轮询频道兼容。 |
| 私信/聊天 | `GET /api/v1/chat`、`GET /api/v1/messages/{username}`、`POST /api/v1/messages/{username}` | NodeLoc 将私信迁移到新 chat/message API。发送体 `{ "raw": "..." }`，响应 `{ "message": {...} }`。群聊消息路由为 `/api/v1/chat/channels/{id}/messages`。 |

所有字段及可选参数请以固定版本源码为准；尤其线程分页、聊天游标、验证码和 2FA 属于状态化流程，不能只按上表的一行 HTTP 请求实现。

## 对 FluxDO NodeLoc 分支的落点

当前仓库的 Discourse 服务仍广泛使用旧路由：`lib/services/discourse/` 下的 `_topics.dart`、`_categories.dart`、`_posts.dart`、`_login.dart`、`_auth.dart`、`_search.dart`、`_uploads.dart`、`_notifications.dart`，以及 `discourse_chat.dart` 中的 `/chat/api/*`。NodeLoc 站点配置在 `lib/config/sites/nodeloc.dart`，但站点外观配置本身不会把这些请求转换成新 API。

迁移建议按依赖顺序推进：

1. 建立 NodeLoc 专用 API transport 和 DTO，处理 Bearer token、`User-Agent`、snake_case、服务端错误与游标。
2. 先迁移节点目录、首页/节点主题列表、主题详情和搜索，并在边界处映射到 FluxDO 现有 UI 模型。
3. 再迁移登录、当前用户、发帖/回复/编辑/上传。
4. 最后迁移通知 SSE 与聊天 API；不要把旧 MessageBus 和 `/chat/api/*` 当成兼容层。

本轮 FluxDO 已将匿名节点列表、主题列表首屏/游标分页、主题详情首屏与 `after` 分页、搜索首屏映射接入新 API。详情翻页依赖用户手动验证的 `next_after`/`after`；搜索续页保持关闭，直到 offset 分页重复问题查明。登录、当前用户、发帖/回复/编辑/上传、通知、聊天、过滤视图均尚未迁移或线上验证；不要据此视为功能兼容。`.local/nodeloc-api-v2.0.2/` 中保存了本次核对的官方客户端源码副本，供本地继续逐字段查阅。
