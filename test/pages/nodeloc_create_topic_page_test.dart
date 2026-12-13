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
import 'package:fluxdo/services/nodeloc/nodeloc_local_draft_store.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';
import 'package:fluxdo/widgets/auth/nodeloc_auth_scope.dart';
import 'package:fluxdo/widgets/nodeloc/nodeloc_post_content.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/memory_draft_store.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.postStatus, [this.scenario = '']);
  final int postStatus;
  final String scenario;
  bool deleted = false;
  bool resolved = false;
  final requests = <RequestOptions>[];

  Map<String, dynamic> get draft => {
    'key': 'new_topic:existing',
    'data': {
      'node': 'vps',
      'title': 'Latest title',
      'raw': 'Latest body',
      'future_field': {'keep': true},
    },
    'revision': 5,
    'conflict': resolved ? null : {'device': 'pc'},
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    if (options.uri.path == '/api/v1/drafts') {
      return ResponseBody.fromString(
        jsonEncode({
          'drafts': [
            if (scenario.isNotEmpty && !deleted)
              {
                ...draft,
                'data': {'node': 'vps', 'title': 'Old list title'},
              },
            if (scenario.isNotEmpty)
              {
                ...draft,
                'key': 'new_topic:other',
                'data': {'node': 'other', 'title': 'Other node'},
              },
          ],
        }),
        200,
      );
    }
    if (options.uri.path.startsWith('/api/v1/drafts/')) {
      if (options.method == 'DELETE') {
        deleted = true;
        return ResponseBody.fromString('', 204);
      }
      if (options.method == 'GET') {
        return ResponseBody.fromString(jsonEncode({'draft': draft}), 200);
      }
      if (options.method == 'POST') resolved = true;
      return ResponseBody.fromString('{"revision":5}', 200);
    }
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

class _MemoryNodeLocDraftStore implements NodeLocLocalDraftStore {
  final entries = <String, NodeLocLocalDraft>{};

  @override
  Future<NodeLocLocalDraft?> read(String account, String draftKey) async =>
      entries['$account/$draftKey'];

  @override
  Future<void> write({
    required String account,
    required String draftKey,
    required String? cloudKey,
    required Map<String, dynamic> data,
    required int revision,
  }) async {
    entries['$account/$draftKey'] = NodeLocLocalDraft(
      key: cloudKey,
      data: data,
      revision: revision,
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<void> delete(String account, String draftKey) async {
    entries.remove('$account/$draftKey');
  }
}

void main() {
  for (final (status, preview, scenario) in [
    (201, false, ''),
    (422, false, ''),
    (200, true, ''),
    (200, false, 'delete'),
    (200, false, 'held'),
    (200, false, 'current'),
  ]) {
    testWidgets(
      scenario.isNotEmpty
          ? '云端草稿最新恢复及 $scenario 操作保留本地快照'
          : preview
          ? '发主题预览不发布，返回后标题和正文保持原样'
          : status == 201
          ? 'held 确认后清理对应本地草稿'
          : '服务端拒绝时保留输入并保存本地草稿',
      (tester) async {
        final session = NodeLocSession(NodeLocSiteConfig.production)
          ..setAccount(userId: 9, bearerToken: 'token');
        addTearDown(session.dispose);
        final adapter = _Adapter(status, scenario);
        final draftStore = MemoryDraftStore();
        final nodeLocDraftStore = _MemoryNodeLocDraftStore();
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
              nodeLocLocalDraftStoreProvider.overrideWithValue(
                nodeLocDraftStore,
              ),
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
        if (scenario.isNotEmpty) {
          expect(find.text('Other node'), findsNothing);
          await tester.tap(find.text('Old list title'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField).first)
                .controller!
                .text,
            'Latest title',
          );
          if (scenario == 'delete') {
            await tester.enterText(
              find.byType(TextFormField).first,
              'Local edit',
            );
            await tester.pump(const Duration(milliseconds: 50));
            await tester.tap(find.byTooltip('删除云端草稿'));
            await tester.pumpAndSettle();
            await tester.pump(const Duration(seconds: 1));
            expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
            expect(nodeLocDraftStore.entries.values.single.key, isNull);
            expect(
              nodeLocDraftStore.entries.values.single.data['title'],
              'Local edit',
            );
          } else {
            await tester.tap(
              find.text(scenario == 'held' ? '用电脑上的版本' : '保留这个'),
            );
            await tester.pumpAndSettle();
            final conflict = adapter.requests.singleWhere(
              (r) => r.method == 'POST',
            );
            expect(jsonDecode(conflict.data as String), {'use': scenario});
            expect(
              nodeLocDraftStore.entries.values.single.data['future_field'],
              {'keep': true},
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
          return;
        }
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
