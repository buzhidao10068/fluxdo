# 地址、请求与缓存契约

- `NodeLocSiteConfig` 从规范化的网站 origin 和可选、独立的 API origin 派生 `/api/v1/` 基址；站点资源、API 相对端点分别解析。社区凭据仅在最终 HTTPS 请求 URI 位于配置 API origin 及版本路径下时写入。API 和媒体不跟随重定向；媒体独立且不携带社区凭据。
- `NodeLocSession` 维护当前会话范围 `NodeLocSessionScope`，通过监听通知调用方重建依赖身份的数据。每次显式切换都更换范围对象，即使切回相同用户或更换同一用户的令牌。用 NodeLoc 数值用户 ID 或匿名标识，加站点和 API origin 生成稳定的 Hive 命名空间；令牌仅驻留内存。调用方跨多次异步操作时应捕获并传递原范围，在发布到已切换的状态前重新检查。
- `NodeLocApiTransport` 的 JSON 和 multipart 共用同一会话检查及凭据边界。`NodeLocAccountCache` 使用独立 Hive box 存储所有按读者过滤的记录；在异步打开 box 和 I/O 完成后检查范围。已交给 Hive 的写入只会落入原身份 box。`NodeLocImages` 使用会话范围与 URL 作为 Flutter 图片内存缓存键且不持久化图片；禁止复用旧站图片缓存。Flutter 动画可能在解码完成后才发布帧，也可能在注册监听器时同步回放缓存帧，因此还需在发布和监听回调处检查会话。页面层将来负责监听会话变化，释放已展示的旧数据。

优先复用 AppDatabase、Dio、Flutter 图片管线，不增加依赖；平台层或旧站设置不变。
