# 设计

扩展已有主题详情服务以接收 `after`，错误模型保留标准错误之外的详情，控制器管理追加分页、按楼层目标逐页查找、去重和重试。页面在现有响应式帖子列表上添加页尾分页入口与楼层跳转对话框，定位到已加载条目时通过列表索引滚动。合并错误由初次详情加载检测，导航到服务端提供的目标主题，带目标楼层时定位，定位不可用时显示提示。

变更限于 `lib/models/nodeloc_topic_detail.dart`、`lib/services/nodeloc/nodeloc_api_exception.dart`、主题详情 service/controller、NodeLoc 详情页、topic 模块四语言 arb、F12 定向测试和 `workspace/<developer>/docs/nodeloc-api-replacement-tasks.md`。不加入回复树、按帖子 ID 批取、reply-history 或跨主题任意帖子接口。
