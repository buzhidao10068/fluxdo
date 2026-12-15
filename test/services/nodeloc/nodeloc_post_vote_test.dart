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

Map<String, int> _vote(int value, int up, int down) => {
  'viewer_vote': value,
  'upvotes': up,
  'downvotes': down,
};

ResponseBody _page({
  int? viewer = 0,
  bool saved = false,
  int? next,
  Map<String, Object>? permissions = const {'reply': true, 'moderate': false},
  Map<String, Object> postFields = const {},
}) => authReply({
  'topic': {'id': 42},
  'permissions': ?permissions,
  'posts': [
    for (final number in [1, 2])
      {
        'id': 900 + number,
        'post_number': number,
        'kind': 'post',
        'html': '<p>正文</p>',
        'viewer_bookmarked': saved,
        if (viewer != null) ..._vote(viewer, 3, 2),
        ...postFields,
      },
  ],
  'next_after': next,
});

void main() {
  const up = NodeLocVoteDirection.up;
  const down = NodeLocVoteDirection.down;
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocTopicDetailController controller;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-one');
    adapter = AuthAdapter((_) => _page(next: 2));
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

  test('网页点赞和撤回样本，声望未计入不影响票数', () async {
    await controller.refresh();
    adapter.respond = (_) => authReply({
      'downvotes': 0,
      'reputation': {'counted': false, 'reason': 'tier'},
      'upvotes': 5,
      'viewer_vote': 1,
    });
    final reputation = await controller.toggleVote(
      controller.detail!.posts.first,
      up,
    );
    expect(reputation, (counted: false, reason: 'tier'));
    final voted = controller.detail!.posts.first;
    expect(voted.vote, (upvotes: 5, downvotes: 0, viewerVote: 1));
    adapter.respond = (_) => authReply(_vote(0, 4, 0));
    expect(await controller.toggleVote(voted, up), isNull);
    expect(controller.detail!.posts.first.vote, (
      upvotes: 4,
      downvotes: 0,
      viewerVote: 0,
    ));
    final writes = adapter.requests.skip(1);
    expect(writes.map((item) => jsonDecode(item.data as String)), [
      {'value': 1, 'from': 'topic'},
      {'value': 0, 'from': 'topic'},
    ]);
  });

  test('网页反对、撤回、赞同、改投反对各只提交一次，支持反向切换', () async {
    adapter.respond = (_) => _page(postFields: _vote(0, 0, 0));
    await controller.refresh();
    for (final (direction, value, upvotes, downvotes) in [
      (down, -1, 0, 1),
      (down, 0, 0, 0),
      (up, 1, 1, 0),
      (down, -1, 0, 1),
      (up, 1, 1, 0),
    ]) {
      adapter.respond = (_) => authReply({
        ..._vote(value, upvotes, downvotes),
        if (value == 1) 'reputation': {'counted': false, 'reason': 'node_off'},
      });
      final reputation = await controller.toggleVote(
        controller.detail!.posts.first,
        direction,
      );
      expect(
        reputation,
        value == 1 ? (counted: false, reason: 'node_off') : null,
      );
      expect(controller.detail!.posts.first.vote, (
        upvotes: upvotes,
        downvotes: downvotes,
        viewerVote: value,
      ));
    }
    final writes = adapter.requests.skip(1);
    expect(writes.map((item) => jsonDecode(item.data as String)), [
      for (final value in [-1, 0, 1, -1, 1]) {'value': value, 'from': 'topic'},
    ]);
  });

  test('主帖和回帖使用各自的帖子 ID，连点去重并采用服务端计票', () async {
    await controller.refresh();
    final posts = controller.detail!.posts;
    final first = Completer<ResponseBody>();
    adapter.respond = (request) => request.uri.path.endsWith('/901/vote')
        ? first.future
        : authReply(_vote(0, 8, 1));
    final pending = controller.toggleVote(posts.first, up);
    await controller.toggleVote(posts.first, up);
    await controller.toggleVote(posts.first, down);
    await controller.toggleVote(posts.last, down);
    expect(controller.voteBusy(901), isTrue);
    expect(controller.detail!.posts.first.vote!.viewerVote, 0);
    expect(controller.detail!.posts.last.vote, (
      upvotes: 8,
      downvotes: 1,
      viewerVote: 0,
    ));
    first.complete(authReply(_vote(1, 17, 5)));
    await pending;
    await controller.toggleVote(posts.first, up);
    expect(controller.voteBusy(901), isFalse);
    expect(controller.detail!.posts.first.vote, (
      upvotes: 17,
      downvotes: 5,
      viewerVote: 1,
    ));
    final writes = adapter.requests.skip(1);
    expect(writes.map((item) => '${item.method} ${item.uri.path}'), [
      'PUT /api/v1/posts/901/vote',
      'PUT /api/v1/posts/902/vote',
    ]);
  });

  test('未确认的投票状态保留原值，不能切换', () async {
    adapter.respond = (_) => _page(viewer: 2);
    await controller.refresh();
    await controller.toggleVote(controller.detail!.posts.last, up);
    await controller.toggleVote(controller.detail!.posts.last, down);
    expect(controller.detail!.posts.last.vote!.viewerVote, 2);
    expect(adapter.requests, hasLength(1));
  });

  test('匿名和缺失投票字段时均不提交', () async {
    adapter.respond = (_) => _page(viewer: null);
    await controller.refresh();
    await controller.toggleVote(controller.detail!.posts.first, up);
    adapter.respond = (_) => _page();
    session.setAnonymous();
    await controller.refresh();
    await controller.toggleVote(controller.detail!.posts.first, down);
    expect(adapter.requests.every((item) => item.method == 'GET'), isTrue);
  });

  test('主题权限缺失、不完整或明确拒绝时均不提交', () async {
    for (final permissions in <Map<String, Object>?>[
      null,
      {},
      {'reply': true},
      for (final invalid in [false, 1, 'true'])
        {'reply': true, 'moderate': false, 'vote': invalid},
    ]) {
      adapter.respond = (_) => _page(permissions: permissions);
      await controller.refresh();
      final post = controller.detail!.posts.first;
      expect(controller.canToggleVote(post), isFalse);
      await controller.toggleVote(post, up);
    }
    expect(adapter.requests.every((item) => item.method == 'GET'), isTrue);
  });

  test('系统活动、受限帖子和未知类型即使有票数也不能投票', () async {
    for (final fields in <Map<String, Object>>[
      {'kind': 'action', 'action_code': 'featured'},
      {'kind': 'unknown'},
      {'deleted': true},
      {'hidden': true},
      {'locked': true},
      {'can_vote': false},
      {'author_id': 1},
    ]) {
      adapter.respond = (_) => _page(postFields: fields);
      await controller.refresh();
      final post = controller.detail!.posts.first;
      expect(controller.canToggleVote(post), isFalse);
      await controller.toggleVote(post, down);
      await controller.toggleVote(post, up);
    }
    expect(adapter.requests.every((item) => item.method == 'GET'), isTrue);
  });

  test('翻页撤销投票权限后旧楼层不能再投票', () async {
    await controller.refresh();
    final first = controller.detail!.posts.first;
    expect(controller.canToggleVote(first), isTrue);
    adapter.respond = (_) => _page(permissions: null);
    await controller.loadMore();
    expect(controller.canToggleVote(first), isFalse);
    await controller.toggleVote(controller.detail!.posts.first, up);
    expect(adapter.requests, hasLength(2));
  });

  test('票数无效或缺失时保留原状态，禁止自动重发', () async {
    for (final invalid in [
      {'viewer_vote': 1},
      _vote(1, -1, 0),
      {..._vote(1, 0, 0), 'viewer_vote': '1'},
    ]) {
      adapter.respond = (request) =>
          request.method == 'GET' ? _page() : authReply(invalid);
      await controller.refresh();
      final post = controller.detail!.posts.first;
      await controller.toggleVote(post, down);
      expect(controller.voteError(901), isA<FormatException>());
      expect(controller.voteUnconfirmed(901), isTrue);
      await controller.toggleVote(post, up);
      expect(controller.detail!.posts.first.vote, post.vote);
    }
    expect(adapter.requests, hasLength(6));
  });

  for (final status in [401, 403]) {
    test('$status 拒绝后重新读取详情，保留拒绝原因', () async {
      await controller.refresh();
      adapter.respond = (request) =>
          request.method == 'PUT' ? authReply({}, status) : _page(viewer: 1);
      await controller.toggleVote(controller.detail!.posts.first, down);
      expect(controller.actionError?.statusCode, status);
      expect(controller.detail!.posts.first.vote!.viewerVote, 1);
      expect(controller.canToggleVote(controller.detail!.posts.first), isFalse);
      expect(
        controller.canToggleVote(controller.detail!.posts.last),
        status == 403,
      );
      await controller.toggleVote(controller.detail!.posts.first, up);
      expect(adapter.requests.map((item) => item.method), [
        'GET',
        'PUT',
        'GET',
      ]);
      await controller.refresh();
      expect(controller.canToggleVote(controller.detail!.posts.first), isTrue);
    });
  }

  for (final status in [401, 403]) {
    test('第一帖 403 触发回读时，保留第二帖迟到的 $status', () async {
      await controller.refresh();
      final pending = Completer<ResponseBody>();
      final refreshing = Completer<void>();
      controller.addListener(() {
        if (controller.isLoading && !refreshing.isCompleted) {
          refreshing.complete();
        }
      });
      adapter.respond = (request) {
        if (request.method == 'GET') return _page();
        if (request.uri.path.endsWith('/901/vote')) return authReply({}, 403);
        return pending.isCompleted ? authReply({}, status) : pending.future;
      };
      final posts = controller.detail!.posts;
      final second = controller.toggleVote(posts.last, down);
      final first = controller.toggleVote(posts.first, up);
      await refreshing.future;
      pending.complete(authReply({}, status));
      await Future.wait([first, second]);
      expect(controller.actionError?.statusCode, status);
      for (final post in controller.detail!.posts) {
        expect(controller.canToggleVote(post), isFalse);
        await controller.toggleVote(post, up);
      }
      expect(adapter.requests.map((item) => item.method), [
        'GET',
        'PUT',
        'PUT',
        'GET',
      ]);
      await controller.refresh();
      expect(controller.detail!.posts.every(controller.canToggleVote), isTrue);
    });
  }

  test('429 只限制该帖，刷新后仍拦截两个方向，换号不受影响', () async {
    await controller.refresh();
    adapter.respond = (request) {
      if (request.method == 'GET') return _page();
      if (request.uri.path.endsWith('/901/vote')) return authReply({}, 429);
      return authReply(_vote(1, 4, 2));
    };
    await controller.toggleVote(controller.detail!.posts.first, up);
    await controller.refresh();
    final posts = controller.detail!.posts;
    await controller.toggleVote(posts.first, down);
    await controller.toggleVote(posts.first, up);
    await controller.toggleVote(posts.last, up);
    expect(controller.detail!.posts.last.vote!.viewerVote, 1);
    expect(
      adapter.requests.where((item) => item.method == 'PUT'),
      hasLength(2),
    );
    session.setAccount(userId: 2, bearerToken: 'second-account');
    await controller.refresh();
    expect(controller.canToggleVote(controller.detail!.posts.first), isTrue);
  });

  test('分页重叠时保留并发确认的收藏和投票', () async {
    await controller.refresh();
    final page = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.uri.queryParameters.containsKey('after')) return page.future;
      if (request.method == 'GET') return _page(saved: true);
      if (request.uri.path.endsWith('/vote')) return authReply(_vote(1, 8, 3));
      return ResponseBody.fromString('', 204);
    };
    final pending = controller.loadMore();
    await controller.toggleVote(controller.detail!.posts.first, up);
    await controller.toggleBookmark(controller.detail!.posts.first);
    expect(controller.detail!.posts.first.vote!.upvotes, 8);
    page.complete(_page());
    await pending;
    expect(controller.detail!.posts.first.viewerBookmarked, isTrue);
    expect(controller.detail!.posts.first.vote!.upvotes, 8);
  });

  test('刷新等投票写入结束再读取，写入失败也能解除等待', () async {
    await controller.refresh();
    final write = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (request) {
      if (request.method == 'GET') return _page(viewer: 1);
      started.complete();
      return write.future;
    };
    final pending = controller.toggleVote(controller.detail!.posts.first, up);
    await started.future;
    final refresh = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(adapter.requests, hasLength(2));
    write.complete(authReply({}, 500));
    await pending;
    await refresh;
    expect(controller.voteError(901), isNull);
    expect(controller.detail!.posts.first.vote!.viewerVote, 1);
  });

  test('切换账号立即丢弃旧投票和迟到结果', () async {
    await controller.refresh();
    final write = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (request) {
      if (request.method == 'GET') return _page(viewer: -1);
      started.complete();
      return write.future;
    };
    final pending = controller.toggleVote(controller.detail!.posts.first, up);
    await started.future;
    session.setAccount(userId: 2, bearerToken: 'test-two');
    expect(controller.detail, isNull);
    expect(controller.voteBusy(901), isFalse);
    await controller.refresh();
    write.complete(authReply(_vote(1, 12, 3)));
    await pending;
    expect(controller.detail!.posts.first.vote!.viewerVote, -1);
    expect(controller.voteError(901), isNull);
  });
}
