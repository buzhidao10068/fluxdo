import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_reply.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/pages/nodeloc_reply_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

NodeLocTopicDetail _detail({bool reply = true}) => NodeLocTopicDetail.fromJson({
  'topic': {'id': 42},
  'posts': [],
  'permissions': {'reply': reply},
});

ResponseBody _success() => ResponseBody.fromString(
  '{"held":false,"post":{"id":12,"post_number":2,"html":"<p>ok</p>"}}',
  201,
);

final class _PickedFile extends PlatformFile {
  @override
  String get name => 'image.png';
  @override
  Uri get uri => Uri.parse('memory:image.png');
  @override
  Future<int?> length() async => 3;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(Uint8List(3));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.image);
    return _PickedFile();
  }
}

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late _Adapter adapter;
  NodeLocReplyResult? result;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 9, bearerToken: 'token');
    result = null;
  });

  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  Future<void> open(
    WidgetTester tester,
    Future<ResponseBody> Function(RequestOptions) respond, {
    Future<void> Function(NodeLocApiException)? onRejected,
    NodeLocTopicDetail? Function()? readDetail,
    int? replyToPostNumber,
  }) async {
    adapter = _Adapter(respond);
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    LocaleSettings.setLocale(AppLocale.zh);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context)
                        .push<NodeLocReplyResult>(
                          InteractionPageRoute(
                            builder: (_) => NodeLocReplyPage(
                              transport: transport,
                              readDetail: readDetail ?? () => _detail(),
                              onRejected: onRejected ?? (_) async {},
                              replyToPostNumber: replyToPostNumber,
                            ),
                          ),
                        );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '回复正文');
  }

  Future<void> pumpAsync(WidgetTester tester) async {
    for (var index = 0; index < 5; index++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('上传时禁止发送，成功后回复正文包含图片 Markdown', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker();
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final pending = Completer<ResponseBody>();
    await open(tester, (options) async {
      if (options.uri.path == '/api/v1/uploads') {
        return pending.future;
      }
      return _success();
    });
    final raw = tester.widget<TextField>(find.byType(TextField)).controller!;
    raw.selection = TextSelection.collapsed(offset: raw.text.length);
    await tester.tap(find.text('上传图片'));
    await pumpAsync(tester);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(adapter.requests, hasLength(1));
    pending.complete(
      ResponseBody.fromString(
        '{"upload":{"id":1,"url":"/uploads/image.png","image":true,'
        '"filename":"image.png","size":3}}',
        201,
      ),
    );
    await tester.pumpAndSettle();
    const expected =
        '回复正文\n![image.png](<https://www.nodeloc.com/uploads/image.png>)\n';
    expect(raw.text, expected);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(jsonDecode(adapter.requests.last.data as String), {'raw': expected});
    expect(result?.post?.id, 12);
  });

  testWidgets('预览只请求 preview，返回编辑器后保留正文', (tester) async {
    await open(tester, (options) async {
      if (options.uri.path == '/api/v1/preview') {
        return ResponseBody.fromString(
          jsonEncode({'html': '<p>回复正文 <a href="/topics/42">链接</a></p>'}),
          200,
        );
      }
      return _success();
    });
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocPostContent), findsOneWidget);
    expect(
      tester.widget<NodeLocPostContent>(find.byType(NodeLocPostContent)).html,
      '<p>回复正文 <a href="/topics/42">链接</a></p>',
    );
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.path, '/api/v1/preview');
    expect(jsonDecode(adapter.requests.single.data as String), {'raw': '回复正文'});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '回复正文',
    );
    expect(result, isNull);
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('预览失败可返回，编辑正文保持不变', (tester) async {
    await open(tester, (options) async {
      if (options.uri.path == '/api/v1/preview') {
        return ResponseBody.fromString(
          '{"error":{"message":"preview unavailable"}}',
          503,
        );
      }
      return _success();
    });
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('预览失败，请重试'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '回复正文',
    );
    expect(result, isNull);
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('预览失败后手动重试成功，两次请求均不发布正文', (tester) async {
    await open(tester, (_) async {
      if (adapter.requests.length == 1) {
        return ResponseBody.fromString('{}', 503);
      }
      return ResponseBody.fromString(
        jsonEncode({'html': '<p>重试后的预览</p>'}),
        200,
      );
    });
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('预览失败，请重试'), findsOneWidget);
    expect(adapter.requests, hasLength(1));

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('预览失败，请重试'), findsNothing);
    expect(find.byType(NodeLocPostContent), findsOneWidget);
    expect(
      tester.widget<NodeLocPostContent>(find.byType(NodeLocPostContent)).html,
      '<p>重试后的预览</p>',
    );
    expect(adapter.requests, hasLength(2));
    for (final request in adapter.requests) {
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v1/preview');
      expect(jsonDecode(request.data as String), {'raw': '回复正文'});
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '回复正文',
    );
    expect(result, isNull);
  });

  for (final loaded in [false, true]) {
    testWidgets('预览${loaded ? '显示后' : '请求中'}切换账号，清除旧内容且不自动重取', (
      tester,
    ) async {
      final pending = Completer<ResponseBody>();
      final started = Completer<void>();
      await open(tester, (_) {
        started.complete();
        return pending.future;
      });
      await tester.tap(find.text('预览'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await started.future;

      void completePreview() => pending.complete(
        ResponseBody.fromString(
          jsonEncode({'html': '<p>旧账号的预览</p>'}),
          200,
        ),
      );
      if (loaded) {
        completePreview();
        await tester.pumpAndSettle();
        expect(find.byType(NodeLocPostContent), findsOneWidget);
      }
      session.setAccount(userId: 10, bearerToken: 'token');
      if (!loaded) completePreview();
      await tester.pumpAndSettle();
      expect(find.byType(NodeLocPostContent), findsNothing);
      expect(find.text('预览失败，请重试'), findsOneWidget);
      expect(adapter.requests, hasLength(1));

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(adapter.requests, hasLength(1));
      expect(find.byType(NodeLocPostContent), findsNothing);
      expect(result, isNull);
    });
  }

  testWidgets('字段拒绝保留正文，仅手动重试发出下一次请求', (tester) async {
    await open(tester, (_) async {
      if (adapter.requests.length == 1) {
        return ResponseBody.fromString(
          '{"error":{"fields":{"raw":"invalid"}}}',
          422,
        );
      }
      return _success();
    }, replyToPostNumber: 1);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(find.textContaining('raw: invalid'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '回复正文',
    );
    await tester.pump(const Duration(seconds: 40));
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(jsonDecode(adapter.requests.last.data as String), {
      'raw': '回复正文',
      'reply_to_post_number': 1,
    });
    expect(result?.post?.postNumber, 2);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('请求中禁用重复提交及返回，正文不被编辑', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('发送'));
    await pumpAsync(tester);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(NodeLocReplyPage), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(result?.post?.id, 12);
  });

  testWidgets('held 显示审核提示，确认后不返回可注入的帖子', (tester) async {
    await open(
      tester,
      (_) async => ResponseBody.fromString('{"held":true}', 201),
    );
    await tester.tap(find.text('发送'));
    await pumpAsync(tester);
    expect(find.text('回复已提交，正在等待审核'), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('确定'));
    await pumpAsync(tester);
    expect(find.text('open'), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('账号切换清空正文，旧成功响应不关闭新账号编辑页', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (_) => pending.future);
    await tester.tap(find.text('发送'));
    await pumpAsync(tester);
    session.setAccount(userId: 10, bearerToken: 'new-token');
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
    await tester.enterText(find.byType(TextField), '新账号正文');
    pending.complete(_success());
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '新账号正文',
    );
    expect(result, isNull);
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('权限拒绝等待刷新，重试使用新权限并保留正文', (tester) async {
    final refreshed = Completer<void>();
    var detail = _detail();
    var rejections = 0;
    await open(
      tester,
      (_) async =>
          ResponseBody.fromString('{"error":{"code":"topic_closed"}}', 403),
      onRejected: (_) async {
        rejections++;
        await refreshed.future;
        detail = _detail(reply: false);
      },
      readDetail: () => detail,
    );
    await tester.tap(find.text('发送'));
    await pumpAsync(tester);
    expect(rejections, 1);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    refreshed.complete();
    await pumpAsync(tester);
    expect(find.text('回复正文'), findsOneWidget);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(1));
    expect(find.textContaining('当前账号无权回复此主题'), findsOneWidget);
  });

  testWidgets('限流等待期间保留正文且不发送请求，等待结束后允许手动重试', (tester) async {
    await open(tester, (_) async {
      if (adapter.requests.length == 1) {
        return ResponseBody.fromString(
          '{"error":{"code":"rate_limited"}}',
          429,
          headers: {
            'retry-after': ['30'],
          },
        );
      }
      return _success();
    });
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(find.text('回复正文'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 29));
    expect(adapter.requests, hasLength(1));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(adapter.requests, hasLength(1));
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(result?.post?.id, 12);
  });

  for (final protocolError in [false, true]) {
    testWidgets('${protocolError ? '协议错误' : '超时'}保留正文并提示核对主题，不自动重发', (
      tester,
    ) async {
      await open(tester, (options) async {
        if (protocolError) return ResponseBody.fromString('{}', 201);
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      });
      await tester.tap(find.text('发送'));
      await pumpAsync(tester);
      expect(find.text('回复正文'), findsOneWidget);
      expect(find.textContaining('请先检查主题'), findsOneWidget);
      await tester.pump(const Duration(seconds: 40));
      expect(adapter.requests, hasLength(1));
      expect(find.byType(NodeLocReplyPage), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
    });
  }
}
