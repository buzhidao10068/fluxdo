import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_post_management.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_post_management_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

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

NodeLocTopicPost _post({int number = 2, bool allowed = true}) =>
    NodeLocTopicPost.fromJson({
      'id': 1080310,
      'post_number': number,
      'html': '<p>正文</p>',
      'can_edit': allowed,
      'can_delete': allowed,
    });

NodeLocTopicPost _deletedPost({
  int authorId = 58513,
  String? deletedBy = 'author',
  bool deleted = true,
}) => NodeLocTopicPost.fromJson({
  'id': 1108605,
  'post_number': 2,
  'html': '',
  'author_id': authorId,
  'deleted': deleted,
  'deleted_by': deletedBy,
});

ResponseBody _json(Object json, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(json), status);

void main() {
  late NodeLocSession session;
  late NodeLocApiTransport transport;
  late NodeLocPostManagementService service;
  late _Adapter adapter;

  void connect(Future<ResponseBody> Function(RequestOptions) respond) {
    adapter = _Adapter(respond);
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    service = NodeLocPostManagementService(transport);
  }

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'token');
  });
  tearDown(() {
    transport.close(force: true);
    session.dispose();
  });

  test('真实样本结构保留 Markdown、主题元数据及动态修订前后值', () async {
    const raw = '**FlClash RS · 多平台代理客户端**\n> [!quote]+ 引用';
    connect(
      (options) async => options.uri.path.endsWith('/raw')
          ? _json({
              'raw': raw,
              'topic': {
                'id': 119568,
                'title': 'FlClash RS版本',
                'node': 'buzhidaoblog',
                'tags': [],
                'min_trust_level': 0,
                'login_only': false,
                'mine': true,
              },
            })
          : _json({
              'post_id': 1080310,
              'can_restore': true,
              'revisions': [
                {
                  'number': 2,
                  'editor': 'system',
                  'reason': '下载图片的本地副本',
                  'created_at': '2026-11-09T15:31:28.703432+08:00',
                  'raw': ['旧正文', '新正文'],
                  'changes': {
                    'raw': ['旧正文', '新正文'],
                    'cooked': ['<p>旧</p>', '<p>新</p>'],
                    'edit_reason': [null, '下载图片的本地副本'],
                    'extra': [
                      {'a': 1},
                      {'a': 2},
                    ],
                  },
                },
              ],
            }),
    );
    final before = await service.raw(1080310, session.scope);
    final history = await service.revisions(1080310, session.scope);
    expect(before.raw, raw);
    expect(before.topic?['title'], 'FlClash RS版本');
    final revision = history.revisions.single;
    expect(revision.changes['cooked']?.after, '<p>新</p>');
    expect(revision.changes['edit_reason']?.before, isNull);
    expect(revision.changes['extra']?.after, {'a': 2});
    expect(
      revision.createdAt?.toUtc(),
      DateTime.utc(2026, 11, 9, 7, 31, 28, 703, 432),
    );
    final topLevel = NodeLocPostRevision.fromJson({
      'number': 2,
      'editor': 'system',
      'raw': ['旧正文', '新正文'],
      'cooked': ['<p>旧</p>', '<p>新</p>'],
      'edit_reason': [null, '下载图片的本地副本'],
    });
    expect(topLevel.changes['cooked']?.after, '<p>新</p>');
    expect(topLevel.changes['edit_reason']?.before, isNull);
    expect(() => NodeLocRevisionChange.fromJson(['旧']), throwsFormatException);
    expect(
      () => NodeLocPostRaw.fromJson({
        'raw': 'x',
        'topic': {'title': 1},
      }),
      throwsFormatException,
    );
  });

  test('编辑只发送差异字段，无改动不请求，不透传读取元数据', () async {
    connect(
      (_) async => _json({
        'post': {'id': 1080310, 'post_number': 1, 'html': '<p>新正文</p>'},
      }),
    );
    final before = NodeLocPostRaw('旧正文', {
      'title': '原标题',
      'tags': ['a'],
      'node': 'blog',
      'min_trust_level': 0,
      'login_only': false,
      'mine': true,
    });
    expect(
      await service.edit(
        post: _post(number: 1),
        before: before,
        edit: const NodeLocPostEdit(raw: '旧正文', reason: '原因'),
        scope: session.scope,
      ),
      isNull,
    );
    await service.edit(
      post: _post(number: 1),
      before: before,
      edit: const NodeLocPostEdit(
        raw: '新正文',
        title: '原标题',
        tags: ['a'],
        loginOnly: true,
        reason: '原因',
      ),
      scope: session.scope,
    );
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.method, 'PATCH');
    expect(jsonDecode(adapter.requests.single.data as String), {
      'raw': '新正文',
      'login_only': true,
      'reason': '原因',
    });
    expect(
      () => const NodeLocPostEdit(
        raw: 'x',
        title: '标题',
      ).changesFrom(before, firstPost: false),
      throwsArgumentError,
    );
    expect(
      () => const NodeLocPostEdit(
        raw: 'x',
        node: 'new',
      ).changesFrom(NodeLocPostRaw('old', null), firstPost: true),
      throwsArgumentError,
    );
  });

  test('匿名、权限缺失、首帖删除和未经确认的主题删除不发请求', () async {
    connect((_) async => _json({}));
    await expectLater(
      service.edit(
        post: _post(allowed: false),
        before: NodeLocPostRaw('old', null),
        edit: const NodeLocPostEdit(raw: 'new'),
        scope: session.scope,
      ),
      throwsStateError,
    );
    await expectLater(
      service.deletePost(_post(number: 1), session.scope),
      throwsStateError,
    );
    await expectLater(
      service.deletePost(_post(allowed: false), session.scope),
      throwsStateError,
    );
    await expectLater(
      service.deleteTopic(119568, canDeleteTopic: false, scope: session.scope),
      throwsStateError,
    );
    session.setAnonymous();
    await expectLater(service.raw(1080310, session.scope), throwsStateError);
    await expectLater(
      service.deletePost(_post(), session.scope),
      throwsStateError,
    );
    expect(adapter.requests, isEmpty);
    expect(
      _post(allowed: false).withViewerState(bookmarked: true).canEdit,
      isFalse,
    );
    expect(_post().withViewerState(bookmarked: true).canDelete, isTrue);
  });

  test('删除回复使用 204，恢复只允许响应授权的修订', () async {
    connect(
      (options) async => options.method == 'DELETE'
          ? ResponseBody.fromString('', 204)
          : _json({
              'post': {'id': 1080310, 'post_number': 2, 'html': '<p>恢复</p>'},
            }),
    );
    await service.deletePost(_post(), session.scope);
    final history = NodeLocPostRevisions.fromJson({
      'post_id': 1080310,
      'can_restore': true,
      'revisions': [
        {'number': 2, 'editor': 'system', 'changes': <String, dynamic>{}},
      ],
    });
    expect(() => service.restore(history, 3, session.scope), throwsStateError);
    final restored = await service.restore(history, 2, session.scope);
    expect(restored.html, '<p>恢复</p>');
    expect(adapter.requests.map((r) => r.uri.path), [
      '/api/v1/posts/1080310',
      '/api/v1/posts/1080310/revisions/2/restore',
    ]);
  });

  test('恢复已删除帖子使用独立路由、空请求体和 204 响应', () async {
    connect((_) async => ResponseBody.fromString('', 204));
    await service.restorePost(
      _deletedPost(),
      viewerId: 58513,
      scope: session.scope,
    );
    final request = adapter.requests.single;
    expect(request.method, 'POST');
    expect(request.uri.path, '/api/v1/posts/1108605/restore');
    expect(request.data, isNull);
    expect(request.queryParameters, isEmpty);
    expect(_deletedPost().deleted, isTrue);
    expect(_deletedPost().deletedBy, 'author');
    final copied = _deletedPost().withViewerState(bookmarked: true);
    expect(copied.deleted, isTrue);
    expect(copied.deletedBy, 'author');
  });

  test('恢复帖子按删除者和明确角色权限校验，其他情况不发请求', () async {
    connect((_) async => ResponseBody.fromString('', 204));
    await expectLater(
      service.restorePost(_deletedPost(), viewerId: 10, scope: session.scope),
      throwsStateError,
    );
    await expectLater(
      service.restorePost(
        _deletedPost(authorId: 10),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsStateError,
    );
    await expectLater(
      service.restorePost(
        _deletedPost(deletedBy: 'moderator'),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsStateError,
    );
    await service.restorePost(
      _deletedPost(deletedBy: 'moderator', authorId: 10),
      viewerId: 58513,
      scope: session.scope,
      canModerate: true,
    );
    expect(adapter.requests.single.uri.path, '/api/v1/posts/1108605/restore');
    adapter.requests.clear();
    await expectLater(
      service.restorePost(
        _deletedPost(deletedBy: null),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsStateError,
    );
    await expectLater(
      service.restorePost(
        const NodeLocTopicPost(
          id: 0,
          postNumber: 2,
          html: '',
          authorId: 58513,
          deleted: true,
          deletedBy: 'author',
        ),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsArgumentError,
    );
    await expectLater(
      service.restorePost(
        _deletedPost(deleted: false),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsStateError,
    );
    session.setAnonymous();
    await expectLater(
      service.restorePost(
        _deletedPost(),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsStateError,
    );
    expect(adapter.requests, isEmpty);
  });

  test('恢复帖子保留服务端拒绝及限流，不接受 200 或自动重试', () async {
    var status = 403;
    connect((_) async => _json({'error': 'restore_rejected'}, status));
    for (final code in [401, 403, 404, 409, 429, 500, 200]) {
      status = code;
      await expectLater(
        service.restorePost(
          _deletedPost(),
          viewerId: 58513,
          scope: session.scope,
        ),
        throwsA(
          code == 200
              ? isA<NodeLocProtocolException>()
              : isA<NodeLocApiException>().having(
                  (e) => e.statusCode,
                  'statusCode',
                  code,
                ),
        ),
      );
    }
    expect(adapter.requests, hasLength(7));
  });

  test('恢复帖子超时不重试，换号拒收迟到结果及旧会话请求', () async {
    connect((options) async {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    });
    await expectLater(
      service.restorePost(
        _deletedPost(),
        viewerId: 58513,
        scope: session.scope,
      ),
      throwsA(isA<NodeLocTransportException>()),
    );
    expect(adapter.requests, hasLength(1));
    transport.close(force: true);

    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    connect((_) {
      started.complete();
      return pending.future;
    });
    final scope = session.scope;
    final assertion = expectLater(
      service.restorePost(_deletedPost(), viewerId: 58513, scope: scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await started.future;
    session.setAccount(userId: 2, bearerToken: 'other');
    pending.complete(ResponseBody.fromString('', 204));
    await assertion;
    await expectLater(
      service.restorePost(_deletedPost(), viewerId: 58513, scope: scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(adapter.requests, hasLength(1));
  });

  test('写入超时、拒绝及成功载荷异常均不自动重试', () async {
    var calls = 0;
    connect((options) async {
      calls++;
      if (calls == 1) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      }
      if (calls == 2) {
        return _json({
          'error': {
            'fields': {'raw': 'invalid'},
          },
        }, 422);
      }
      return _json({
        'post': {'id': 999, 'post_number': 2, 'html': 'x'},
      });
    });
    Future<NodeLocTopicPost?> edit() => service.edit(
      post: _post(),
      before: NodeLocPostRaw('old', null),
      edit: const NodeLocPostEdit(raw: 'new'),
      scope: session.scope,
    );
    await expectLater(edit(), throwsA(isA<NodeLocTransportException>()));
    await expectLater(
      edit(),
      throwsA(
        isA<NodeLocApiException>().having((e) => e.fields, 'fields', {
          'raw': 'invalid',
        }),
      ),
    );
    await expectLater(edit(), throwsA(isA<NodeLocProtocolException>()));
    expect(calls, 3);
  });

  test('请求中换号拒收旧写入，旧范围也不能再发请求', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    connect((_) {
      started.complete();
      return pending.future;
    });
    final scope = session.scope;
    final request = service.deletePost(_post(), scope);
    final assertion = expectLater(
      request,
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    await started.future;
    session.setAccount(userId: 2, bearerToken: 'other');
    pending.complete(ResponseBody.fromString('', 204));
    await assertion;
    await expectLater(
      service.raw(1080310, scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(adapter.requests, hasLength(1));
  });
}
