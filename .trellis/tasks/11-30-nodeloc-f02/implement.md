# 实施与验证

1. 在主应用 `lib/services/nodeloc/` 实现站点配置、会话、账号缓存和图片入口；更新 F-01 transport 使用该边界。
2. 在 `test/services/nodeloc/` 通过假适配器和临时 Hive 验证站点和 API 地址、真实出站请求选项、匿名和账号切换、迟到结果、持久缓存重开和图片内存键。复跑 F-01 回归。
3. 运行定向 Flutter 测试和 analyze，检查格式与 Git diff；只检查和记录 F-02。

## 验收结果

- `flutter test --no-pub --no-test-assets test/services/nodeloc`：25 项通过，含 F-01 回归、迟到响应和已排队或缓存图片帧的回归测试。
- `flutter analyze --no-pub lib/services/nodeloc test/services/nodeloc`：无问题；格式和 `git diff --check` 通过。
- 使用假 HTTP 适配器和临时 Hive 验证，不使用真实账号或测试资源。工作区保留 F-02 实现，未提交或推送。
