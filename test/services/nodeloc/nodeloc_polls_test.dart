import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_poll.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_polls_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';

import '../../fixtures/nodeloc_poll.dart';
import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocTopicDetailService service;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production);
    adapter = AuthAdapter((_) => authReply({'polls': []}));
    service = NodeLocTopicDetailService(
      NodeLocApiTransport(
        session: session,
        adapter: adapter,
        acceptLanguage: 'zh',
      ),
    );
    addTearDown(session.dispose);
  });

  Future<NodeLocPoll> vote(List<int> ids) => service.setPollVotes(
    pollId: 141,
    optionIds: ids,
    scope: session.scope,
    cancelToken: CancelToken(),
  );

  test('游客按帖子 ID 读取，明确的空列表表示无投票', () async {
    expect(await service.getPostPolls(postId: 91), isEmpty);
    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.path, '/api/v1/posts/91/polls');
    expect(request.data, isNull);
    expect(request.headers[HttpHeaders.authorizationHeader], isNull);
  });

  test('按投票 ID 提交选项数组，保留服务端结果', () async {
    session.setAccount(userId: 1, bearerToken: 'test-session');
    final polls = [
      nodeLocOpenPoll,
      {...nodeLocOpenPoll, 'id': 142, 'name': 'second'},
    ];
    adapter.respond = (_) => authReply({'polls': polls});
    final loaded = await service.getPostPolls(postId: 1108798);
    expect(loaded.keys, ['poll', 'second']);
    expect(loaded['second']!.id, 142);
    for (final ids in [
      [580],
      [581, 580],
    ]) {
      adapter.respond = (_) => authReply({
        'poll': ids.length == 1
            ? nodeLocVotedPoll
            : {
                ...nodeLocVotedPoll,
                'multiple': true,
                'max': 2,
                'max_choices': 2,
                'options': [
                  {'id': 580, 'text': '1', 'votes': 6, 'chosen': true},
                  {'id': 581, 'text': '2', 'votes': 3, 'chosen': true},
                ],
              },
      });
      final result = await vote(ids);
      expect(result.chosen, ids.toSet());
      expect(result.options.first.votes, ids.length == 1 ? 1 : 6);
      expect(result.canVote, isFalse);
      final request = adapter.requests.last;
      expect(request.method, 'PUT');
      expect(request.uri.path, '/api/v1/polls/141/votes');
      expect(jsonDecode(request.data as String), {'option_ids': ids});
    }
    expect(adapter.requests, hasLength(3));
  });

  test('过期、关闭、无权和改票条件不完整时不允许提交', () {
    for (final fields in [
      {'closed': true},
      {'closed_at': '2020-01-01T00:00:00Z'},
      {'close_at': '2020-01-01T00:00:00Z'},
      {'closes_at': '2020-01-01T00:00:00Z'},
      {'can_vote': false},
      {...nodeLocVotedPoll, 'allow_change_vote': true},
      {...nodeLocVotedPoll, 'can_change_vote': true},
    ]) {
      final poll = NodeLocPoll.fromJson({...nodeLocOpenPoll, ...fields});
      expect(poll.accepts({581}), isFalse);
    }
  });

  test('不接受跨帖、重名、选项异常和过期时间字段错误的投票', () async {
    for (final fields in [
      {'post_id': 999},
      {'voted': true},
      {'max_choices': 0},
      {'closes_at': 'unknown'},
      {
        'options': [
          {'id': 1, 'text': '选项'},
        ],
      },
      {
        'options': [
          {'id': 580, 'text': '1', 'chosen': false},
          {'id': 580, 'text': '2', 'chosen': false},
        ],
      },
    ]) {
      adapter.respond = (_) => authReply({
        'polls': [
          {...nodeLocOpenPoll, ...fields},
        ],
      });
      await expectLater(
        service.getPostPolls(postId: 1108798),
        throwsFormatException,
      );
    }
    adapter.respond = (_) => authReply({
      'polls': [
        nodeLocOpenPoll,
        {...nodeLocOpenPoll, 'id': 142},
      ],
    });
    await expectLater(
      service.getPostPolls(postId: 1108798),
      throwsFormatException,
    );
  });

  test('按题串行提交，拒绝未知选项并按服务端选择回显不一致的结果', () async {
    session.setAccount(userId: 1, bearerToken: 'test-session');
    adapter.respond = (_) => authReply({
      'polls': [nodeLocOpenPoll],
    });
    final controller = NodeLocPollsController(
      service,
      1108798,
      requestIdentity: Object(),
      isRejected: (_) => false,
      onActionRejection: (_, _, _) async {},
    );
    addTearDown(controller.dispose);
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!loaded.isCompleted) loaded.complete();
    });
    await loaded.future;
    final poll = controller.poll('poll')!;
    await controller.submit(poll, {580, 581});
    await controller.submit(poll, {999});
    expect(adapter.requests, hasLength(1));
    adapter.respond = (_) => authReply({'poll': nodeLocVotedPoll});
    final write = controller.submit(poll, {581});
    await controller.submit(poll, {580});
    await write;
    expect(adapter.requests, hasLength(2));
    final updated = controller.poll('poll')!;
    expect(updated.chosen, {580});
    expect(controller.error(updated), isA<FormatException>());
    expect(controller.canVote(updated), isFalse);
  });

  test('游客和无效选项不发起写请求', () async {
    await expectLater(vote([1]), throwsA(isA<NodeLocStaleSessionException>()));
    session.setAccount(userId: 1, bearerToken: 'test-session');
    for (final ids in <List<int>>[
      [],
      [0],
      [1, 1],
    ]) {
      await expectLater(vote(ids), throwsArgumentError);
    }
    expect(adapter.requests, isEmpty);
  });

  test('响应缺失或结构异常不能当成无投票或写入成功', () async {
    session.setAccount(userId: 1, bearerToken: 'test-session');
    for (final value in [
      null,
      {},
      [null],
      [{}],
    ]) {
      adapter.respond = (_) => authReply({'polls': value});
      await expectLater(
        service.getPostPolls(postId: 91),
        throwsFormatException,
      );
      adapter.respond = (_) => authReply({'poll': value});
      await expectLater(vote([1]), throwsFormatException);
    }
    adapter.respond = (_) => authReply(null, 204);
    await expectLater(vote([1]), throwsA(isA<NodeLocProtocolException>()));
  });

  test('保留拒绝和字段校验错误，不自动重投', () async {
    session.setAccount(userId: 1, bearerToken: 'test-session');
    for (final status in [401, 403, 422]) {
      adapter.respond = (_) => authReply({
        'error': {
          'code': 'invalid',
          'fields': {'option_ids': '选项不可用'},
        },
      }, status);
      await expectLater(
        vote([1]),
        throwsA(
          isA<NodeLocApiException>()
              .having((error) => error.statusCode, 'status', status)
              .having((error) => error.fields['option_ids'], 'field', '选项不可用'),
        ),
      );
    }
    expect(adapter.requests, hasLength(3));
  });

  test('切换账号后丢弃迟到的投票响应', () async {
    session.setAccount(userId: 1, bearerToken: 'test-session');
    final sent = Completer<void>();
    final response = Completer<ResponseBody>();
    adapter.respond = (_) {
      sent.complete();
      return response.future;
    };
    final pending = vote([1]);
    await sent.future;
    session.setAccount(userId: 2, bearerToken: 'other-session');
    response.complete(
      authReply({
        'poll': {'id': 23},
      }),
    );
    await expectLater(pending, throwsA(isA<NodeLocStaleSessionException>()));
  });
}
