# F-01 复盘记录

## 结论

F-01 的传输层范围基本完整，实际测试也已通过。首轮 Flutter 测试没有开始执行测试用例：Flutter 先为整个应用构建测试资源，SVG transformer 的依赖解析随后遇到包镜像 TLS 错误。使用项目已有依赖、关闭不相关测试资源构建后，12 个定向用例通过。

复跑同时发现一个断言问题：测试把 `{"error":{}}` 当成“没有结构化错误”，但解码器会忠实地把它保留为所有字段为空的 `NodeLocApiError`。传输层的 HTTP 状态处理符合预期，错误在测试的空体期望。已将用例调整为分别检查是否存在结构化错误，代码行为没有修改。

## 对照 F-01 验收

实现位于 `lib/services/nodeloc/`，测试位于 `test/services/nodeloc/nodeloc_api_transport_test.dart`。独立 Dio 实例避免复用带 Linux.do Cookie、CSRF 和恢复逻辑的 Discourse 客户端；transport 不自动重试，也不承担分页。这些边界与迁移任务清单一致。

现有用例验证了 `/api/v1` 和语言头、JSON 成功响应、204、成功载荷解码失败、结构化和非结构化 HTTP 错误、401/403/404/500 状态保留、429 的 Retry-After 且不重复写请求、Retry-After 日期、离线与超时异常、multipart 边界/上传进度/取消，以及拒绝逃逸 API 基址的路径。

NodeLoc v1 官方概览确认该协议的基址、JSON、multipart、204、`Accept-Language`、错误对象和 `Retry-After` 处理与实现的责任划分一致。Bearer 会话及各端点的数据与游标由后续任务接入；本复盘不把它们算作 F-01 缺口，也没有执行线上请求。

## 验证

- `flutter test --no-pub --reporter expanded ...`：未运行测试体；Flutter 测试前的 SVG 资源转换进程访问 `pub.flutter-io.cn` 失败（TLS / package lookup）。
- `flutter test --no-pub --no-test-assets --reporter expanded test/services/nodeloc/nodeloc_api_transport_test.dart`：修正断言后 12/12 通过。
- `dart analyze lib/services/nodeloc test/services/nodeloc`：无问题。
- `dart format --output=none --set-exit-if-changed lib/services/nodeloc test/services/nodeloc`：3 个文件均已格式化，无差异。
- `git diff --check`：通过；仅报告既有 `.gitignore` 的换行提示。
- 两次测试运行后 `pubspec.lock` 哈希未变。

`--no-test-assets` 适用于这组不读取应用静态资源的 transport 单测；它跳过 Flutter 测试资源包构建，不应直接推广到需要读取真实资源的测试。

## 过程复盘与后续

做得好的地方是先用本地历史找回上次的明确边界，并查阅 NodeLoc 官方错误协议；首次测试失败后继续确认子进程和 hook 日志，最终找到实际阻塞在全项目资源转换和网络依赖解析。这避免把“长时间无输出”直接记成测试失败。

主要改进是下次启动 Flutter 测试时，若用例不依赖 Flutter asset bundle，可优先加 `--no-test-assets`，避免为协议单测生成整套应用图标和静态资源；如果测试仍未运行，再检查实际失败子进程，而不是只凭终端是否打印输出判断。

当前没有发现需要改传输层的契约问题。F-02 应另行定义 NodeLoc 站点和身份隔离；F-03 再决定启动路径、旧站请求和页面接入。不要把这些迁移集成工作提前塞入本次 transport。
