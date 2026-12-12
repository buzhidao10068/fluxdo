import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_upload_service.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_upload_toolbar.dart';
import 'package:material_ui/material_ui.dart';

final class _File extends PlatformFile {
  _File({this.size = 3});
  final int size;
  @override
  String get name => 'image.png';
  @override
  Uri get uri => Uri.parse('memory:image.png');
  @override
  Future<int?> length() async => size;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(Uint8List(3));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _success() => ResponseBody.fromString(
  '{"upload":{"id":1,"url":"/uploads/image.png","image":true,'
  '"filename":"image.png","size":3}}',
  201,
);

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late _Adapter adapter;
  late TextEditingController controller;
  late List<bool> busy;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 9, bearerToken: 'token');
    controller = TextEditingController(text: '前后')
      ..selection = const TextSelection.collapsed(offset: 1);
    busy = [];
  });

  tearDown(() {
    transport.close(force: true);
    session.dispose();
    controller.dispose();
  });

  Future<void> open(
    WidgetTester tester,
    Future<ResponseBody> Function(RequestOptions) respond, {
    Future<PlatformFile?> Function(bool)? pickFile,
  }) async {
    adapter = _Adapter(respond);
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    LocaleSettings.setLocale(AppLocale.zh);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocaleUtils.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: NodeLocUploadToolbar(
              transport: transport,
              controller: controller,
              onBusyChanged: busy.add,
              pickFile: pickFile ?? (_) async => _File(),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> pumpPending(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('成功按捕获的光标插入，上传中编辑仍被保留', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('上传图片'));
    await pumpPending(tester);
    expect(busy, [true]);
    expect(find.text('取消'), findsOneWidget);
    controller.value = const TextEditingValue(
      text: '新前后',
      selection: TextSelection.collapsed(offset: 3),
    );
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(
      controller.text,
      '新前\n![image.png](<https://www.nodeloc.com/uploads/image.png>)\n后',
    );
    expect(busy, [true, false]);
  });

  testWidgets('取消上传保留正文并拒收迟到结果', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('上传图片'));
    await pumpPending(tester);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(controller.text, '前后');
    expect(busy, [true, false]);
    expect(adapter.requests, hasLength(1));
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '上传图片'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('离线失败保留正文，只在重新选择后重试附件', (tester) async {
    await open(
      tester,
      (options) async {
        if (adapter.requests.length == 1) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _success();
      },
      pickFile: (attachment) async {
        expect(attachment, isTrue);
        return _File();
      },
    );
    await tester.tap(find.text('上传附件'));
    await tester.pumpAndSettle();
    expect(controller.text, '前后');
    await tester.pump(const Duration(seconds: 40));
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('上传附件'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(
      (adapter.requests.last.data as FormData).fields.single.value,
      'attachment',
    );
    expect(controller.text, contains('/uploads/image.png'));
  });

  testWidgets('切换账号取消上传，新正文不接收旧结果', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('上传图片'));
    await pumpPending(tester);
    session.setAccount(userId: 10, bearerToken: 'other-token');
    controller.text = '新账号正文';
    await tester.pumpAndSettle();
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(controller.text, '新账号正文');
    expect(busy, [true, false]);
  });

  testWidgets('选择器尚未返回时切换账号也不发请求', (tester) async {
    final selected = Completer<PlatformFile?>();
    await open(
      tester,
      (_) async => _success(),
      pickFile: (_) => selected.future,
    );
    await tester.tap(find.text('上传图片'));
    await pumpPending(tester);
    session.setAnonymous();
    selected.complete(_File());
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    expect(controller.text, '前后');
    expect(busy, [true, false]);
  });

  testWidgets('超大文件与关闭选择器均不发送请求', (tester) async {
    var selections = 0;
    await open(
      tester,
      (_) async => _success(),
      pickFile: (_) async {
        selections++;
        return selections == 1
            ? _File(size: NodeLocUploadService.maxFileBytes + 1)
            : null;
      },
    );
    await tester.tap(find.text('上传图片'));
    await tester.pumpAndSettle();
    expect(find.textContaining('15 MiB'), findsOneWidget);
    await tester.tap(find.text('上传图片'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    expect(controller.text, '前后');
    expect(busy, [true, false, true, false]);
  });

  testWidgets('编辑器关闭后旧上传结果不写入正文', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('上传图片'));
    await pumpPending(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(controller.text, '前后');
    expect(tester.takeException(), isNull);
  });
}
