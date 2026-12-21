# F22 账号偏好与安全设置

按 NodeLoc 任务清单 F-22 接入账号详情、偏好、活动状态、会话、两步验证和重新验证。使用维护者提供的账号/settings/status/sessions/two-factor 样本，以及已读取的官方 accounts 契约。站点 robots 拒绝后不再自动访问站点 API。

验收：暴露的布尔偏好、私信三态策略及通知渠道可保存并以服务器响应回显；私信仅提交 message_policy=everyone/following/nobody，不写 allow_messages；活动状态可保存/清除；会话可撤销，当前会话不提供撤销按钮；两步验证可设置、启用、关闭、重新生成备份码；403 reauth_required 先验证再重试一次。未知/只读字段不编辑。切换账号、退出、销毁后不得接受旧响应，敏感信息不持久化或日志输出。结果不确定只回读，不自动重放写操作。真机验证推延。
