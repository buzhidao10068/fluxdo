# 设计

- 新建 NodeLoc group/member/page 模型，按用户样本解析；可空显示名、头像不伪造用户 ID。
- service 使用现有 NodeLocApiTransport，仅提供目录、详情与成员读取，保留标准错误。
- controller 根据 groupName 区分目录和详情模式。详情和成员分开请求、错误和重试；成员下一页仅由成功响应 page/more 推进。所有请求绑定会话和取消令牌。
- 一个页面组件复用目录和详情的资源生命周期，首页提供入口，成员打开既有 NodeLoc 用户资料页；统一页面背景和路由。
- 成员资格操作不纳入范围，不提供写入入口与服务方法；mine.member/pending 仅显示服务端返回的状态。
