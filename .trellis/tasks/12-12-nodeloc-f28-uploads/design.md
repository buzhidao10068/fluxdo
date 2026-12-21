# 设计

行为缺口位于 NodeLoc 上传服务：transport 已支持 multipart，但缺少端点契约、单文件限制与响应模型。新增 lib/models/nodeloc_upload.dart 和 lib/services/nodeloc/nodeloc_upload_service.dart；transport 仅补可选 expectedStatus 透传，保持已有调用行为。

输入采用 Dio MultipartFile，复用现有字节/流/文件读取能力；每次调用克隆文件，显式重试不复用已消费表单。校验长度后才发请求。附件标志来自用户选择的上传语义，不用扩展名白名单；服务端做类型与 uploads.attach 权限校验，403 原样透传。

上传服务绑定捕获的 session scope 和内部取消令牌。账号切换立即取消当前传输，调用者取消通过相同令牌传入；transport 拒收旧身份结果及进度。401 沿用 transport 的失效回调，其他错误保留字段及 Retry-After，不自动重试。

响应模型严格解析 upload；URL 必须是站点相对 HTTP(S) 资源，按 siteOrigin 而非 apiOrigin 解析。Markdown 使用响应 image 字段决定图片或下载链接，转义文件名并用尖括号包住目标 URL，避免括号破坏正文。

五个平台共用无平台分支的模型与服务；文件选择接入已有 file_picker 的跨平台能力，须在界面确认后实施。不修改平台工程、旧 Discourse 上传流程或头像设置。

维护者已确认界面方案：两个编辑页正文附近增加“上传图片”“上传附件”；单次单文件，上传时显示进度和取消，发布按钮禁用；成功在光标处插入 Markdown，失败/取消保留正文并可重新选择。沿用现有主题组件和 token。

共用 NodeLocUploadToolbar 使用 file_picker 的 PlatformFile.length 和 readAsByteStream，避免依赖平台路径或一次性读取大文件。选择器弹出前捕获会话与 MarkdownInsertionAnchors 插入点，等待文件选择和上传时仍检查同一会话。取消、关闭编辑页或身份变化后拒收旧结果；编辑期间的正文变化由现有插入锚点跟踪。创建主题插入后保存现有账号草稿。附件权限交由服务端判断，界面不按账号等级建立权限白名单。
