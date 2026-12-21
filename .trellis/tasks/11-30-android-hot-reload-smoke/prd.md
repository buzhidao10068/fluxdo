# 验证 Android 模拟器 Flutter Hot Reload

## Goal

在当前运行的 x86_64 Android 模拟器上验证「保存 Dart 界面代码 → 自动 Hot Reload → 模拟器显示更新」。

## Scope

- 使用仓库现有 Flutter SDK 和 Android 真机验证保存 Dart 界面代码后的自动 Hot Reload；不再使用模拟器。
- 只在现有页面增加易识别的临时界面标记，保存后观察设备画面；随后还原并再次保存。两次均不手动触发热重载。
- 记录开发环境、运行方式和实际验证结果，为之后在 Flutter 页面中快速迭代建立可靠操作路径。
- 不接入 NodeLoc API，不改变产品界面、Android 原生代码、依赖或共享 IDE 配置。

## Acceptance Criteria

- [x] 当时的 `Pixel_10_Pro` 模拟器在线，`adb shell uname -m` 返回 `x86_64`，且 Flutter 将其识别为 `android-x64` 调试设备；该 AVD 已按用户要求删除。
- [x] FluxDO Android debug 实例曾在模拟器启动；后续真机验证待进行。
- [x] 只保存临时 Dart Widget 变更，调试会话自动报告 Hot Reload 成功，且无需重启应用即可在模拟器画面确认新标记。本次耗时约 72 秒。
- [ ] 还原标记并只保存文件后，调试会话成功完成第二次 Hot Reload，模拟器无需重启即可恢复原标题。原测试和本轮复测都未确认。
- [ ] 当前环境下能近即时看到保存结果。首次热重载约 72 秒，复测阶段无法建立可用的 VM Service 调试连接，未得到新的保存耗时。
- [x] 已还原临时源文件改动，并在重启后确认测试页面恢复原标题。
- [x] 已记录 IDE 保存热重载和命令行交互热重载的操作，以及本次运行的限制，见 `session-notes.md`。
- [x] `git diff --check` 通过，保留任务开始前的用户工作区改动。
