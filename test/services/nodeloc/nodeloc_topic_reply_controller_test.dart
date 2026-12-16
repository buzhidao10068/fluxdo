import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_reply.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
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
  ]) => respond(options);
  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _detail(List<Map<String, Object?>> posts, int? after) => {
  'topic': {'id': 42, 'closed': false},
  'posts': posts,
  'permissions': {'reply': true},
  'next_after': after,
};

Map<String, Object?> _post(int id, int floor) => {
  'id': id,
  'post_number': floor,
  'html': '<p>$floor</p>',
};

void main() {
  const forbidden = NodeLocApiException(
    statusCode: 403,
    error: null,
    retryAfter: null,
    requestId: null,
    responseBody: null,
  );
  for (final rejected in [false, true]) {
    test('管理写入${rejected ? '被拒绝后刷新权限' : '成功后刷新详情'}等待网络完成', () async {
      var reads = 0;
      final transport = NodeLocApiTransport(
        session: NodeLocSession(NodeLocSiteConfig.production),
        acceptLanguage: 'zh',
        adapter: _Adapter((_) async {
          reads++;
          return ResponseBody.fromString(
            jsonEncode(_detail([_post(1, 1)], null)),
            200,
          );
        }),
      );
      addTearDown(transport.close);
      addTearDown(transport.session!.dispose);
      final controller = NodeLocTopicDetailController(
        NodeLocTopicDetailService(transport),
        42,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      final identity = controller.identity;
      final network = Completer<void>();
      controller.trackManagementWrite(network.future);
      var finished = false;
      final finishing = controller.finishWrites()!.then<void>((_) {
        finished = true;
      });
      final refresh = controller.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(reads, 1);
      expect(finished, isFalse);
      expect(controller.detail, isNull);
      if (rejected) {
        network.completeError(forbidden);
      } else {
        network.complete();
      }
      await finishing;
      await refresh;
      expect(reads, 2);
      expect(finished, isTrue);
      expect(controller.detail!.posts, hasLength(1));
      // 旧页面的拒绝回调不能再次刷新已换过 identity 的详情。
      await controller.handleActionRejection(
        forbidden,
        requestIdentity: identity,
      );
      expect(reads, 2);
    });
  }

  test('管理网络被拒绝后的权限刷新不会等待自身错误处理', () async {
    var reads = 0;
    final transport = NodeLocApiTransport(
      session: NodeLocSession(NodeLocSiteConfig.production),
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        reads++;
        return ResponseBody.fromString(
          jsonEncode(_detail([_post(1, 1)], null)),
          200,
        );
      }),
    );
    addTearDown(transport.close);
    addTearDown(transport.session!.dispose);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final identity = controller.identity;
    final network = Completer<void>();
    controller.trackManagementWrite(network.future);
    final handling = network.future.catchError((Object error) async {
      await controller.handleActionRejection(
        error as NodeLocApiException,
        requestIdentity: identity,
      );
    });
    network.completeError(forbidden);
    await handling.timeout(const Duration(seconds: 2));
    expect(reads, 2);
    expect(controller.actionError?.statusCode, 403);
    expect(controller.detail!.posts, hasLength(1));
  });

  test('并发分页完成时保留新回复及原分页游标', () async {
    final page = Completer<ResponseBody>();
    late NodeLocApiTransport transport;
    transport = NodeLocApiTransport(
      session: NodeLocSession(NodeLocSiteConfig.production),
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        if (options.uri.queryParameters.containsKey('after')) {
          return page.future;
        }
        return ResponseBody.fromString(
          jsonEncode(_detail([_post(1, 1), _post(2, 2)], 2)),
          200,
        );
      }),
    );
    addTearDown(transport.close);
    addTearDown(transport.session!.dispose);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final identity = controller.identity;
    final loadingPage = controller.loadMore();
    expect(
      controller.applyReply(
        NodeLocReplyResult(
          held: false,
          post: const NodeLocTopicPost(id: 4, postNumber: 4, html: '<p>4</p>'),
        ),
        requestIdentity: identity,
      ),
      isTrue,
    );
    expect(controller.detail!.nextAfter, 2);
    expect(controller.detail!.posts.map((post) => post.postNumber), [1, 2, 4]);
    page.complete(
      ResponseBody.fromString(jsonEncode(_detail([_post(3, 3)], null)), 200),
    );
    await loadingPage;
    expect(controller.detail!.posts.map((post) => post.postNumber), [
      1,
      2,
      3,
      4,
    ]);
    expect(controller.detail!.nextAfter, isNull);
  });

  test('held 不注入帖子，旧详情 identity 不更新当前帖子流', () async {
    final transport = NodeLocApiTransport(
      session: NodeLocSession(NodeLocSiteConfig.production),
      acceptLanguage: 'zh',
      adapter: _Adapter(
        (_) async => ResponseBody.fromString(
          jsonEncode(_detail([_post(1, 1)], null)),
          200,
        ),
      ),
    );
    addTearDown(transport.close);
    addTearDown(transport.session!.dispose);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final oldIdentity = controller.identity;
    await controller.refresh();
    expect(
      controller.applyReply(
        const NodeLocReplyResult(held: false),
        requestIdentity: oldIdentity,
      ),
      isFalse,
    );
    expect(
      controller.applyReply(
        const NodeLocReplyResult(held: true),
        requestIdentity: controller.identity,
      ),
      isTrue,
    );
    expect(controller.detail!.posts, hasLength(1));
  });

  test('重复返回的帖子只更新一次，账号切换后旧回复不进入新帖子流', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 8, bearerToken: 'token');
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter(
        (_) async =>
            ResponseBody.fromString(jsonEncode(_detail([_post(1, 1)], 1)), 200),
      ),
    );
    addTearDown(transport.close);
    addTearDown(session.dispose);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final oldIdentity = controller.identity;
    const result = NodeLocReplyResult(
      held: false,
      post: NodeLocTopicPost(id: 2, postNumber: 2, html: '<p>reply</p>'),
    );
    controller.applyReply(result, requestIdentity: oldIdentity);
    controller.applyReply(result, requestIdentity: oldIdentity);
    expect(controller.detail!.posts.map((post) => post.id), [1, 2]);
    expect(controller.detail!.nextAfter, 1);
    session.setAccount(userId: 9, bearerToken: 'new-token');
    expect(controller.detail, isNull);
    expect(
      controller.applyReply(result, requestIdentity: oldIdentity),
      isFalse,
    );
    await controller.refresh();
    expect(controller.detail!.posts.map((post) => post.id), [1]);
  });
}
