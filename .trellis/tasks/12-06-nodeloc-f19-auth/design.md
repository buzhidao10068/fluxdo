# F19 设计

当前页面通过各自的匿名会话读取数据，缺少原生认证与持久会话所有者。

- models/nodeloc_auth.dart 集中解析用户及验证码配置。
- services/nodeloc/nodeloc_auth_service.dart 封装四个认证端点。
- services/nodeloc/nodeloc_auth_controller.dart 管理安全存储、恢复、错误和成功退出的清理；恢复先在临时会话验证 /me，再发布到共享会话，离线时保留密钥并可重试。
- main.dart 创建应用级会话；通过既有 transport 工厂向页面传递。保留已有测试工厂和工作区未提交启动修改。
- pages/nodeloc_auth_page.dart 与 widgets/auth/nodeloc_captcha_page.dart 提供表单和独立验证码页面。密码和会话 token 不进入 WebView，验证码页面不执行原站登录或 Cookie 恢复。
- 认证文案加入四语 auth arb；针对真实配置样本及模拟 HTTP/安全存储失败补测试。

F18、浏览器交换登录、信任设备、注册及密码重置不在此阶段。复用现有组件外观，不修改既有主题。
