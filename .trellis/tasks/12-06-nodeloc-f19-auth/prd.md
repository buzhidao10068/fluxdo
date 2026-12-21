# NodeLoc F19 原生登录与会话

## Goal

按用户授权先实现 F19。用户已明确推延真机验收，允许继续 F18 本地实现与验证。

## Requirements

- 实现 F19 原生凭据登录、hCaptcha、二步验证、系统安全存储、身份恢复及退出。
- 保留离线恢复凭据；只有服务端确认失效或退出成功后清除账号态，失败退出可重试。
- 复用独立 NodeLoc transport、会话范围、图片及缓存隔离；不引入旧站 Cookie 或 User API Key。
- 用户提供了真实 captcha 配置：hcaptcha / login_mode=always；运行时仍动态读取配置。
- 不再自动访问被 robots.txt 拒绝的站点 API；真实账号和验证码验收由用户操作，到此停止。

## Acceptance Criteria

- [x] 本地服务及界面测试覆盖成功、二步验证、验证码、凭据错误、失效、离线恢复、退出重试与身份隔离。
- [x] 静态分析及国际化校验完成（全仓分析有 622 项既有数量的诊断，详见 implement.md）。
- [ ] 用户完成 A → 退出 → B 与匿名态真机联合验收（已推延，不阻塞 F18 本地实施）。

## Notes

- Keep `prd.md` focused on requirements, constraints, and acceptance criteria.
- Lightweight tasks can remain PRD-only.
- For complex tasks, add `design.md` for technical design and `implement.md` for execution planning before `task.py start`.
