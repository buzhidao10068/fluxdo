import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_node.dart';
import 'package:fluxdo/models/nodeloc_node_detail.dart';
import 'package:fluxdo/models/nodeloc_node_notification.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_directory_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_node_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_nodes_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    if (options.uri.path.endsWith('/me/node-blocks')) {
      return _json({'nodes': []});
    }
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

NodeLocApiTransport _transport(
  Future<ResponseBody> Function(RequestOptions options) respond,
) => NodeLocApiTransport(
  apiBaseUrl: 'https://www.nodeloc.com/api/v1',
  acceptLanguage: 'zh-CN',
  adapter: _Adapter(respond),
);

Map<String, Object?> _page(
  List<Map<String, Object?>> nodes, [
  String? cursor,
]) => {'nodes': nodes, 'next_cursor': ?cursor};

void main() {
  test('节点通知等级严格对应响应，并使用独立字符串契约', () async {
    final requests = <RequestOptions>[];
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 7, bearerToken: 'test-account');
    final authedTransport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        final body = jsonDecode(options.data as String) as Map<String, dynamic>;
        final level = body['level'] as String;
        return _json({'level': level, 'muted': level == 'muted'});
      }),
    );
    addTearDown(authedTransport.close);
    final service = NodeLocNodesService(authedTransport);
    for (final level in NodeLocNodeNotificationLevel.values) {
      final result = await service.setNotification(
        'debug',
        level: level,
        scope: session.scope,
      );
      expect(result.level, level);
      expect(result.muted, level == NodeLocNodeNotificationLevel.muted);
      expect(requests.last.method, 'PUT');
      expect(requests.last.uri.path, '/api/v1/nodes/debug/notification');
      expect(jsonDecode(requests.last.data as String), {'level': level.name});
    }
  });

  test('节点通知拒绝未知等级、屏蔽矛盾与不匹配的写入响应', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-account');
    addTearDown(session.dispose);
    Object response = {};
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((_) async => _json(response)),
    );
    addTearDown(transport.close);
    final service = NodeLocNodesService(transport);
    for (final invalid in <Object>[
      {},
      {'level': 'unknown', 'muted': false},
      {'level': 'watching', 'muted': true},
      {'level': 'muted', 'muted': false},
      {'level': 'watching', 'muted': 'false'},
      {'level': 'normal', 'muted': false},
    ]) {
      response = invalid;
      await expectLater(
        service.setNotification(
          'debug',
          level: NodeLocNodeNotificationLevel.watching,
          scope: session.scope,
        ),
        throwsFormatException,
      );
    }
  });

  test('节点通知写入禁止重复提交，换号后丢弃旧响应', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-account');
    addTearDown(session.dispose);
    final started = Completer<void>();
    final response = Completer<ResponseBody>();
    var writes = 0;
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        if (options.method == 'PUT') {
          writes++;
          started.complete();
          return response.future;
        }
        return _json({
          'node': {'id': 15, 'slug': 'debug', 'name': 'Debug'},
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocNodeDetailController(
      NodeLocNodesService(transport),
      'debug',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final pending = controller.setNotification(
      NodeLocNodeNotificationLevel.watching,
    );
    await started.future;
    expect(controller.isNotificationPending, isTrue);
    await controller.setNotification(NodeLocNodeNotificationLevel.muted);
    expect(writes, 1);
    session.setAccount(userId: 8, bearerToken: 'second-account');
    expect(controller.notification, isNull);
    expect(controller.isNotificationPending, isFalse);
    response.complete(_json({'level': 'watching', 'muted': false}));
    await pending;
    await controller.refresh();
    expect(controller.notification, isNull);
    expect(controller.notificationError, isNull);
    session.setAnonymous();
    await controller.setNotification(NodeLocNodeNotificationLevel.muted);
    expect(controller.canSetNotification, isFalse);
    expect(writes, 1);
  });

  test('主题操作权限只接受明确允许，读取成功不授予写入权限', () {
    for (final value in [null, false, true]) {
      final permissions = NodeLocTopicPermissions.fromJson({
        'reply': value,
        'moderate': value,
      });
      expect(permissions.canReply, value == true);
      expect(permissions.canModerate, value == true);
    }
    final detail = NodeLocTopicDetail.fromJson({
      'topic': {'id': 42, 'title': '可读主题'},
      'posts': [],
    });
    expect(detail.permissions.canReply, isFalse);
    expect(detail.permissions.canModerate, isFalse);
  });

  for (final status in [401, 403, 404]) {
    test('主题分页 $status 清除正文和权限，重试重新读取首屏', () async {
      final requests = <RequestOptions>[];
      final transport = _transport((options) async {
        requests.add(options);
        if (options.queryParameters.containsKey('after')) {
          return ResponseBody.fromString(
            '{"error":{"code":"members_only","message":"成员限制"}}',
            status,
          );
        }
        return _json({
          'topic': {'id': 42, 'title': '主题'},
          'posts': [
            {'id': 1, 'post_number': 1, 'html': '受限正文'},
          ],
          'permissions': {'reply': true, 'moderate': true},
          'next_after': 1,
        });
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicDetailController(
        NodeLocTopicDetailService(transport),
        42,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final oldIdentity = controller.identity;
      expect(controller.permissions.canReply, isTrue);
      await controller.loadMore();
      expect(controller.detail, isNull);
      expect(controller.permissions.canReply, isFalse);
      expect(controller.permissions.canModerate, isFalse);
      expect(controller.error, isA<NodeLocApiException>());
      expect(controller.identity, isNot(same(oldIdentity)));
      expect(controller.isLoadingMore, isFalse);
      await controller.loadMore();
      expect(requests, hasLength(2));
      await controller.refresh();
      expect(requests.last.queryParameters, isEmpty);
      expect(controller.permissions.canReply, isTrue);
      expect(controller.error, isNull);
    });
  }

  for (final refreshFails in [false, true]) {
    test('写拒绝刷新权限，刷新失败=$refreshFails，旧身份和重复拒绝被忽略', () async {
      final requests = <RequestOptions>[];
      final pending = Completer<ResponseBody>();
      final started = Completer<void>();
      final transport = _transport((options) async {
        requests.add(options);
        if (requests.length == 2) {
          started.complete();
          return pending.future;
        }
        return _json({
          'topic': {'id': 42, 'title': '主题'},
          'posts': [],
          'permissions': {'reply': true, 'moderate': true},
        });
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicDetailController(
        NodeLocTopicDetailService(transport),
        42,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final identity = controller.identity;
      const rejection = NodeLocApiException(
        statusCode: 403,
        error: NodeLocApiError(code: 'topic_closed'),
        retryAfter: null,
        requestId: null,
        responseBody: null,
      );
      final refreshing = controller.handleActionRejection(
        rejection,
        requestIdentity: identity,
      );
      expect(controller.detail, isNull);
      expect(controller.permissions.canReply, isFalse);
      await started.future;
      await controller.handleActionRejection(
        rejection,
        requestIdentity: identity,
      );
      expect(requests, hasLength(2));
      pending.complete(
        refreshFails
            ? ResponseBody.fromString('unavailable', 503)
            : _json({
                'topic': {'id': 42, 'title': '关闭主题', 'closed': true},
                'posts': [],
                'permissions': {'reply': false},
              }),
      );
      await refreshing;
      expect(controller.permissions.canReply, isFalse);
      expect(controller.permissions.canModerate, isFalse);
      expect(controller.actionError, same(rejection));
      expect(controller.detail == null, refreshFails);
      await controller.refresh();
      expect(controller.permissions.canReply, isTrue);
      expect(controller.actionError, isNull);
      await controller.handleActionRejection(
        rejection,
        requestIdentity: identity,
      );
      expect(requests, hasLength(3));
      expect(requests.every((request) => request.method == 'GET'), isTrue);
    });
  }

  test('旧会话的写拒绝不能刷新新会话，非权限错误保留当前详情', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    var requests = 0;
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: _Adapter((_) async {
        requests++;
        return _json({
          'topic': {'id': 42, 'title': '主题'},
          'posts': [],
          'permissions': {'reply': true},
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final identity = controller.identity;
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
    });
    session.setAccount(userId: 2, bearerToken: 'account-two');
    await loaded.future;
    for (final status in [401, 403, 429, 500]) {
      await controller.handleActionRejection(
        NodeLocApiException(
          statusCode: status,
          error: null,
          retryAfter: null,
          requestId: null,
          responseBody: null,
        ),
        requestIdentity: status >= 429 ? controller.identity : identity,
      );
    }
    expect(requests, 2);
    expect(controller.permissions.canReply, isTrue);
    expect(controller.actionError, isNull);
  });

  test('主题详情 after 分页参数、重复帖子去重、末页及重试', () async {
    final requests = <RequestOptions>[];
    var failNext = true;
    final transport = _transport((options) async {
      requests.add(options);
      if (options.queryParameters['after'] == 2 && failNext) {
        failNext = false;
        return ResponseBody.fromString(
          '{"error":{"code":"unavailable"}}',
          503,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      }
      final after = options.queryParameters['after'];
      return _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': after == null
            ? [
                {'id': 501, 'post_number': 1, 'html': '首帖'},
                {'id': 502, 'post_number': 2, 'html': '二楼'},
              ]
            : [
                {'id': 502, 'post_number': 2, 'html': '二楼更新'},
                {'id': 503, 'post_number': 3, 'html': '三楼'},
              ],
        'next_after': after == null ? 2 : null,
      });
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.detail!.posts.map((post) => post.id), [501, 502]);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.loadMoreError, isNotNull);
    expect(controller.detail!.posts, hasLength(2));
    await controller.loadMore();
    expect(controller.detail!.posts.map((post) => post.id), [501, 502, 503]);
    expect(controller.detail!.posts[1].html, '二楼更新');
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(requests.map((request) => request.queryParameters), [
      <String, dynamic>{},
      {'after': 2},
      {'after': 2},
    ]);
  });

  test('主题详情连续 after 游标逐页前进', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      final after = options.queryParameters['after'] as int?;
      final postNumber = (after ?? 0) + 1;
      return _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': [
          {
            'id': 500 + postNumber,
            'post_number': postNumber,
            'html': '第$postNumber 楼',
          },
        ],
        'next_after': postNumber < 3 ? postNumber : null,
      });
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    await controller.loadMore();

    expect(controller.detail!.posts.map((post) => post.postNumber), [1, 2, 3]);
    expect(controller.hasMore, isFalse);
    expect(requests.map((request) => request.queryParameters), [
      <String, dynamic>{},
      {'after': 1},
      {'after': 2},
    ]);
  });

  test('刷新取消中的分页并忽略迟到的旧页响应', () async {
    final pageResponse = Completer<ResponseBody>();
    final pageRequestStarted = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      if (options.uri.queryParameters.containsKey('after')) {
        pageRequestStarted.complete();
        return pageResponse.future;
      }
      return _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': [
          {'id': 501, 'post_number': 1, 'html': '首帖'},
        ],
        'next_after': 1,
      });
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    final loadingPage = controller.loadMore();
    await pageRequestStarted.future;
    await controller.refresh();
    pageResponse.complete(
      _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': [
          {'id': 502, 'post_number': 2, 'html': '旧分页'},
        ],
        'next_after': null,
      }),
    );
    await loadingPage;

    expect(controller.detail!.posts.map((post) => post.postNumber), [1]);
    expect(controller.hasMore, isTrue);
    expect(requests, hasLength(3));
  });

  test('楼层定位沿 after 加载到目标或末页，失败后保留重试位置', () async {
    final requests = <RequestOptions>[];
    var fail = true;
    final transport = _transport((options) async {
      requests.add(options);
      final after = options.queryParameters['after'];
      if (after == 2 && fail) {
        fail = false;
        return ResponseBody.fromString('{"error":{"code":"unavailable"}}', 503);
      }
      return _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': after == null
            ? [
                {'id': 501, 'post_number': 1, 'html': '首帖'},
              ]
            : [
                {'id': 503, 'post_number': 3, 'html': '三楼'},
              ],
        'next_after': after == null ? 2 : null,
      });
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(await controller.locatePost(3), NodeLocPostLocation.failed);
    expect(await controller.locatePost(9), NodeLocPostLocation.missing);
    expect(requests.map((request) => request.queryParameters), [
      <String, dynamic>{},
      {'after': 2},
      {'after': 2},
    ]);
  });

  test('主题详情按 ID 取首批帖子、权限和下一页游标', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return _json({
        'topic': {'id': 42, 'title': 'NodeLoc 主题'},
        'posts': [
          {
            'id': 501,
            'post_number': 1,
            'html': '<p>首帖</p>',
            'author': 'alice',
            'author_title': '开发者',
          },
          {'id': 502, 'post_number': 2, 'html': '<p>回复</p>'},
        ],
        'next_after': 2,
        'permissions': {'reply': true, 'moderate': false},
      });
    });
    addTearDown(transport.close);

    final detail = await NodeLocTopicDetailService(transport).detail(42);

    expect(requests.single.method, 'GET');
    expect(requests.single.uri.path, '/api/v1/topics/42');
    expect(detail.topic.title, 'NodeLoc 主题');
    expect(detail.posts.map((post) => post.postNumber), [1, 2]);
    expect(detail.posts.first.author, 'alice');
    expect(detail.posts.first.html, '<p>首帖</p>');
    expect(detail.nextAfter, 2);
    expect(detail.permissions.reply, true);
    expect(detail.permissions.moderate, false);
  });

  test('主题详情保留缺省游标和权限并拒绝不匹配身份与无效响应', () async {
    final transport = _transport(
      (_) async => _json({
        'topic': {'id': 42, 'title': '公开主题'},
        'posts': [
          {'id': 501, 'post_number': 1, 'html': '<p>首帖</p>'},
        ],
      }),
    );
    addTearDown(transport.close);
    final service = NodeLocTopicDetailService(transport);
    final detail = await service.detail(42);
    expect(detail.nextAfter, isNull);
    expect(detail.permissions.reply, isNull);
    await expectLater(service.detail(7), throwsFormatException);
    await expectLater(service.detail(0), throwsArgumentError);
    expect(
      () => NodeLocTopicPermissions.fromJson({'reply': 'true'}),
      throwsFormatException,
    );
  });

  test('主题详情切换身份清除已显示旧权限并丢弃迟到响应', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-account');
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final anonymousStarted = Completer<void>();
    final anonymousResponse = Completer<ResponseBody>();
    final anonymousLoaded = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (requests.length == 2) {
          oldStarted.complete();
          return oldResponse.future;
        }
        if (!options.headers.containsKey('authorization')) {
          anonymousStarted.complete();
          return anonymousResponse.future;
        }
        return _json({
          'topic': {'id': 42, 'title': '账号主题'},
          'posts': [
            {'id': 501, 'post_number': 1, 'html': '<p>账号首帖</p>'},
          ],
          'permissions': {'reply': true},
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (!controller.isLoading &&
          controller.detail?.permissions.reply == false &&
          !anonymousLoaded.isCompleted) {
        anonymousLoaded.complete();
      }
    });

    await controller.refresh();
    expect(controller.detail?.topic.title, '账号主题');
    expect(controller.detail?.permissions.reply, true);
    final oldLoad = controller.refresh();
    await oldStarted.future;
    expect(requests.last.headers['authorization'], 'Bearer test-account');
    session.setAnonymous();
    expect(controller.detail, isNull);
    expect(controller.error, isNull);
    expect(controller.isLoading, isTrue);
    await anonymousStarted.future;
    await oldLoad;
    expect(controller.detail, isNull);
    expect(controller.error, isNull);
    expect(controller.isLoading, isTrue);
    anonymousResponse.complete(
      _json({
        'topic': {'id': 42, 'title': '公开主题'},
        'posts': [
          {'id': 502, 'post_number': 1, 'html': '<p>公开首帖</p>'},
        ],
        'permissions': {'reply': false},
      }),
    );
    await anonymousLoaded.future;

    oldResponse.complete(
      _json({
        'topic': {'id': 42, 'title': '迟到的账号主题'},
        'posts': [
          {'id': 503, 'post_number': 1, 'html': '<p>迟到的账号首帖</p>'},
        ],
        'permissions': {'reply': true},
      }),
    );
    // 让已取消请求的适配器响应及其异步回调处理完毕。
    await Future<void>.delayed(Duration.zero);

    expect(controller.detail?.topic.title, '公开主题');
    expect(controller.detail?.permissions.reply, false);
    expect(controller.detail?.posts.single.html, '<p>公开首帖</p>');
    expect(controller.error, isNull);
    expect(controller.isLoading, isFalse);
    expect(requests.last.headers, isNot(contains('authorization')));
  });

  test('节点详情按 slug 请求并保留规则、发帖要求和权限三态', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return _json({
        'node': {
          'id': 15,
          'parent_id': 2,
          'slug': 'vps',
          'name': 'VPS',
          'description': 'VPS 交流',
          'visibility': 'public',
          'joined': false,
        },
        'posting': {
          'min_tags': 1,
          'slow_mode_seconds': 30,
          'tag_options': ['特价', '情报'],
          'tags_restricted': false,
        },
        'rules': [
          {'title': '严禁水帖', 'description': '先搜索已有内容'},
        ],
        'permissions': {
          'create_topic': false,
          'moderate': false,
          'reply': false,
        },
      });
    });
    addTearDown(transport.close);

    final detail = await NodeLocNodesService(transport).detail('vps');

    expect(requests.single.method, 'GET');
    expect(requests.single.uri.path, '/api/v1/nodes/vps');
    expect(detail.node.slug, 'vps');
    expect(detail.node.description, 'VPS 交流');
    expect(detail.posting?.minTags, 1);
    expect(detail.posting?.slowModeSeconds, 30);
    expect(detail.posting?.tagOptions, ['特价', '情报']);
    expect(detail.posting?.tagsRestricted, false);
    expect(detail.rules?.single.title, '严禁水帖');
    expect(detail.rules?.single.description, '先搜索已有内容');
    expect(detail.permissions.createTopic, false);
    expect(detail.permissions.reply, false);
    expect(detail.permissions.moderate, false);
  });

  test('节点详情保留未提供权限与规则状态并拒绝不匹配的 slug', () async {
    final transport = _transport(
      (options) async => _json({
        'node': {'id': 15, 'slug': 'vps', 'name': 'VPS'},
      }),
    );
    addTearDown(transport.close);
    final service = NodeLocNodesService(transport);

    final detail = await service.detail('vps');
    expect(detail.rules, isNull);
    expect(detail.permissions.createTopic, isNull);
    expect(detail.permissions.reply, isNull);
    expect(detail.permissions.moderate, isNull);
    await expectLater(service.detail('other'), throwsFormatException);
  });

  test('节点详情路由拒绝不安全的 slug', () async {
    final transport = _transport((_) async => _json({}));
    addTearDown(transport.close);

    await expectLater(
      NodeLocNodesService(transport).detail('../private'),
      throwsArgumentError,
    );
  });

  test('节点详情保留允许权限与空规则并拒绝无效字段', () {
    final node = {'id': 15, 'slug': 'vps', 'name': 'VPS'};
    final detail = NodeLocNodeDetail.fromJson({
      'node': node,
      'rules': [],
      'permissions': {'create_topic': true},
    });
    expect(detail.rules, isEmpty);
    expect(detail.posting, isNull);
    expect(detail.permissions.createTopic, true);
    expect(detail.permissions.reply, isNull);
    expect(
      () => NodeLocNodeDetail.fromJson({
        'node': node,
        'permissions': {'create_topic': 'false'},
      }),
      throwsFormatException,
    );
    expect(
      () => NodeLocNodeDetail.fromJson({
        'node': node,
        'posting': {
          'tag_options': [1],
        },
      }),
      throwsFormatException,
    );
  });

  test('退出账号立即清空节点权限并丢弃迟到的详情', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-account');
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final anonymousLoaded = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (requests.length == 2) {
          oldStarted.complete();
          return oldResponse.future;
        }
        return _json({
          'node': {'id': 15, 'slug': 'vps', 'name': 'VPS'},
          'permissions': {
            'create_topic': options.headers.containsKey('authorization'),
          },
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocNodeDetailController(
      NodeLocNodesService(transport),
      'vps',
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (!controller.isLoading &&
          controller.detail?.permissions.createTopic == false &&
          !anonymousLoaded.isCompleted) {
        anonymousLoaded.complete();
      }
    });

    await controller.refresh();
    expect(controller.detail?.permissions.createTopic, true);
    final oldLoad = controller.refresh();
    expect(controller.detail, isNull);
    await oldStarted.future;
    session.setAnonymous();
    expect(controller.detail, isNull);
    await anonymousLoaded.future;
    oldResponse.complete(
      _json({
        'node': {'id': 15, 'slug': 'vps', 'name': 'VPS'},
        'permissions': {'create_topic': true},
      }),
    );
    await oldLoad;

    expect(controller.detail?.permissions.createTopic, false);
    expect(controller.error, isNull);
    expect(controller.isLoading, false);
    expect(requests.last.headers, isNot(contains('authorization')));
  });

  test('首屏显式传空 cursor；后续搜索页沿用 q 并透传 cursor', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1
          ? _json(
              _page([
                {'id': 1, 'slug': 'cloud', 'name': '云服务'},
              ], 'opaque +/cursor=='),
            )
          : _json(
              _page([
                {'id': 2, 'parent_id': 1, 'slug': 'vps', 'name': 'VPS'},
              ]),
            );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);

    controller.setQuery('云');
    await controller.refresh();
    expect(requests.single.uri.queryParameters, {'q': '云', 'cursor': ''});
    expect(controller.entries.map((entry) => entry.node.slug), ['cloud']);

    await controller.loadMore();
    expect(requests.last.uri.queryParameters, {
      'q': '云',
      'cursor': 'opaque +/cursor==',
    });
    expect(controller.entries.map((entry) => entry.node.slug), [
      'cloud',
      'vps',
    ]);
    expect(controller.entries.last.depth, 1);
    expect(controller.hasMore, isFalse);
  });

  test('分页失败可重试；同级顺序稳定且缺失父节点显示在根层', () async {
    final cursors = <String>[];
    final transport = _transport((options) async {
      cursors.add(options.uri.queryParameters['cursor']!);
      if (cursors.length == 1) {
        return _json(
          _page([
            {'id': 11, 'parent_id': 99, 'slug': 'child', 'name': 'Child'},
            {'id': 12, 'slug': 'other', 'name': 'Other'},
          ], 'next'),
        );
      }
      if (cursors.length == 2) {
        return ResponseBody.fromString('unavailable', 503);
      }
      return _json(
        _page([
          {'id': 99, 'slug': 'cloud', 'name': 'Parent'},
          {'id': 11, 'parent_id': 99, 'slug': 'child', 'name': 'Edited Child'},
          {'id': 13, 'slug': 'third', 'name': 'Third'},
        ], 'next'),
      );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    expect(controller.entries.map((entry) => entry.node.id), [11, 12]);
    expect(controller.entries.first.depth, 0);
    await controller.loadMore();
    expect(controller.loadMoreFailed, isFalse);
    expect(controller.entries.map((entry) => entry.node.id), [12, 99, 11, 13]);
    expect(controller.entries[2].depth, 1);
    expect(controller.entries[2].node.name, 'Edited Child');
    expect(cursors, ['', 'next', 'next']);
    expect(controller.hasMore, isFalse);
  });

  test('更换关键词立即清空旧目录并丢弃旧请求', () async {
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final newComplete = Completer<void>();
    final transport = _transport((options) async {
      if (options.uri.queryParameters['q'] == 'old') {
        oldStarted.complete();
        return oldResponse.future;
      }
      return _json(
        _page([
          {'id': 2, 'slug': 'new', 'name': 'New'},
        ]),
      );
    });
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (controller.entries.firstOrNull?.node.slug == 'new' &&
          !newComplete.isCompleted) {
        newComplete.complete();
      }
    });

    controller.setQuery('old');
    final oldLoad = controller.refresh();
    await oldStarted.future;
    controller.setQuery('new');
    expect(controller.entries, isEmpty);
    expect(controller.hasMore, isFalse);
    await newComplete.future;
    oldResponse.complete(
      _json(
        _page([
          {'id': 1, 'slug': 'old', 'name': 'Old'},
        ], 'old-cursor'),
      ),
    );
    await oldLoad;

    expect(controller.entries.map((entry) => entry.node.slug), ['new']);
    expect(controller.hasMore, isFalse);
  });

  test('切换账号清空旧目录，旧分页返回后不能污染匿名结果', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-account');
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final anonymousLoaded = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (options.uri.queryParameters['cursor'] == 'member-next') {
          oldStarted.complete();
          return oldResponse.future;
        }
        return _json(
          options.headers.containsKey('authorization')
              ? _page([
                  {'id': 1, 'slug': 'member', 'name': '会员节点'},
                ], 'member-next')
              : _page([
                  {'id': 2, 'slug': 'public', 'name': '公开节点'},
                ]),
        );
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocDirectoryController(
      NodeLocNodesService(transport),
    );
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (!controller.isLoading &&
          controller.entries.firstOrNull?.node.slug == 'public' &&
          !anonymousLoaded.isCompleted) {
        anonymousLoaded.complete();
      }
    });

    await controller.refresh();
    expect(controller.entries.single.node.slug, 'member');
    final oldLoad = controller.loadMore();
    await oldStarted.future;
    session.setAnonymous();
    expect(controller.entries, isEmpty);
    expect(controller.hasMore, isFalse);
    await anonymousLoaded.future;
    oldResponse.complete(
      _json(
        _page([
          {'id': 3, 'slug': 'private', 'name': '旧账号节点'},
        ], 'old-next'),
      ),
    );
    await oldLoad;

    expect(controller.entries.single.node.slug, 'public');
    expect(controller.hasMore, isFalse);
    expect(controller.loadMoreFailed, isFalse);
    expect(requests.last.uri.queryParameters, {'cursor': ''});
    expect(requests.last.headers, isNot(contains('authorization')));
  });

  test('严格解析必需节点字段和 next_cursor 类型', () {
    expect(
      () => NodeLocNode.fromJson({'id': '7', 'slug': 'vps', 'name': 'VPS'}),
      throwsFormatException,
    );
    expect(
      () => NodeLocNodePage.fromJson({'nodes': [], 'next_cursor': 7}),
      throwsFormatException,
    );
  });
}
