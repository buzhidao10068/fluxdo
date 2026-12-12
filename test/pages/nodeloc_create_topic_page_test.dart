import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_create_topic_page.dart';
import 'package:fluxdo/providers/draft_store_provider.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';
import 'package:fluxdo/widgets/auth/nodeloc_auth_scope.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/memory_draft_store.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.postStatus);
  final int postStatus;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    if (options.uri.path == '/api/v1/preview') {
      return ResponseBody.fromString(
        jsonEncode({'html': '<p>Body text</p>'}),
        200,
      );
    }
    if (options.uri.path == '/api/v1/nodes/vps') {
      return ResponseBody.fromString(
        '{"node":{"id":1,"slug":"vps","name":"VPS"},"posting":{"min_tags":0}}',
        200,
      );
    }
    if (options.uri.path == '/api/v1/topics') {
      return ResponseBody.fromString(
        postStatus == 201
            ? '{"held":true}'
            : '{"error":{"fields":{"title":"invalid"}}}',
        postStatus,
      );
    }
    return ResponseBody.fromString('{}', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  for (final (status, preview) in [(201, false), (422, false), (200, true)]) {
    testWidgets(
      preview
          ? '发主题预览不发布，返回后标题和正文保持原样'
          : status == 201
          ? 'held 确认后清理对应本地草稿'
          : '服务端拒绝时保留输入并保存本地草稿',
      (tester) async {
        final session = NodeLocSession(NodeLocSiteConfig.production)
          ..setAccount(userId: 9, bearerToken: 'token');
        addTearDown(session.dispose);
        final adapter = _Adapter(status);
        final draftStore = MemoryDraftStore();
        final auth = NodeLocAuthController(
          session: session,
          store: InMemorySecretStore(),
          createTransport: (session, language) =>
              NodeLocApiTransport(session: session, acceptLanguage: language),
          clearCache: (_) async {},
        );
        addTearDown(auth.dispose);
        LocaleSettings.setLocale(AppLocale.zh);
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localDraftStoreProvider.overrideWithValue(draftStore),
              sharedPreferencesProvider.overrideWithValue(preferences),
            ],
            child: TranslationProvider(
              child: MaterialApp(
                locale: const Locale('zh'),
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                supportedLocales: AppLocaleUtils.supportedLocales,
                home: NodeLocAuthScope(
                  controller: auth,
                  child: Builder(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => NodeLocAuthScope(
                                controller: auth,
                                child: NodeLocCreateTopicPage(
                                  node: 'vps',
                                  nodeName: 'VPS',
                                  createTransport: (language) =>
                                      NodeLocApiTransport(
                                        session: session,
                                        acceptLanguage: language,
                                        adapter: adapter,
                                      ),
                                ),
                              ),
                            ),
                          ),
                          child: const Text('open'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).at(0), 'New topic');
        await tester.enterText(find.byType(TextFormField).at(1), 'Body text');
        await tester.pump(const Duration(milliseconds: 50));
        if (preview) {
          await tester.ensureVisible(find.text('预览'));
          await tester.tap(find.text('预览'));
          await tester.pumpAndSettle();
          expect(find.byType(NodeLocPostContent), findsOneWidget);
          expect(
            tester
                .widget<NodeLocPostContent>(find.byType(NodeLocPostContent))
                .html,
            '<p>Body text</p>',
          );
          final previews = adapter.requests.where(
            (request) => request.uri.path == '/api/v1/preview',
          );
          expect(previews, hasLength(1));
          expect(jsonDecode(previews.single.data as String), {
            'raw': 'Body text',
          });
          expect(
            adapter.requests.where((request) => request.method == 'POST'),
            hasLength(1),
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField).at(0))
                .controller!
                .text,
            'New topic',
          );
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField).at(1))
                .controller!
                .text,
            'Body text',
          );
          expect(draftStore.entry?.data.title, 'New topic');
          expect(draftStore.entry?.data.reply, 'Body text');
          await tester.pumpWidget(const SizedBox.shrink());
          return;
        }
        await tester.tap(find.text('发布'));
        await tester.pumpAndSettle();
        expect(
          adapter.requests.where(
            (request) => request.uri.path == '/api/v1/topics',
          ),
          hasLength(1),
        );
        if (status == 201) {
          expect(draftStore.entry, isNull);
        } else {
          expect(draftStore.entry?.data.title, 'New topic');
          expect(draftStore.entry?.data.reply, 'Body text');
          expect(find.text('title: invalid'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
