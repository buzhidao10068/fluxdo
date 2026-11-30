# NodeLoc 第三方客户端迁移计划

## 目标

- 将现有 FluxDO 从 Linux.do 第三方客户端改为 [`www.nodeloc.com`](https://www.nodeloc.com/) 的第三方客户端。
- 保留 Flutter 和现有页面、帖子渲染能力。优先在安卓模拟器上实现「保存 Dart 界面代码，马上看到更新」，也支持安卓真机。
- 用 Trellis 管理调研、任务范围和验收条件。首版先验证安卓端，不移除现有的其他平台支持。

## API 接入依据

NodeLoc 官方 [社区 API v1 概览](https://docs.nodeloc.com/api-reference/v1/overview) 将站点 API 根地址定义为 `https://www.nodeloc.com/api/v1`；自托管时只替换域名，路径不带语言前缀。网页与原生客户端共用这套 API。实现时以[官方接口文档](https://docs.nodeloc.com/api-reference/v1/content)定义的请求、响应、权限和分页为准，并可在[路由索引](https://docs.nodeloc.com/api-reference/v1/routes)查阅完整接口。路由索引当前说明基于 NodeLoc 源码版本 `80aae9a`，列出 426 个操作、346 个路径模板。

现有 FluxDO 使用 `/latest.json`、`/site.json` 等 Discourse 接口；NodeLoc 社区 API 使用 `/api/v1` 且资源字段和分页约定不同，因此仅替换域名无法完成迁移。数据层需要适配响应模型、节点标识、权限和各接口自己的分页方式，再复用现有页面和帖子渲染。首版只读浏览可从以下接口开始：

| 首版能力 | NodeLoc API | 关键约定 |
| --- | --- | --- |
| 最新主题列表 | `GET /api/v1/topics` | 默认按最后活动排序；`sort=fresh` 按发帖时间排序。可用 `node`、`tag` 等筛选；用 `next_cursor` 原样请求下一页。 |
| 主题详情和楼层 | `GET /api/v1/topics/{id}` | 响应含 `topic`、一页 `posts`、`permissions` 和 `next_after`；使用 `after` 继续翻页。正文包含服务端生成的 `html`。 |
| 节点目录 | `GET /api/v1/nodes` | 响应含 `nodes`；可用 `q` 搜索，以 `cursor`/`next_cursor` 翻页。节点使用 `slug` 作为面向 API 的标识。 |

公开资源可匿名读取，但每条主题和帖子仍按当前读者的可见性判断。列表可见不代表正文一定可见。错误处理应依据 HTTP 状态和 `error.code`，给用户显示时可使用 `error.message`；限流时遵循 `Retry-After`。请求可用 `Accept-Language` 指定首选语言。

登录和写操作按官方[账号与会话文档](https://docs.nodeloc.com/api-reference/v1/accounts)接入：原生客户端登录 `POST /api/v1/auth/login`，保存响应中的 `token`，后续使用 `Authorization: Bearer <token>`；令牌应存放在系统安全存储中。会话有效期为 60 天且日常活动不会续期。登录还可能要求两步验证码或人机验证；退出使用 `POST /api/v1/auth/logout`，成功后同时清除本机令牌。发布主题及回复的请求体、节点权限和字段校验见[主题与帖子文档](https://docs.nodeloc.com/api-reference/v1/content)。

## 实施顺序

1. **建立 Trellis 任务。** Trellis 已在仓库初始化，Codex 集成和项目级 hook 配置已生成。NodeLoc 迁移仍需建立规划任务；保留现有 `AGENTS.md` 和项目技能，把热重载验证、只读浏览、账号与发帖拆成有独立验收条件的任务。
2. **验证安卓热重载。** 先启动现有 FluxDO，用临时的界面改动验证「保存 → 模拟器画面更新」，然后撤回该改动。这样后续看到问题时，可以区分调试环境问题和 NodeLoc 迁移问题。
3. **实现 NodeLoc 只读浏览。** 先跑通最新帖子列表、下拉刷新、翻页、详情和节点名称。沿用现有页面和帖子渲染，验证这条浏览链路不再请求 Linux.do 的旧接口。
4. **适配账号与发帖。** 先实现登录、会话恢复和退出，再接发帖、回复。积分、红包、抽奖等站点功能分批接入；名称、图标和视觉调整单独确认。

## 安卓热重载操作

1. 在 Android Studio 安装 Flutter 插件，打开仓库根目录，Flutter SDK 指向 `.fvm/flutter_sdk`（项目固定 Flutter `3.50.0`）。
2. 在 Device Manager 启动本机已有的 `Pixel_10_Pro` 模拟器，也可选择已连接并启用 USB 调试的安卓真机。
3. 选择仓库自带的 `FluxDO` 运行配置，用 Debug 模式启动。该配置会执行项目所需的启动前准备。
4. 在 Android Studio 的 Flutter 设置里开启保存时热重载。修改一处由 Widget 构建的 Dart 界面，保存后观察当前页面是否更新，也可手动点击 Hot Reload。终端启动的 Flutter 调试会话可按 `r`。

普通 Dart 界面改动通常会保留页面状态。涉及 `main()`、`initState()` 等启动初始化的改动可能需要 Hot Restart；Android 原生代码改动需要停止后重新运行。Compose 的 `@Preview`、Live Edit 和 XML Layout Editor 面向原生界面，不是这个 Flutter 项目刷新 Dart 界面的入口。详见 [Flutter 热重载文档](https://docs.flutter.dev/tools/hot-reload)和[项目开发指南](../../docs/development.md)。
