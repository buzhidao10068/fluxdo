# F-13 帖子 HTML 渲染复盘

复盘日期为 2026-12-05。核对范围包括历史会话、当前工作区实现、样本来源、迁移任务清单和定向自动化验证。

## 当前结果

NodeLoc 正文已接入通用帖子渲染管线，并按已取得的样本适配相对资源、视频占位、网页图片按钮和原始外链目标。此次核对未发现可复现的新增产品逻辑缺陷。

F-13 仍有设备验收和真实媒体结构覆盖空档。此前最后将剩余工作概括为“只差 Android 手机上验收”遗漏了完整 Onebox 卡片、真实 iframe 节点和卡片封面资源路径。迁移任务清单已保留这些待办，复盘沿用其完成边界。

F-13 功能及部分样本、测试仍处于未提交的工作区。此次补充本地复盘记录，并修正登录态样本的来源注释。

## 实现核对

- 详情页将 `posts[].html` 传给 `NodeLocPostContent`，图片服务复用当前 NodeLoc 会话，页面销毁或 transport 替换时释放对应资源。
- 正文 URL 以网站 origin 解析，接受有主机名且无 userInfo 的 HTTP(S) 地址。主动标签、事件属性和不合法资源地址经过清理，未知展示标签交给渲染器降级。
- `div.video-embed` 适配为渲染器的懒加载视频卡片。网页 `figure.pic button.pic-open` 提取图片，并将合法的 `data-full` 接入 lightbox 链接。`data-href` 用于恢复外链原始目标。
- 普通正文图片和表情使用 `NodeLocImages`，加载失败显示占位。链接、附件、视频与原图通过外部应用打开，启动异常由正文组件捕获。
- `ParagraphParser` 解析异常后显示清理后的文本。HTML 预处理位于该 try 块之外，目前没有能触发预处理异常的已确认输入。

## 样本证据

- 匿名 API 最小样本覆盖已观察到的常见块级格式、代码、列表、表格、图片、表情和隐藏内容。
- `nodeloc_authenticated_topic.json` 为合成详情 envelope。`nodeloc_authenticated_post_html.json` 为用户提供且确认来自 `GET /api/v1/topics/{id}` 的登录态正文，保留相对图片和绝对表情地址。
- 主题 `120850` 样本保留普通外链、图片和转义的 iframe 代码文本，其具体响应来源仍待确认。
- 主题 `120859` 同时保存公开网页 `.prose` 与用户确认的 API 正文。API 样本包含 YouTube 视频占位、相对图片、txt 附件和普通外链，当前视频节点没有封面。转义的 iframe 代码文本未形成 iframe 节点。
- 主题 `120682` 公开网页第 5 楼原始 HTML 包含指向主题 `120210` 的 `a.onebox`。测试验证 URL 和 `LinkRun.isOneboxLink` 保留，该片段没有展开卡片。对应 API 结构仍待确认，动态链接预览接入归入 F-54 评估。

## 过程中的失误与修正

### 简化页面输出导致 Onebox 误判

此前根据简化 Markdown 判定主题 `120682` 第 5 楼没有 Onebox，并曾将第 6 楼文字当作第 5 楼内容。简化输出丢失 class，楼层定位也没有落实到原始节点。读取第 5 楼 raw HTML 后确认 `a.onebox`，此前已更正 fixture、语义测试及迁移清单。

后续判断节点类型时应读取原始 HTML，同时核对主题 ID 和楼层号。保存最小片段时保留决定渲染行为的 class、data 属性和 URL。

### 网页、API 与合成样本的来源说明不同步

初期合成片段验证了通用渲染器能力，真实样本随后暴露 NodeLoc 视频占位、图片按钮及外链属性的适配需求。网页结构曾与 API 证据混用，API 抓取受限后由用户提供正文并确认来源。

登录态 fixture 的注释仍写着 API 来源未确认，与用户确认及迁移清单不一致。此次仅修正 `_comment`，保留原正文内容。主题 `120850` 与 `120682` 的来源说明继续按已有证据记录。

后续取得来源确认时，应同步样本注释、测试描述和任务清单。合成样本可验证解析行为，真实响应和设备交互各自需要对应证据。

### Widget 测试挂起与完成状态遗漏

历史 Widget 测试曾因测试内异步文件读取挂起，现有测试已使用同步读取 fixture，并通过 span 和可命中控件断言附件。此次重新运行的定向测试正常结束。

此前末尾总结遗漏清单中的媒体样本与封面验证待办。后续汇报完成状态时应逐项核对未勾选验收项，说明自动化覆盖和设备验证的实际结果。

## 此次验证

- `test/widgets/nodeloc_post_content_test.dart`、`test/widgets/nodeloc_startup_test.dart` 和 `test/services/nodeloc/nodeloc_identity_test.dart` 共 38 项通过，其中正文专项 14 项。
- `lib/widgets/nodeloc/nodeloc_post_content.dart`、`lib/pages/nodeloc_topic_detail_page.dart` 和 `test/widgets/nodeloc_post_content_test.dart` 的定向 `flutter analyze --no-pub` 通过，无问题。
- `git diff --check` 通过，输出包含工作区已有文件的 LF/CRLF 转换提示。
- `packages/fluxdo_render` 当前没有工作区改动。

## 覆盖空档与待验收项

- 手机端连接 NodeLoc 后的实际显示、链接及附件点击、图片打开与连续滚动仍待验收。
- 真实 API iframe 节点和展开后的完整 Onebox 卡片尚缺样本。已有合成 HTML 解析覆盖，`a.onebox` 占位链接已有真实网页样本覆盖。
- 通用渲染器的视频封面和 Onebox 缩略图内部使用 `Image.network`，当前图片及表情 builder 未覆盖这些路径。需要带封面的真实样本确认加载及会话隔离行为，现有证据尚不能判定该路径存在凭据问题。
- 当前链接测试核对地址和解析结果，尚未通过真实点击断言 `launchUrl` 调用。解析异常的文本降级分支也没有强制触发的专项测试。

此次复盘没有扩展功能实现。剩余验收项按迁移任务清单保留。

## 上传视频详情补充（2026-12-06）

用户补充主题 `120859` 的上传节点和视频详情响应后，新增 `nodeloc_uploaded_video.json` 最小样本，不保存账号权限字段。上传节点仅含 `data-provider="upload"` 和 `data-video-id`，详情响应包含 `ready` 状态、HLS 主地址、网站相对回退地址、封面、尺寸与时长。

正文卡片点击通过当前 NodeLoc transport 查询 `videos/{sha1}`，校验响应标识、就绪状态与 HTTP(S) 地址后调用外部打开。详情 API 使用会话凭据，外部打开仅传媒体 URI。重复点击期间不重复请求；正文更新、服务替换和组件销毁取消旧请求，账号切换后拒绝旧结果。失败或未就绪时可以再次点击重试。旧 `data-src` 直接打开，不查询详情。

新增 Widget 测试最初因单次 `pump()` 未等待 Dio 异步拦截链而在请求计数处失败。改为 `pumpAndSettle()` 并断言解析节点 URL 后通过，产品点击逻辑无需为此修改。

- 视频服务、上传视频交互、既有正文与启动页面回归共 41 项通过。
- 模型、服务、正文组件、详情页和新增两份测试的定向 `flutter analyze --no-pub` 通过。
- `git diff --check` 通过；渲染子模块无改动；未提交。

上述链接点击自动化覆盖新增上传视频及旧直链行为，未覆盖所有普通外链。封面字段目前仅解析保存，真实设备 HLS 播放仍待验收；未增加内嵌播放器或改变卡片外观。真实 iframe 与展开 Onebox 样本仍待补充。
