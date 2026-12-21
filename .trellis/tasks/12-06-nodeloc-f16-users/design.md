# 设计

行为缺口位于 NodeLoc 原生页面入口和缺失的用户读取链路。新增模型、service、controller、资料页和共享头衔 widget；修改搜索用户导航及主题作者入口，帖子模型补 author_title_style/source。沿用 NodeLocSession 请求隔离及 NodeLocImages 无凭据资源加载，不复用旧 Discourse 客户端。页面与卡片共享生命周期和数据展示，卡片关闭后通过统一路由打开完整资料。

可选显示字段保留 null。头衔 color/bg 经 ColorUtils 与主题处理，effect 静态回退；等级去重看 source 而非文字。新文案文本插入四种 arb。测试使用维护者样本和内存 HTTP adapter。
