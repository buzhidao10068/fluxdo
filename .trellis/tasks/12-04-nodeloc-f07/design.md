# 设计

`NodeLocTopicSort` 在主题模型中定义支持的排序及其查询值。默认排序省略 sort，fresh 原样发送。

`NodeLocTopicsController` 持有排序，切换时调用既有 refresh，以请求身份隔离迟到响应。首屏和分页均向服务传递当前排序。

首页使用公共弹出菜单提供最后活动和创建时间两个选项。选择存入现有 SharedPreferences，键为 `nodeloc_topics_sort`，只保存排序值。创建控制器时先恢复排序，语言或 transport 重建时沿用当前控制器选择。

改动涉及主题模型、列表服务和控制器、首页、四个 topic ARB、定向测试和任务清单。沿用既有 UI 组件及视觉 token。
