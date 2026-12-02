import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/services.dart';

import 'mini_app_window_bridge.dart';

const _controls = MethodChannel('com.fluxdo/mini_app_window_controls');

/// 历史系统入口保留为空操作，升级后的旧微应用窗口不会启动宿主请求。
@pragma('vm:entry-point')
Future<void> miniAppWindowMain() async {}

/// 关闭桌面系统启动器遗留的微应用子窗口。
Future<bool> closeLegacyDesktopMiniAppWindow() async {
  if (!MiniAppWindowBridge.desktop) return false;
  final desktop = await WindowController.fromCurrentEngine();
  if (desktop.arguments.isEmpty) return false;
  final args = jsonDecode(desktop.arguments) as Map;
  if (args['type'] != 'miniApp') return false;
  await _controls.invokeMethod<void>('close');
  return true;
}

/// 保留旧调用点的符号兼容，不再创建独立微应用窗口。
Future<bool> startMiniAppWindow() async => false;
