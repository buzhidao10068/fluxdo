# F17 通知列表

按 workspace/<developer>/docs/nodeloc-api-replacement-tasks.md 实现 GET notifications 的原生只读入口、类型筛选、游标分页、刷新及会话隔离。

验收：next_before 原样回传，按 id 去重；缺失、重复、循环游标及空页停止分页；未知 kind 通用展示；未登录不请求；切换账号清空列表、未读数和游标并废弃旧响应。

依据：官方 participation / client-workflows 契约及用户提供的默认、unread、reply 三份响应。不再访问生产站。真实第二页及 F19 登录后的设备验收待人工验证。
