# 分析 FluxDO 与 NodeLoc API 差异

## Goal

形成一份可供 NodeLoc 迁移规划使用的 API 差异报告，说明 FluxDO 当前实际调用的 Discourse API 与 NodeLoc 社区 API v1 的对应关系、兼容差异和迁移缺口。

## Background

- FluxDO 的站点 API 封装主要位于 `lib/services/discourse/`，当前站点地址由 `AppConstants.baseUrl` 提供。
- NodeLoc 官方文档入口为 <https://docs.nodeloc.com/api-reference/v1/overview>；其路由索引称包含 426 个操作、346 个路径模板，且按源码版本 `80aae9a` 生成。
- 用户指定报告放在 `buzhidao100068/docs/`。仓库中已有迁移方案位于 `workspace/<developer>/docs/`，两者目录名不同；按用户本次明确指定的路径创建报告。

## Acceptance Criteria

- [x] 盘点 FluxDO 当前调用的站点 API，按功能域归类并引用实现文件；区分站点 API 与第三方服务 API。
- [x] 覆盖 NodeLoc 官方 v1 路由索引的全部模块，标明与 FluxDO 现有调用的匹配、部分匹配、无对应或无法判断状态。
- [x] 对匹配和有迁移意义的接口说明方法／路径、认证、请求响应模型、分页、权限或错误处理的关键差异；区分文档事实与尚待实测事项。
- [x] 报告附官方文档链接及其覆盖范围／版本边界，避免把 NodeLoc API 总量误述为 FluxDO 必须实现的范围。
- [x] Markdown 文件位于 `buzhidao100068/docs/`，中文撰写、文件名使用 kebab-case；`git diff --check` 通过。

## Scope

- 这是只读代码与文档调研，不修改应用代码或 API 行为。
- 覆盖 NodeLoc 路由索引的六个模块，并以 FluxDO 当前实际发出的站点请求作为比较基线；不要求逐个实现 NodeLoc API。
- 不包含线上抓包、账号操作或端到端 API 可用性验证。

## Notes

- Keep `prd.md` focused on requirements, constraints, and acceptance criteria.
- Lightweight tasks can remain PRD-only.
- For complex tasks, add `design.md` for technical design and `implement.md` for execution planning before `task.py start`.
