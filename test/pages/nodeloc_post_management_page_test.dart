import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/pages/nodeloc_post_management_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(body), status);

ResponseBody _raw() => _json({
  'raw': '**原始正文**',
  'topic': {'id': 42, 'title': '原标题'},
});

ResponseBody _history({bool restore = false}) => _json({
  'post_id': 12,
  'can_restore': restore,
  'revisions': [
    {
      'number': 2,
      'editor': 'system',
      'changes': {
        'raw': ['旧 Markdown', '新 Markdown'],
        'cooked': ['<p>旧 HTML</p>', '<p>新 HTML</p>'],
      },
    },
  ],
});

ResponseBody _saved() => _json({
  'post': {'id': 12, 'post_number': 2, 'html': '<p>新正文</p>'},
});

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late _Adapter adapter;
  bool? result;
  var trackedWrites = 0;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 9, bearerToken: 'token');
    result = null;
    trackedWrites = 0;
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  Future<void> open(
    WidgetTester tester,
    Future<ResponseBody> Function(RequestOptions) respond, {
    int number = 2,
    bool deleted = false,
    String? deletedBy,
    int? authorId,
    bool canModerate = false,
    Future<void> Function(NodeLocApiException)? onRejected,
    bool settle = true,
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
                    result = await Navigator.of(context).push<bool>(
                      InteractionPageRoute(
                        builder: (_) => NodeLocPostManagementPage(
                          post: NodeLocTopicPost(
                            id: 12,
                            postNumber: number,
                            html: '<p>正文</p>',
                            canEdit: true,
                            canDelete: true,
                            deleted: deleted,
                            deletedBy: deletedBy,
                            authorId: authorId,
                          ),
                          canModerate: canModerate,
                          transport: transport,
                          onRejected: onRejected ?? (_) async {},
                          trackWrite: (_) => trackedWrites++,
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
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      for (var index = 0; index < 5; index++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  testWidgets('保存只提交正文差异，请求期间禁止返回与重复操作，成功返回刷新标记', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (options) async {
      if (options.method == 'PATCH') return pending.future;
      return options.uri.path.endsWith('/raw') ? _raw() : _history();
    });
    await tester.enterText(find.byType(TextField).first, '新正文');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(NodeLocPostManagementPage), findsOneWidget);
    expect(trackedWrites, 1);
    expect(jsonDecode(adapter.requests.last.data as String), {'raw': '新正文'});
    pending.complete(_saved());
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('超时保留输入并禁止重发，手动刷新核对后才能继续编辑', (tester) async {
    await open(tester, (options) async {
      if (options.method == 'PATCH') {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return options.uri.path.endsWith('/raw') ? _raw() : _history();
    });
    await tester.enterText(find.byType(TextField).first, '未确认的修改');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('未确认的修改'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 40));
    expect(adapter.requests.where((r) => r.method == 'PATCH'), hasLength(1));
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('**原始正文**'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('保存被拒绝刷新权限且保留输入，修订读取失败不影响编辑权限', (tester) async {
    var rejected = 0;
    await open(
      tester,
      (options) async {
        if (options.uri.path.endsWith('/raw')) return _raw();
        return _json({
          'error': {'message': 'forbidden'},
        }, 403);
      },
      onRejected: (_) async {
        rejected++;
      },
    );
    expect(rejected, 0);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.enterText(find.byType(TextField).first, '保留正文');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(rejected, 1);
    expect(find.text('保留正文'), findsOneWidget);
    expect(find.text('保存'), findsNothing);
    expect(result, isNull);
  });

  testWidgets('切换账号后清空内容并丢弃迟到的原文响应', (tester) async {
    final pending = Completer<ResponseBody>();
    await open(tester, (options) async {
      return options.uri.path.endsWith('/raw') ? pending.future : _history();
    }, settle: false);
    session.setAccount(userId: 10, bearerToken: 'other');
    pending.complete(_raw());
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);
    expect(result, isNull);
    expect(adapter.requests, hasLength(2));
  });

  testWidgets('匿名只读取公开修订，Markdown 和 HTML 前后值分别显示', (tester) async {
    session.setAnonymous();
    await open(tester, (_) async => _history(restore: true));
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.uri.path, '/api/v1/posts/12/revisions');
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    expect(find.text('旧 Markdown'), findsOneWidget);
    expect(find.text('<p>新 HTML</p>'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('恢复'), findsNothing);
    expect(find.text('删除'), findsNothing);
  });

  testWidgets('删除回复需要确认，取消不请求，确认成功才返回', (tester) async {
    await open(tester, (options) async {
      if (options.method == 'DELETE') return ResponseBody.fromString('', 204);
      return options.uri.path.endsWith('/raw') ? _raw() : _history();
    });
    await tester.ensureVisible(find.text('删除'));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.uri.path, '/api/v1/posts/12');
    expect(result, isTrue);
  });

  testWidgets('首帖不开放删除主题，恢复修订需要二次确认', (tester) async {
    await open(tester, (options) async {
      if (options.method == 'POST') return _saved();
      return options.uri.path.endsWith('/raw')
          ? _raw()
          : _history(restore: true);
    }, number: 1);
    expect(find.text('删除'), findsNothing);
    await tester.ensureVisible(find.byType(ExpansionTile));
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(
      adapter.requests.last.uri.path,
      '/api/v1/posts/12/revisions/2/restore',
    );
    expect(result, isTrue);
  });

  testWidgets('作者删除的回复仅本人可见恢复入口，确认后 POST 并返回刷新标记', (tester) async {
    await open(
      tester,
      (options) async {
        if (options.method == 'POST' && options.uri.path.endsWith('/restore')) {
          return ResponseBody.fromString('', 204);
        }
        return options.uri.path.endsWith('/raw') ? _raw() : _history();
      },
      deleted: true,
      deletedBy: 'author',
      authorId: 9,
    );
    expect(find.text('删除'), findsNothing);
    expect(find.text('恢复'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.uri.path, '/api/v1/posts/12/restore');
    expect(result, isTrue);
  });

  testWidgets('作者删除的回复不会向其他账号显示恢复入口', (tester) async {
    await open(
      tester,
      (options) async =>
          options.uri.path.endsWith('/raw') ? _raw() : _history(),
      deleted: true,
      deletedBy: 'author',
      authorId: 10,
    );
    expect(find.text('恢复'), findsNothing);
    expect(adapter.requests, hasLength(2));
  });

  testWidgets('作者恢复本人回复不依赖原文读取权限', (tester) async {
    await open(
      tester,
      (options) async {
        if (options.method == 'POST') {
          return ResponseBody.fromString('', 204);
        }
        return options.uri.path.endsWith('/raw')
            ? _json({'error': 'forbidden'}, 403)
            : _history();
      },
      deleted: true,
      deletedBy: 'author',
      authorId: 9,
    );
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/posts/12/restore');
    expect(result, isTrue);
  });

  testWidgets('版主删除的回复仅明确有管理权限的账号可见恢复入口', (tester) async {
    await open(
      tester,
      (options) async {
        if (options.method == 'POST') {
          return ResponseBody.fromString('', 204);
        }
        return options.uri.path.endsWith('/raw') ? _raw() : _history();
      },
      deleted: true,
      deletedBy: 'moderator',
      authorId: 10,
      canModerate: true,
    );
    expect(find.text('恢复'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.uri.path, '/api/v1/posts/12/restore');
    expect(result, isTrue);
  });

  for (final deletedBy in [null, 'moderator']) {
    testWidgets('无管理权限时删除类型 $deletedBy 不显示恢复入口', (tester) async {
      await open(
        tester,
        (options) async =>
            options.uri.path.endsWith('/raw') ? _raw() : _history(),
        deleted: true,
        deletedBy: deletedBy,
        authorId: 9,
      );
      expect(find.text('恢复'), findsNothing);
    });
  }
}
