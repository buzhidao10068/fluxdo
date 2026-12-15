import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _answer = {
  'post_id': 1108605,
  'post_number': 2,
  'username': 'sample_reply_author',
  'accepted_by': 'author',
  'reputation_awarded': 0,
};

ResponseBody _page({
  Object? allowed = true,
  Object? answer,
  bool includeAnswer = true,
  int? next,
  Map<String, Object> fields = const {},
}) => authReply({
  'topic': {
    'id': 42,
    'author_id': 1,
    'can_accept': ?allowed,
    if (includeAnswer) 'accepted_answer': answer,
  },
  'permissions': {'moderate': true, 'reply': true},
  'posts': [
    for (final number in [1, 2, 3])
      {
        'id': number == 2 ? 1108605 : 900 + number,
        'post_number': number,
        'kind': 'post',
        'html': '<p>回复</p>',
        ...fields,
      },
  ],
  'next_after': next,
});

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocTopicDetailController controller;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-reader');
    adapter = AuthAdapter((_) => _page(next: 3));
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(session.dispose);
    addTearDown(transport.close);
    addTearDown(controller.dispose);
  });

  test('网页作者采纳和取消样本，回读确认，保留游标并禁止直接覆盖答案', () async {
    await controller.refresh();
    final posts = controller.detail!.posts;
    expect(controller.canManageAnswer(posts.first), isFalse);
    await controller.setAccepted(posts.first, accepted: true);
    for (final accepted in [true, false]) {
      adapter.respond = (request) => request.method == 'PUT'
          ? ResponseBody.fromString('', 204)
          : _page(answer: accepted ? _answer : null);
      await controller.setAccepted(posts[1], accepted: accepted);
      final detail = controller.detail!;
      expect(detail.answer!.canAccept, isTrue);
      expect(detail.answer!.hasAnswer, accepted);
      expect(detail.answer!.matches(posts[1]), accepted);
      expect(controller.canManageAnswer(posts.last), !accepted);
      expect(detail.nextAfter, 3);
      if (accepted) await controller.setAccepted(posts.last, accepted: true);
      await controller.setAccepted(posts[1], accepted: accepted);
    }
    expect(adapter.requests.map((item) => item.method), [
      'GET',
      'PUT',
      'GET',
      'PUT',
      'GET',
    ]);
    final writes = adapter.requests.where((request) => request.method == 'PUT');
    expect(
      writes.map((item) => item.uri.path),
      everyElement('/api/v1/posts/1108605/accepted'),
    );
    expect(writes.map((item) => jsonDecode(item.data as String)), [
      {'accepted': true},
      {'accepted': false},
    ]);
  });

  test('作者、管理和回复权限不能替代明确授权，异常答案与非普通回复禁止写入', () async {
    for (final page in [
      _page(allowed: false),
      _page(allowed: null),
      _page(allowed: 'true'),
      _page(includeAnswer: false),
      _page(answer: true),
      _page(answer: {'post_id': 0, 'post_number': 2}),
      _page(answer: {'id': 1108605, 'post_number': 2}),
      _page(answer: {'post_id': 1108605}),
      _page(answer: {'post_number': 2}),
      _page(answer: {'post_id': 1108605, 'post_number': 3}),
      _page(answer: {'post_id': 903, 'post_number': 2}),
      _page(fields: {'kind': 'pin'}),
      _page(fields: {'hidden': true}),
      _page(fields: {'deleted': true}),
      _page(fields: {'locked': true}),
      _page(fields: {'can_accept': false}),
    ]) {
      adapter.respond = (_) => page;
      await controller.refresh();
      final post = controller.detail!.posts[1];
      expect(controller.canManageAnswer(post), isFalse);
      await controller.setAccepted(post, accepted: true);
      await controller.setAccepted(post, accepted: false);
    }
    expect(adapter.requests.every((item) => item.method == 'GET'), isTrue);
  });

  test('主题内互斥，迟到分页不能覆盖采纳回读，后续翻页重新确认权限', () async {
    await controller.refresh();
    final pending = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      if (request.queryParameters.containsKey('after')) return pending.future;
      return _page(answer: _answer);
    };
    final paginating = controller.loadMore();
    final posts = controller.detail!.posts;
    final writing = controller.setAccepted(posts[1], accepted: true);
    await controller.setAccepted(posts.last, accepted: true);
    await writing;
    pending.complete(_page(next: 4, allowed: false));
    await paginating;
    expect(controller.detail!.answer!.matches(posts[1]), isTrue);
    expect(controller.canManageAnswer(controller.detail!.posts[1]), isFalse);
    expect(
      adapter.requests.where((item) => item.method == 'PUT'),
      hasLength(1),
    );
    adapter.respond = (_) => _page(answer: _answer);
    await controller.loadMore();
    expect(controller.canManageAnswer(controller.detail!.posts[1]), isTrue);
  });

  for (final status in [401, 403]) {
    test('$status 刷新详情并阻止继续写入', () async {
      await controller.refresh();
      adapter.respond = (request) => request.method == 'GET'
          ? _page()
          : authReply({
              'error': {'code': 'denied'},
            }, status);
      await controller.setAccepted(controller.detail!.posts[1], accepted: true);
      expect(controller.actionError?.statusCode, status);
      expect(controller.canManageAnswer(controller.detail!.posts[1]), isFalse);
      expect(adapter.requests.last.method, 'GET');
    });

    test('投票 403 触发刷新时保留迟到的采纳 $status，主动刷新后恢复', () async {
      final pending = Completer<ResponseBody>();
      final refreshing = Completer<void>();
      adapter.respond = (request) {
        if (request.method == 'GET') {
          return _page(
            fields: {'viewer_vote': 0, 'upvotes': 0, 'downvotes': 0},
          );
        }
        if (request.uri.path.endsWith('/vote')) return authReply({}, 403);
        return pending.future;
      };
      await controller.refresh();
      controller.addListener(() {
        if (controller.isLoading && !refreshing.isCompleted) {
          refreshing.complete();
        }
      });
      final posts = controller.detail!.posts;
      final accepting = controller.setAccepted(posts[1], accepted: true);
      final voting = controller.toggleVote(
        posts.first,
        NodeLocVoteDirection.up,
      );
      await refreshing.future;
      pending.complete(authReply({}, status));
      await accepting;
      await voting;

      expect(controller.actionError?.statusCode, status);
      expect(controller.detail!.posts.any(controller.canManageAnswer), isFalse);
      await controller.setAccepted(controller.detail!.posts[1], accepted: true);
      expect(adapter.requests.map((item) => item.method), [
        'GET',
        'PUT',
        'PUT',
        'GET',
      ]);
      await controller.refresh();
      expect(controller.actionError, isNull);
      expect(controller.canManageAnswer(controller.detail!.posts[1]), isTrue);
    });
  }

  test('拒绝将 200 或缺失回读视作成功，主动刷新前不重复写入', () async {
    for (final status in [200, 204]) {
      adapter.respond = (_) => _page();
      await controller.refresh();
      adapter.respond = (request) => request.method == 'GET'
          ? _page(includeAnswer: false)
          : authReply({}, status);
      final post = controller.detail!.posts[1];
      await controller.setAccepted(post, accepted: true);
      expect(controller.answerError(post.id), isNotNull);
      expect(controller.detail!.answer!.hasAnswer, isFalse);
      expect(controller.canManageAnswer(post), isFalse);
    }
  });

  test('以服务端实际答案为准，回读与提交不一致时不标记目标帖', () async {
    await controller.refresh();
    adapter.respond = (request) => request.method == 'GET'
        ? _page(answer: {'post_id': 903, 'post_number': 3}, allowed: false)
        : ResponseBody.fromString('', 204);
    await controller.setAccepted(controller.detail!.posts[1], accepted: true);
    final detail = controller.detail!;
    expect(detail.answer!.matches(detail.posts[1]), isFalse);
    expect(detail.answer!.matches(detail.posts.last), isTrue);
    expect(controller.canManageAnswer(detail.posts.last), isFalse);
  });

  test('退出后忽略旧写入结果，游客即使收到授权也不能采纳', () async {
    await controller.refresh();
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    final loaded = Completer<void>();
    adapter.respond = (request) {
      if (request.method == 'GET') return _page();
      started.complete();
      return pending.future;
    };
    controller.addListener(() {
      if (!controller.signedIn &&
          !controller.isLoading &&
          !loaded.isCompleted) {
        loaded.complete();
      }
    });
    final writing = controller.setAccepted(
      controller.detail!.posts[1],
      accepted: true,
    );
    await started.future;
    session.setAnonymous();
    pending.complete(ResponseBody.fromString('', 204));
    await writing;
    await loaded.future;
    final detail = controller.detail!;
    expect(detail.answer!.hasAnswer, isFalse);
    expect(controller.canManageAnswer(detail.posts[1]), isFalse);
    expect(controller.answerBusy, isFalse);
    expect(adapter.requests, hasLength(3));
  });
}
