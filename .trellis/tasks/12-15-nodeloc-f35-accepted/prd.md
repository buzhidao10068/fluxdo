# NodeLoc F35 采纳答案

## Goal

按当前详情权限采纳或取消采纳回复，验证写入及回读并隔离会话。

## Requirements

- 仅在登录详情的 topic.can_accept 明确授权时允许普通回复采纳或取消。以服务端回读为准，隔离旧站、换号及并发操作。

## Acceptance Criteria

- [x] PUT 布尔 accepted 严格校验 204，回读详情确认状态。
- [x] 覆盖权限缺失、拒绝、重复操作、分页与会话切换，核对网页主题作者采纳和取消记录。
- [ ] 真机验证按要求推延。

## Notes

- 网页样本见 workspace/<developer>/docs/nodeloc-api-replacement-tasks.md F-35。普通读者权限与拒绝场景使用模拟响应验证。
