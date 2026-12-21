# F-02 复盘记录

## 结论

F-02 服务层实现符合这项任务承诺的边界，定向复验 25 项测试、Dart analyze、格式检查和 `git diff --check` 均通过。定向测试覆盖站点资源与 API 分开解析、社区 Bearer 限制在配置 API origin、缓存匿名与两账号隔离、切回同一账号时拒绝旧 API 结果、Hive 重开、图片 URL 和帧按会话隔离，以及重定向不会继续向目标请求。

未发现已确认的 F-02 实现缺陷。仍有一处缓存测试覆盖空档，建议未来对 F-02 补充，不构成本次验收阻塞。站点配置与身份边界尚未接入应用启动、页面 provider 或渲染；依迁移清单这分别属 F-03 和后续渲染任务，故不作为此项服务层任务的缺陷。

## 验收边界和实现证据

- `NodeLocSiteConfig` 解析网站 origin 和独立 API origin。正文、媒体等资源由 `resolveResource` 按网站 origin 解析；API 端点只接受相对版本路径，最终请求 URI 再检查 origin、端口、路径及安全路径段。外链保持原地址，不会通过 API 基址重写。证据见 `lib/services/nodeloc/nodeloc_site_config.dart` 与 `test/services/nodeloc/nodeloc_identity_test.dart` 的地址测试。
- `NodeLocSession` 以站点 origin、API origin 和数值用户 ID 派生稳定 Hive 命名空间；令牌只在会话对象内存驻留。每次切换都替换范围对象，故同一用户退出后再次进入也不能复用此前的异步结果。只有带有效当前 scope 且经过最终 API URI 校验的 HTTPS API 请求才注入 Bearer；请求不接受调用方提供的 Authorization、Cookie 或 Host。
- API 请求完成后再检查 scope；身份变化时成功响应和 HTTP 错误都不会作为原请求结果交给调用方。Hive 读写绑定捕获时的缓存 namespace，在 box 打开后检查身份，并在操作完成后由 `runScoped` 再检查。已经发出的旧写入只修改旧身份 box，不会写到新会话 box。
- 图片使用独立 Dio，不注入社区凭据并关闭重定向。Flutter 图片键包含 scope 和 URL；旧请求、解码结果、后续动画帧以及对新监听器的缓存帧回放都在交付前检查身份。相关回归测试验证了延迟 HTTP 图片、排队帧和新监听器重放。

本轮测试使用假 HTTP adapter 和临时 Hive 数据目录，没有使用真实账号、真实站点或生产凭据。因而它验证请求选项、数据分区和 Flutter 本地图片管线的行为，不代表生产服务器凭据策略或所有平台上的 Hive 文件生命周期都经过端到端测试。本任务也不接入页面 listener、登录 token 安全存储、会话恢复或登出清理：迁移清单分别将默认启动和页面入口隔离列于 F-03，将登录、持久化 token 和成功登出清理列于 F-19。

## 覆盖改进

`test/services/nodeloc/nodeloc_identity_test.dart` 的 Hive 竞态测试在异步打开 box 阶段挂起，然后切换会话。它能确认身份过期的读取和写入调用不成功，但尚未单独让 `box.put` 已开始且仍待完成时切换身份。实现目前把已发写操作限制在旧 namespace 并在完成后拒绝结果；为将数据落点和旧结果两个性质都固定为契约，可在 F-02 补强中注入一个受控 box/写入器，暂停旧 namespace 的 `put`，切换到新身份，完成写入后断言旧调用收到 `NodeLocStaleSessionException`、新身份 namespace 未变。不要只断言调用抛错，因为那无法验证写入落在哪个 box。

上一会话的图片测试迭代也展示了一个应保留的测试习惯：验证媒体下载或解码结束并不足以证明图片不能泄露，因为动画帧可稍后调度，已有帧也可能在注册监听器时同步回放。应同时覆盖帧发布点和订阅缓存命中，而不是只覆盖慢网络。

## 验证

- `flutter test --no-pub --no-test-assets --reporter expanded test/services/nodeloc`：25 项通过，包括 F-01 transport 回归。初始无输出源于 Flutter 的原生 `cnativeapi` hook 编译；编译完成后测试正常执行。此测试未依赖应用测试资源，因此 `--no-test-assets` 适用于本复验。
- `dart analyze lib/services/nodeloc test/services/nodeloc`：无问题。
- `dart format --output=none --set-exit-if-changed lib/services/nodeloc test/services/nodeloc`：8 个文件格式已符合要求。
- `git diff --check`：通过。
- `pubspec.lock` 的复验前后 SHA-256 相同；工作区代码改动列表未增加文件，F-02 实现保持未提交。
