# Android 模拟器保存热重载验证

**结论：保存可以触发 Flutter Hot Reload，并使当前模拟器显示新的 Dart 界面；本机未通过近即时和连续保存的体验验收。**

## 环境

- Windows 宿主机；现有 `<avd-name>` 模拟器 `<device-id>`，Android 17 / API 37.1，`x86_64`（Flutter 目标 `android-x64`）。
- Flutter 3.50.0 / Dart 3.14.0，VS Code 1.148.0，Dart Code / Flutter 扩展 3.146.0。隔离 IDE 配置使用 `files.autoSave=off` 和 `dart.flutterHotReloadOnSave=allIfDirty`。
- 调试产物位于 `build/app/outputs/flutter-apk/app-debug.apk`，应用 `com.github.lingyan000.fluxdo` 已在模拟器启动。实测使用 VS Code 连接已运行的应用，等待 DAP 发出 `flutter.appStarted` 后再保存文件。

## 实测证据

| 操作 | 日志与画面 | 结论 |
| --- | --- | --- |
| 把 `lib/pages/onboarding_page.dart` 欢迎页标题从 `FluxDO` 临时改为 `FluxDO TEST`，只在编辑器保存 | 12:21:28 DAP 发出 `hotReload`，`reason: save`；12:22:40 Flutter 报告 `Reloaded 3782 of 8517 libraries in 72,093ms`。应用未重启，热重载前截图（截图仅留本地）与热重载后截图（截图仅留本地）显示标题变化。 | 保存触发和界面更新通过；约 72 秒，未达到近即时反馈。 |
| 恢复原标题并再次保存 | 12:22:42 DAP 再次发出 `hotReload`，`reason: save`；12:22:58 Windows 宿主上的 Dart Analyzer 报 `Out of memory`，12:23:08 Flutter 报 `Lost connection to device`。没有 Flutter 重载完成记录和当次恢复画面。 | 保存触发已确认，第二次重载是否应用到设备未验证。仅凭 DAP 请求响应的 `success: true` 不判重载成功。 |
| 重启原模拟器并启动 FluxDO | `<device-id>` 重新在线，应用 PID 已省略；恢复截图（截图仅留本地）显示原标题 `FluxDO`。`lib/pages/onboarding_page.dart` 和 `pubspec.lock` 无差异。 | 代码和页面已恢复；这是重启后的验证。 |

第一次重载的编译、重载和重组耗时分别为 32,494 ms、12,203 ms、1,712 ms；约 72 秒是 Flutter 报告的该次重载总耗时。多次保存的稳定耗时仍未测得，内存报错与设备掉线的因果关系也未确认。原始证据保存在本地任务目录的 `dap-debug.log`、`editor-smoke.jsonl` 和截图中。


## 复测记录

本轮继续使用在线的 `<device-id>`（<avd-name> / x86_64）。确认设备上的 FluxDO 是 `DEBUGGABLE` 构建，并可重启到欢迎页。为了避免编辑器配置不一致，额外尝试用隔离 VS Code 窗口连接运行中的应用。

复测没有进入源码保存阶段。不同的隔离窗口分别在 DAP 启动前拒绝启动调试，以及启动 attach 后在 Flutter VM Service 转发/连接阶段超时。重启应用取得新服务地址后，以 HTTP 访问 `getVM` 得到 200；这只证明服务端点可达，不能证明调试器已连上。排查确认任务记录里的固定 VM Service URI 会随着应用重启而失效，且手工固定宿主转发端口不可靠。因此没有新的 Hot Reload 完成报告，不能据此判定保存更新通过或失败。本轮未修改产品 Dart 源码，原标题仍显示在模拟器启动页。

结论与原验证一致：首次保存联动曾成功，但耗时约 72 秒；连续保存、重载后是否能即刻更新，以及本轮复测均未得到可靠验证。下一次优先用单一 VS Code Flutter Debug 会话直接启动应用，由扩展负责设备发现和 VM Service 转发。若必须 attach 到运行中的应用，不要复用静态 VM Service 地址或固定端口，先确认设备已被扩展识别，并等待调试会话报告连接 VM Service 后再保存。
## 复测操作

1. 在 VS Code 安装 Dart / Flutter 扩展，使用项目固定的 Flutter SDK，打开仓库，选中 `<device-id>`，用现有 `FluxDO` 配置按 `F5` 进入 Debug。若应用已经由其他工具以 Debug 模式启动，也可从 IDE 连接当前应用的 VM Service，启动和连接二选一。
2. 在本地用户设置开启 `dart.flutterHotReloadOnSave`（本次为 `allIfDirty`），等待应用和调试会话就绪。只改欢迎页 Widget 的一处可见文字，按 `Ctrl+S`；记录 Flutter 报告完成的时间，核对模拟器画面。改回原标题，再做同样一次。不要用手动热重载代替保存验收。
3. 需要排查 Flutter 热重载本身时，在终端单独执行 `just run -- -d <device-id>`，等应用启动后按 `r`。若要连接已运行的 Debug 应用，可用同版本 SDK 的 `flutter attach -d <device-id>`，必要时传 `--debug-url <当前 VM Service 地址>`；不要给 `attach` 传 `--no-pub`。终端按 `r` 只验证交互热重载，不证明保存联动。
4. 本机复测时只保留一个调试会话，关闭无关 IDE 窗口、重复的 Flutter/Dart 进程和构建任务，观察 Windows 内存与提交量，再测连续两次保存。若仍掉线，分别保留 Flutter、Dart Analyzer 与模拟器日志。需要确认调试会话已连接；VM Service HTTP 端点能访问不足以证明 IDE 已经连上。

## Flutter 编辑器复测结果

测试扩展已修正会话名匹配：Dart Code 会在配置名后追加模拟器型号。`node --check` 通过。完整 Gradle 启动未在等待期间发出 `flutter.appStarted`；使用已存在的 x86_64 Debug APK 避开该构建后，安装时模拟器一度离线。冷启动原 `<avd-name>` 后，模拟器恢复为 `<device-id>` / `x86_64`，APK 成功安装，FluxDO 以 PID 已省略 启动。

应用启动后 Flutter DAP 在等待就绪事件时退出，退出码 `3221226505`。同一时间 Dart Code 日志记录 Dart Analyzer 无法创建 `DartWorker` 线程（OS 错误 22，设备状态不正确）。因此这一轮没有收到 `flutter.appStarted`，也没有开始临时改字、保存或截图；不能据此判定本轮保存热重载成功或失败。已发现的并行 Pub 镜像副作用是 `pubspec.lock` 的 399 行改动，应恢复到任务前版本；测试期间没有触碰产品 Dart 页面源码。

低资源重试在隔离 VS Code 用户目录中增加了 Dart Analyzer 的低线程参数、关闭 Flutter DDS，并使用现有 debug APK。Flutter Debug 会话确实启动了模拟器上的 FluxDO（PID 已省略），但约 125 秒后在同步项目文件时终止：`jovial_svg_transformer` 子进程退出码 `-1`，Flutter 报 `Exited (-1)`，DAP 随后退出码 `4294967295`；始终没有 `flutter.appStarted`，所以没有保存源码，也没有执行热重载。期间宿主提交内存峰值约 `82.2 / 84.0 GB`，Dart Analyzer 私有内存增长到约 `3.3 GB`；此后内存回落至约 `73.6 GB`，应视为资源受限环境中的启动/Transformer 故障，不能证明热重载功能本身失败。
本次 Flutter 启动曾因 lockfile 时间戳触发 Pub 解析，生成仅涉及镜像地址和依赖锁定的 lockfile 差异；在确认没有暂存改动后，已仅恢复 `pubspec.lock` 为本任务起始版本。产品源码无改动；继续测试前需先让宿主可提交内存留有充足余量，避免项目级 analyzer 和 SVG Transformer 同时占用资源。

## 后续验证目标

用户决定以后在 Android 真机上测试保存 Dart 界面代码后的 Hot Reload，不再使用 Android 模拟器。当前 Windows 主机上 `<avd-name>` x86_64 AVD 已停止并删除其 AVD 数据目录和 `.ini` 注册文件；Android SDK 与其他设备均未删除。下一步连接用户的 Android 真机，检查 USB 调试授权和 `adb devices` 状态，再使用 Debug 模式完成保存、热重载、还原的验证。
