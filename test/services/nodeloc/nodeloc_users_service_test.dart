import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_topic_detail.dart';
import 'package:fluxdo/models/nodeloc_user_profile.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_user_profile_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_users_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);
  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/nodeloc_user_$name.json').readAsStringSync())
        as Map<String, dynamic>;

ResponseBody _json(Object value) =>
    ResponseBody.fromString(jsonEncode(value), 200);

void main() {
  test('真实本人、他人、匿名及隐藏等级声望的响应保持字段语义', () {
    final own = NodeLocUserProfile.fromJson(_fixture('self'));
    expect(own.id, 58513);
    expect(own.displayName, '不知道');
    expect(own.stats.postCount, 843);
    expect(own.stats.votesReceived, 448);
    expect(own.trustLevel, 4);
    expect(own.tierName, '钻石');
    expect(own.canMessage, isFalse);
    expect(own.ownedNodes.map((node) => node.slug), [
      'incognita',
      'buzhidaoblog',
      'store',
    ]);
    expect(
      own.createdAt!.toUtc(),
      DateTime.utc(2026, 7, 6, 7, 25, 12, 314, 73),
    );
    final otherJson = _fixture('other');
    final other = NodeLocUserProfile.fromJson(otherJson);
    expect(other.displayName, other.username);
    expect(other.title.text, 'MANAGER');
    expect(other.title.style?.effect, 'rainbow');
    expect(other.title.style?.color, '#e4c862');
    expect(other.title.visible(tierDisplayed: true), isTrue);
    expect(other.canMessage, isTrue);
    otherJson['user']['can_message'] = false;
    expect(NodeLocUserProfile.fromJson(otherJson).canMessage, isFalse);
    final hidden = _fixture('self');
    (hidden['user'] as Map).remove('trust_level');
    (hidden['user'] as Map).remove('tier_name');
    (hidden['stats'] as Map).remove('votes_received');
    final private = NodeLocUserProfile.fromJson(hidden);
    expect(private.trustLevel, isNull);
    expect(private.tierName, isNull);
    expect(private.stats.votesReceived, isNull);
    expect(private.stats.daysVisited, 155);
    expect(private.followingCount, 0);
  });

  test('缺失统计头衔安全解析，等级头衔仅在独立展示等级时去重', () {
    final json = <String, dynamic>{
      'user': <String, dynamic>{'id': 7, 'username': 'test'},
    };
    final minimal = NodeLocUserProfile.fromJson(json);
    expect(minimal.stats.postCount, isNull);
    expect(minimal.title.visible(tierDisplayed: false), isFalse);
    json['user'].addAll({'title': '钻石', 'title_source': 'tier'});
    final tier = NodeLocUserProfile.fromJson(json);
    expect(tier.title.visible(tierDisplayed: false), isTrue);
    expect(tier.title.visible(tierDisplayed: true), isFalse);
    for (final source in ['personal', 'group', 'node', 'achievement', null]) {
      json['user']['title_source'] = source;
      expect(
        NodeLocUserProfile.fromJson(json).title.visible(tierDisplayed: true),
        isTrue,
      );
    }
    expect(
      () => NodeLocUserProfile.fromJson({'user': {}}),
      throwsFormatException,
    );
  });

  test('帖子作者头衔使用相同样式，未知效果和畸形样式静态回退', () {
    final post = NodeLocTopicPost.fromJson({
      'id': 1,
      'post_number': 1,
      'html': '',
      'author': 'test',
      'author_title': '头衔',
      'author_title_source': 'tier',
      'author_title_style': {
        'color': '#123456',
        'bg': '#abcdef',
        'effect': 'future',
      },
    });
    expect(post.displayTitle.style?.background, '#abcdef');
    expect(post.displayTitle.style?.effect, 'future');
    expect(post.displayTitle.visible(tierDisplayed: false), isTrue);
    final json = _fixture('other');
    json['user']['title_style'] = {'color': 'red', 'bg': '#fff', 'effect': 1};
    final title = NodeLocUserProfile.fromJson(json).title;
    expect(title.style?.color, isNull);
    expect(title.style?.background, isNull);
    expect(title.style?.effect, isNull);
    expect(title.text, 'MANAGER');
  });

  test('用户路径编码、原生身份头及 404 重试，不请求旧站端点', () async {
    final requests = <RequestOptions>[];
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'fixture-token');
    addTearDown(session.dispose);
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: _Adapter((options) async {
        requests.add(options);
        if (requests.length == 1) {
          return ResponseBody.fromString(
            '{"error":{"code":"not_found","message":"用户不存在"}}',
            404,
          );
        }
        return _json(_fixture('self'));
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserProfileController(
      NodeLocUsersService(transport),
      '测试+用户?',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.profile, isNull);
    expect((controller.error as NodeLocApiException).code, 'not_found');
    await controller.refresh();
    expect(controller.profile?.id, 58513);
    expect(controller.error, isNull);
    expect(requests, hasLength(2));
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.uri.pathSegments, ['api', 'v1', 'users', '测试+用户?']);
      expect(request.uri.query, isEmpty);
      expect(request.headers['authorization'], 'Bearer fixture-token');
      expect(request.headers.containsKey('cookie'), isFalse);
    }
  });

  test('账号切换同步清除旧字段，迟到刷新不能覆盖新身份，卸载取消请求', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 58513, bearerToken: 'account-a');
    addTearDown(session.dispose);
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    var requests = 0;
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: _Adapter((_) async {
        requests++;
        if (requests == 2) {
          started.complete();
          return pending.future;
        }
        if (requests == 1) return _json(_fixture('self'));
        return _json({
          'user': {'id': 58513, 'username': 'buzhidao10068'},
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserProfileController(
      NodeLocUsersService(transport),
      'buzhidao10068',
    );
    await controller.refresh();
    expect(controller.profile?.stats.votesReceived, 448);
    final oldIdentity = controller.identity;
    final oldRefresh = controller.refresh();
    await started.future;
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
    });
    session.setAccount(userId: 1, bearerToken: 'account-b');
    expect(controller.profile, isNull);
    expect(controller.identity, isNot(same(oldIdentity)));
    await loaded.future;
    pending.complete(_json(_fixture('self')));
    await oldRefresh;
    expect(controller.profile?.stats.votesReceived, isNull);
    expect(controller.profile?.trustLevel, isNull);
    final last = controller.refresh();
    controller.dispose();
    await last;
    session.setAnonymous();
    expect(requests, 3);
  });
}
