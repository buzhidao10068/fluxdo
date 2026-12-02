import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/main.dart' show androidMiniAppWindowMain;
import 'package:fluxdo/modules/mini_apps/mini_app_window_app.dart';
import 'package:fluxdo/modules/mini_apps/mini_app_window_startup.dart';
import 'package:fluxdo/services/local_notification_service.dart'
    show navigatorKey;
import 'package:m3e_ui/m3e_ui.dart';

void main() {
  testWidgets('启动未完成也绘制加载和关闭入口，完成后交给运行页', (tester) async {
    final initialize = Completer<Widget>();
    var closes = 0;
    await tester.pumpWidget(
      MiniAppWindowStartup(
        initialize: () => initialize.future,
        onClose: () => closes++,
      ),
    );
    expect(find.byType(LoadingSpinner), findsOneWidget);
    expect(find.byType(CloseButton), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    expect(closes, 1);
    await tester.binding.handlePopRoute();
    expect(closes, 2);
    initialize.complete(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('完整运行页')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('完整运行页'), findsOneWidget);
    expect(find.byType(LoadingSpinner), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首帧前初始化失败可见可重试，重试成功替换错误页', (tester) async {
    var attempts = 0;
    final retry = Completer<Widget>();
    await tester.pumpWidget(
      MiniAppWindowStartup(
        initialize: () {
          attempts++;
          return attempts == 1
              ? Future.error(PlatformException(code: 'BOOTSTRAP_FAILED'))
              : retry.future;
        },
        onClose: () {},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppEmptyState), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(attempts, 2);
    expect(find.byType(LoadingSpinner), findsOneWidget);
    retry.complete(const MaterialApp(home: Text('已恢复')));
    await tester.pumpAndSettle();
    expect(find.text('已恢复'), findsOneWidget);
    expect(find.byType(AppEmptyState), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('遗留移动端微应用入口不向宿主要会话，也不挂载微应用窗口', (tester) async {
    const bridge = MethodChannel('com.fluxdo/mini_app_windows');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        bridge,
        null,
      );
    });
    await androidMiniAppWindowMain();
    await miniAppWindowMain();
    await tester.pump();
    expect(calls, isEmpty);
    expect(find.byType(MiniAppWindowStartup), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
