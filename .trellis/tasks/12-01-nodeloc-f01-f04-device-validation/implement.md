# Android 真机执行顺序

- [x] 检查物理设备、Android 版本及两个既有包版本。
- [x] 确认现有 APK 过期，选用独立测试包名。
- [x] 构建当前 F03/F04 候选版并记录来源、签名与哈希。
- [x] 安装候选版，冷启动并采集应用证据。
- [x] 验证目录加载、搜索、空结果、分页和刷新（设备 UI 范围；协议证据仍待补）。
- [x] 验证后台恢复、关闭、旧深链与旧回调隔离（新装范围；原位升级仍待补）。
- [x] 在可恢复条件下验证断网/重试。
- [x] 对身份切换、204、业务错误及原位升级逐项记录结论或缺失条件。
- [x] 检查证据范围、任务状态和工作区范围，汇总结果（原始截图仅本地保留，分享前裁除状态栏）。

## 2026-12-02 构建与空间清理

- 当前原生构建在生成 `libfluxdo_net.a` 时因 D 盘空间不足失败，尚未安装候选版。用户要求优先清理本仓库。
- 已停止 Gradle 守护进程；清理清单保存在 `build/android-device-validation/cleanup-20261202.json`。仅清理可再生编译缓存，保留当前 ARM64 网络核心缓存、libclang、验收脚本、安装包和 Windows 虚拟机证据。
- Gradle 独立包脚本已改为通过 extensions 获取 Android 配置，并从旧插件清单推导缺失 namespace；后者尚待重新构建验证。
- 后续恢复构建应串行执行、限制 Gradle worker 和堆内存，避免重复出现虚拟内存不足。

## 恢复构建诊断

- ARM64 网络核心已于恢复执行时成功构建，耗时约 5 分钟；使用保留缓存和 Cargo jobs=2。
- Flutter 启动脚本在沙箱内无法写入仓库外 SDK 缓存锁，会无输出循环；终止本次进程并获准访问 SDK 缓存后恢复。
- Gradle 的 namespace 缺失和 CargoKit `applicationVariants for java.lang.String` 都来自 PowerShell 对未引用 `-Pandroid.overridePathCheck=true` 的参数解析。将所有 `-P...` 参数整体加单引号后，`android` 属性恢复为 Android extension，Gradle help 通过。
- 已撤销 namespace 兼容补丁，最终 init script 只修改独立包名和禁用不匹配的 GoogleServices 任务。当前正在执行 assembleDebug，尚未安装。

## 候选包完成，等待设备允许安装

- assembleDebug 成功（12m44s，877 tasks）；APK 为 `build/app/outputs/apk/debug/app-debug.apk`，0.2.31 / 2026112011，ARM64 debug。
- aapt 确认包名 `com.buzhidao10068.fluxdo.nodeloc.validation`；apksigner 验签通过，Android Debug 签名。来源与哈希见 `build/android-device-validation/candidate.json`、`apk-signature.txt`。
- 两次 `adb -d install --user 0` 均返回 `INSTALL_FAILED_ABORTED: User rejected permissions`。未绕过设备确认；候选包未安装，UI 验收全部尚未执行。
- 复核两个既有包版本仍为正式包 0.2.31 / 2026112011、CI 包 0.2.29 / 2026102016。未卸载或清除任何应用数据。
- 下一步：维护者在手机允许 USB 安装后，复用现有 APK 重试安装，无需重新构建。成功后按本文件清单开始冷启动与目录验收。
- 构建后 D 盘可用约 19.51 GiB；不要再次执行旧清理脚本以免删掉刚恢复的缓存。

## 安装成功与首轮设备证据

- 用户完成安装，包管理器确认独立验收包 0.2.31 / 2026112011，首次安装时间 2026-12-02 20:44:32；前述安装阻塞已解除。
- force-stop 后启动 MainActivity，系统返回 COLD / Status ok。`build/android-device-validation/01-cold-start.png` 及 XML 显示 NodeLoc、真实匿名节点名称/slug；截图可见“互联网服务”与“杂谈”等子节点缩进。尚未采集 HTTP 状态码，不以 UI 推断传输细节。
- 设备的 `dumpsys window windows` 不含焦点字段，改用 `dumpsys window` 后完成截图；仍强制核对独立包在前台。
- 搜索操作前后设备自动锁屏，焦点为 SystemUI NotificationShade，policy 显示 keyguard showing=true / SCREEN_STATE_OFF。搜索输入未取得应用证据，不记为通过；需用户解锁继续，不更改锁屏设置。
- 包限定的 `fluxdo://topic/123`、`discourse://topic/123`、无凭据旧授权回调全部 unable to resolve；显式 MiniAppWindowActivity 返回 Error type 3。见 `legacy-intents.json`。仅证明当前安装的入口拒绝，不能替代旧版覆盖升级或历史任务恢复。
- 应用 PID 限定日志未匹配 FATAL EXCEPTION、Unhandled Exception、E/flutter、SocketException、DioException；debug 启动日志存在卡顿和厂商图形告警，不据此判定性能验收通过。
- 待执行：搜索/空结果、加载更多、两种刷新、快速关键词、后台/关闭恢复、显式旧 Intent 的界面行为、断网恢复。真实登录身份、204/业务错误、同包同签名升级仍缺验证条件。任务保持 in_progress。

## 解锁后完成匿名目录交互验收

- 解锁后已完成搜索 o 与 oracle、空结果、清除、加载第二页、工具栏和下拉刷新、连续关键词、HOME 恢复、BACK 重开、进程重启、显式旧链接/旧回调及冷启动旧回调。
- 工具栏刷新和下拉刷新分别执行断网/联网重试，均观察到加载失败并在联网重试后恢复。Wi-Fi 和移动数据均已恢复到测试前开启状态。
- 详细逐项结果与证据索引：`build/android-device-validation/device-results.md`。快照按实际字段值判定，不把输入法候选或加载中画面当成功结果。
- 当前可执行的匿名 UI 路径已完成；HTTP 状态码/JSON/cursor/请求数、真实登录身份、真实 204/业务错误、同包同签名覆盖升级仍未完成。连续关键词未控制响应乱序；翻页未遍历所有页面。保持 in_progress，不宣称 F01–F04 全部验收通过。

## 真机 HTTP 与完整分页补测

- 通过已安装 APK 的 Dart VM HTTP profiler 取得真实设备请求；未重建候选或修改 adapter。已记录真实 200、401 unauthorized、404 not_found、405 method_not_allowed。
- 搜索 o 完整分页 14 次请求、263 个不同节点，cursor 链全部匹配；末页省略 next_cursor，之后 3 次 loadMore 未新增请求。搜索通过 UI，后续分页通过现有 controller 的 VM 调用。
- 匿名 POST auth/logout 实际返回 204，空正文被 transport 解码为 null；POST auth/login 空对象实际返回 422 captcha_required，保留 fields.captcha。没有使用凭据或创建账号。这不能替代已登录退出、令牌撤销或身份切换。
- 证据为 build/android-device-validation/43–49 对应 JSON，汇总见 device-results.md。原始记录不包含授权或 Cookie 头。
- 历史升级包正在独立 worktree 以 F03 父提交产品源码构建；来源是历史产品源码加当前依赖缓存，不是原始发行包复现。真实身份、历史已登录微应用和后台通知仍未完成，任务继续 in_progress。

## 历史包完成与手机存储阻塞

- 历史包构建成功并通过 aapt/apksigner；与候选包同 applicationId、同签名、同版本号，具体元数据见本地 upgrade/artifact-comparison.json。后续只能表述为同版本覆盖，不能表述为递增版本发布升级。
- 旧包 `install -r --user 0` 被系统拒绝：Requested internal only, but not enough space；手机内部空间仅约 229 MiB。安装会话未创建，当前候选最后更新时间不变，无需重新安装恢复。没有清除手机数据。
- 两种旧主题 URI 分别 force-stop 后显式冷启动，均显示 NodeLoc 真实目录；见 51-52-cold-legacy-topics.json 和截图/XML。
- 真机 controller 的 or→ora→oracle 防抖补测仅发出 1 次 HTTP 200；见 50-debounce-summary.json。不替代乱序响应或键盘时序测试。
- 下一步：手机释放空间后复用现有历史 APK 和候选备份继续升级夹具验收，不需重建。真实登录身份、微应用内容及后台通知仍待条件，任务保持 in_progress。

## 空间恢复后的覆盖结果

- 用户释放手机空间后，两次覆盖安装成功，当前候选 APK 已恢复且设备哈希与备份一致。同包名、同 debug 签名、同版本号；首次安装时间不变，私有测试标记保留。
- 历史 MethodChannel 实际创建原生微应用 task 21893。覆盖后该任务仍有空记录（Activities=[]），旧 Activity 显式启动报 Error type 3；task focus 后仍在候选主页面。历史任务清理不能判通过，真实最近任务点击恢复尚未完成。
- 旧后台 enable(1) 夹具因 navigator context 为空失败，没有启动前台通知服务；真实已运行通知跨升级恢复未执行。无账号凭据、无完整微应用宿主 session，不以夹具代替真实登录场景。
- 候选冷启动成功且显示 NodeLoc 真实目录。结束时手机可用 3,647,712 KiB，约 3.74 GB；code_cache 约 21 KiB、cache 约 141 KiB。移除本次 ADB 转发与 UI XML，未清除应用数据。
- 详见 build/android-device-validation/device-results.md 与 upgrade/overlay-result.json、final-device-state.json。产品源码未修改，本轮未提交或推送；任务仍为 in_progress，剩余身份、历史任务与通知恢复不标完成。
