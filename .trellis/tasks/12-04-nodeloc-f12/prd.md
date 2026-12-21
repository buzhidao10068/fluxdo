# F-12 楼层分页、楼层定位和合并跳转

## Goal

为 NodeLoc 主题详情实现 after 楼层分页、楼层号定位和合并目标跳转。

## Requirements

- 分页请求将上页 `next_after` 原样作为 `after`，保留主题 ID，逐页追加帖子。
- 重复帖子按帖子 ID 去重，楼层号独立用于跳转和定位。末页不再请求，分页错误可重试。
- 输入楼层号后按游标加载至目标楼层或末页，找到时滚动定位，未找到时给出状态提示。
- 对 HTTP 404 且 `error.code=merged` 的响应读取 `error.merged_into.topic_id` 与可选 `post_number`，导航到合并目标。目标楼层找不到时仍显示主题，并提示定位受限。
- 普通 404 仍显示主题不存在。失败的分页或定位不得伪装成成功。

## Acceptance Criteria

- [x] 定向测试覆盖 after 请求、连续分页、重复帖子、末页、分页重试、楼层定位及目标缺失。
- [x] Widget 测试覆盖楼层加载和定位、合并目标受限提示及普通 404 区分。
- [x] 定向测试与相关 analyze 通过，四种语言文案生成和 l10n 校验通过。

## Notes

- Keep `prd.md` focused on requirements, constraints, and acceptance criteria.
- Lightweight tasks can remain PRD-only.
- For complex tasks, add `design.md` for technical design and `implement.md` for execution planning before `task.py start`.
