import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_account_settings.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_account_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_account_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

import 'nodeloc_me_profile_test.dart' show MeAdapter, meReply;

/// 使用合成身份；保留网页样本的嵌套结构、空串与显式 false。
class AccountFixture {
  final settings = <String, dynamic>{
    'delivery': {
      'quiet': false,
      'quiet_from': '23:00',
      'quiet_to': '08:00',
      'tz': 'Asia/Shanghai',
      'skip_seen': true,
      'mail_freq': 'hour',
      'tg_preview': true,
    },
    'home_sort_default': 'latest',
    'notify_defaults': {
      'follow': {'site': true, 'mail': true, 'tg': false},
      'mention': {'site': true, 'mail': false, 'tg': true},
      'future_event': {'site': true},
    },
    'settings': <String, dynamic>{
      'notify': {'follow.mail': false, 'announcement_email': true},
      'show_online': false,
      'palette_light': {'scheme': 'default'},
      'message_policy': 'everyone',
    },
  };
  final activity = <String, dynamic>{
    'me': {
      'username': 'fixture',
      'name': '测试用户',
      'avatar_url': 'https://example.com/avatar.jpg',
      'cover_url': 'https://example.com/cover.jpg',
    },
    'status': {'emoji': '', 'text': '', 'expires_at': null, 'pause': false},
  };
  final sessions = [
    for (final id in [1, 2])
      {
        'id': id,
        'current': id == 1,
        'user_agent': 'Fixture device $id',
        'ip': '192.0.2.$id',
        'last_seen_at': '2026-12-08T16:31:09+08:00',
        'created_at': '2026-11-29T15:17:38+08:00',
      },
  ];
  bool enabled = false;
  final codes = ['fixture-backup-one', 'fixture-backup-two'];

  Future<ResponseBody> respond(RequestOptions request) async {
    final path = request.uri.path.replaceFirst('/api/v1', '');
    final body = request.data == null
        ? <String, dynamic>{}
        : jsonDecode(request.data as String) as Map<String, dynamic>;
    switch ((request.method, path)) {
      case ('GET', '/me/account'):
        return meReply({
          'account': {
            'cover_url': 'https://example.com/cover.jpg',
            'created_at': '2026-07-06T15:25:12.314073+08:00',
            'has_password': true,
            'password_changed_at': null,
            'pending_email': '',
            'phone': '',
          },
        });
      case ('GET', '/me/settings'):
        return meReply(settings);
      case ('PUT', '/me/settings'):
        final current = settings['settings'] as Map<String, dynamic>;
        final notify = body.remove('notify');
        if (notify != null) {
          (current['notify'] as Map<String, bool>).addAll(
            Map<String, bool>.from(notify as Map),
          );
        }
        current.addAll(body);
        return meReply(settings);
      case ('GET', '/me/status'):
        return meReply(activity);
      case ('PUT', '/me/status'):
        activity['status'] = {...body, 'expires_at': body['until']};
        return meReply({'status': activity['status']});
      case ('DELETE', '/me/status'):
        activity['status'] = {
          'emoji': '',
          'text': '',
          'pause': false,
          'expires_at': null,
        };
        return meReply({}, status: 204);
      case ('GET', '/me/sessions'):
        return meReply({'sessions': sessions});
      case ('DELETE', '/me/sessions/2'):
        sessions.removeWhere((s) => s['id'] == 2);
        return meReply({}, status: 204);
      case ('DELETE', '/me/sessions'):
        sessions.removeWhere((s) => s['current'] == false);
        return meReply({'revoked': 1});
      case ('GET', '/me/two-factor'):
        return meReply({'enabled': enabled, 'backup_codes_left': 0});
      case ('POST', '/me/two-factor'):
        return meReply({
          'secret': 'FIXTUREKEY',
          'uri': 'otpauth://totp/fixture',
        });
      case ('PUT', '/me/two-factor'):
        enabled = true;
        return meReply({'backup_codes': codes});
      case ('POST', '/me/two-factor/backup-codes'):
        return meReply({'backup_codes': codes});
      case ('DELETE', '/me/two-factor'):
        enabled = false;
        return meReply({}, status: 204);
      case ('POST', '/me/reauth'):
        return meReply({
          'verified_until': DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 10))
              .toIso8601String(),
        });
      default:
        throw StateError('未预期请求 ${request.method} $path');
    }
  }
}

Future<({NodeLocVerificationMethod method, String value})?>
noVerification() async => null;

void main() {
  late AccountFixture fixture;
  late NodeLocSession session;
  late MeAdapter adapter;
  late NodeLocAccountController controller;

  void create([Future<ResponseBody> Function(RequestOptions)? respond]) {
    adapter = MeAdapter(respond ?? fixture.respond);
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    controller = NodeLocAccountController(NodeLocAccountService(transport));
    addTearDown(() {
      controller.dispose();
      transport.close();
    });
  }

  Iterable<RequestOptions> getWrites() =>
      adapter.requests.where((r) => r.method != 'GET');
  Map<String, dynamic> payload(RequestOptions request) =>
      jsonDecode(request.data as String) as Map<String, dynamic>;
  Future<bool> toggle() => controller.setBoolean(
    NodeLocBooleanPreference.showOnline,
    true,
    noVerification,
  );
  ResponseBody reauthRequired() => meReply({
    'error': {'code': 'reauth_required'},
  }, status: 403);

  setUp(() {
    fixture = AccountFixture();
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'account-test-token');
    addTearDown(session.dispose);
  });

  test('网页响应解析保留显式 false、空串、未知通知类别与时区', () async {
    create();
    expect(await controller.load(), isTrue);
    final data = controller.data!;
    expect(
      data.account.createdAt!.toUtc(),
      DateTime.utc(2026, 7, 6, 7, 25, 12, 314, 73),
    );
    expect(data.account.pendingEmail, '');
    expect(data.settings.booleans, {
      NodeLocBooleanPreference.showOnline: false,
    });
    expect(
      data.settings.notifications.value(
        const NodeLocNotificationPreference(
          'follow',
          NodeLocNotificationChannel.mail,
        ),
      ),
      isFalse,
    );
    expect(
      data.settings.notifications.entries.map((p) => p.key),
      contains('future_event.site'),
    );
    expect(data.twoFactor.backupCodesLeft, 0);
    expect(data.status.expiresAt, isNull);
  });

  test('布尔设置最小写入，回读服务器结果且不透传未知字段', () async {
    create();
    await controller.load();
    expect(await toggle(), isTrue);
    expect(payload(getWrites().single), {'show_online': true});
    expect(
      controller.data!.settings.booleans[NodeLocBooleanPreference.showOnline],
      isTrue,
    );
    expect(adapter.requests.where((r) => r.method == 'GET'), hasLength(10));
    expect(
      await controller.setBoolean(
        NodeLocBooleanPreference.showAdult,
        true,
        noVerification,
      ),
      isFalse,
    );
    expect(getWrites(), hasLength(1));
  });

  test('私信三态仅写策略字段，回读结果不受旧布尔字段影响', () async {
    (fixture.settings['settings'] as Map)['allow_messages'] = true;
    create();
    await controller.load();
    for (final policy in [
      NodeLocMessagePolicy.nobody,
      NodeLocMessagePolicy.following,
      NodeLocMessagePolicy.everyone,
    ]) {
      expect(await controller.setMessagePolicy(policy, noVerification), isTrue);
      expect(payload(getWrites().last), {'message_policy': policy.name});
      expect(controller.data!.settings.messagePolicy, policy);
    }
    expect(getWrites(), hasLength(3));
  });

  test('缺失或未知私信策略不回退到旧开关且禁止写入', () async {
    final settings = fixture.settings['settings'] as Map;
    settings['allow_messages'] = true;
    create();
    for (final value in [null, 'future_policy']) {
      settings['message_policy'] = value;
      if (value == null) settings.remove('message_policy');
      expect(await controller.load(), isTrue);
      expect(controller.data!.settings.messagePolicy, isNull);
      expect(
        await controller.setMessagePolicy(
          NodeLocMessagePolicy.everyone,
          noVerification,
        ),
        isFalse,
      );
    }
    expect(getWrites(), isEmpty);
  });

  test('私信回显采用回读策略而非本地提交值', () async {
    create((request) async {
      if (request.method == 'PUT') {
        return meReply(fixture.settings);
      }
      return fixture.respond(request);
    });
    await controller.load();
    await controller.setMessagePolicy(
      NodeLocMessagePolicy.nobody,
      noVerification,
    );
    expect(
      controller.data!.settings.messagePolicy,
      NodeLocMessagePolicy.everyone,
    );
  });

  test('通知单键写入往返，不覆盖其他设备更新与未知通知键', () async {
    create();
    await controller.load();
    final notify = (fixture.settings['settings'] as Map)['notify'] as Map;
    notify['future.tg'] = true;
    notify['follow.mail'] = true;
    const preference = NodeLocNotificationPreference(
      'mention',
      NodeLocNotificationChannel.tg,
    );
    for (final value in [false, true]) {
      expect(
        await controller.setNotification(preference, value, noVerification),
        isTrue,
      );
      expect(payload(getWrites().last), {
        'notify': {'mention.tg': value},
      });
      expect(controller.data!.settings.notifications.value(preference), value);
      expect(controller.data!.settings.notifications.overrides, {
        'follow.mail': true,
        'announcement_email': true,
        'future.tg': true,
        'mention.tg': value,
      });
    }
    expect(adapter.requests.where((r) => r.method == 'GET'), hasLength(15));
  });

  test('未返回的通知渠道不允许提交', () async {
    create();
    await controller.load();
    expect(
      await controller.setNotification(
        const NodeLocNotificationPreference(
          'future_event',
          NodeLocNotificationChannel.mail,
        ),
        true,
        noVerification,
      ),
      isFalse,
    );
    expect(getWrites(), isEmpty);
    expect(controller.readbackPending, isFalse);
    expect(controller.canWrite, isTrue);
  });

  test('活动状态保存原到期时间、暂停标志，并支持 204 清除', () async {
    create();
    await controller.load();
    expect(
      await controller.setStatus(
        NodeLocActivityStatus(
          emoji: '💻',
          text: '忙碌',
          pause: true,
          expiresAt: DateTime.utc(2030),
        ),
        noVerification,
      ),
      isTrue,
    );
    expect(payload(getWrites().single), {
      'emoji': '💻',
      'text': '忙碌',
      'pause': true,
      'until': '2030-01-01T00:00:00.000Z',
    });
    expect(controller.data!.status.text, '忙碌');
    expect(await controller.clearStatus(noVerification), isTrue);
    expect(controller.data!.status.text, '');
  });

  test('禁止撤销当前会话，单独撤销其他会话后回读', () async {
    create();
    await controller.load();
    await expectLater(
      controller.service.revokeSession(
        controller.data!.sessions.first,
        CancelToken(),
      ),
      throwsArgumentError,
    );
    expect(
      await controller.revoke(controller.data!.sessions.first, noVerification),
      isFalse,
    );
    expect(controller.readbackPending, isFalse);
    expect(getWrites(), isEmpty);
    expect(
      await controller.revoke(controller.data!.sessions.last, noVerification),
      isTrue,
    );
    expect(getWrites().single.uri.path, '/api/v1/me/sessions/2');
    expect(controller.data!.sessions.single.current, isTrue);
  });

  test('撤销其他会话使用集合 DELETE 并保留当前会话', () async {
    create();
    await controller.load();
    expect(await controller.revokeOthers(noVerification), isTrue);
    expect(getWrites().single.uri.path, '/api/v1/me/sessions');
    expect(controller.data!.sessions.single.current, isTrue);
  });

  test('reauth 只发送选择的凭据，明确拒绝的操作仅重试一次', () async {
    var verified = false;
    create((r) async {
      if (r.method == 'POST' && r.uri.path.endsWith('/reauth')) verified = true;
      if (r.method == 'DELETE' && !verified) return reauthRequired();
      return fixture.respond(r);
    });
    await controller.load();
    expect(
      await controller.revokeOthers(
        () async => (
          method: NodeLocVerificationMethod.password,
          value: 'test-password',
        ),
      ),
      isTrue,
    );
    expect(getWrites().map((r) => r.method), ['DELETE', 'POST', 'DELETE']);
    expect(payload(getWrites().elementAt(1)), {'password': 'test-password'});
  });

  test('取消重新验证不重放操作', () async {
    create(
      (r) async => r.method == 'DELETE' ? reauthRequired() : fixture.respond(r),
    );
    await controller.load();
    expect(await controller.revokeOthers(noVerification), isFalse);
    expect(getWrites(), hasLength(1));
    expect(controller.canWrite, isTrue);
  });

  test('重新验证后再次拒绝停止重试', () async {
    create(
      (r) async => r.method == 'DELETE' ? reauthRequired() : fixture.respond(r),
    );
    await controller.load();
    var prompts = 0;
    expect(
      await controller.revokeOthers(() async {
        prompts++;
        return (method: NodeLocVerificationMethod.code, value: '123456');
      }),
      isFalse,
    );
    expect(prompts, 1);
    expect(getWrites(), hasLength(3));
    expect(controller.failure, NodeLocAccountFailure.reauth);
  });

  test('reauth 失败不重放受保护操作', () async {
    create((r) async {
      if (r.method == 'DELETE') return reauthRequired();
      if (r.method == 'POST') {
        return meReply({
          'error': {'code': 'invalid'},
        }, status: 422);
      }
      return fixture.respond(r);
    });
    await controller.load();
    expect(
      await controller.revokeOthers(
        () async => (method: NodeLocVerificationMethod.code, value: '123456'),
      ),
      isFalse,
    );
    expect(getWrites(), hasLength(2));
    expect(controller.failure, NodeLocAccountFailure.validation);
  });

  test('两步验证设置、启用、重新生成、禁用按协议往返且清理密钥', () async {
    create();
    await controller.load();
    expect(await controller.startTwoFactor(noVerification), isTrue);
    expect(controller.enrollment!.secret, 'FIXTUREKEY');
    expect(await controller.enableTwoFactor('123456', noVerification), isTrue);
    expect(controller.enrollment, isNull);
    expect(controller.backupCodes, fixture.codes);
    expect(controller.data!.twoFactor.enabled, isTrue);
    controller.clearSecrets();
    expect(await controller.regenerateCodes('654321', noVerification), isTrue);
    expect(controller.backupCodes, fixture.codes);
    expect(await controller.disableTwoFactor('123456', noVerification), isTrue);
    expect(controller.backupCodes, isEmpty);
    expect(controller.data!.twoFactor.enabled, isFalse);
    expect(getWrites().map((r) => r.method), ['POST', 'PUT', 'POST', 'DELETE']);
    expect(payload(getWrites().elementAt(2)), {'code': '654321'});
  });

  test('安全操作响应丢失不自动重放，回读后仍要求网页核对', () async {
    create((r) async {
      if (r.method == 'POST') throw StateError('lost response');
      return fixture.respond(r);
    });
    await controller.load();
    expect(await controller.startTwoFactor(noVerification), isFalse);
    expect(controller.failure, NodeLocAccountFailure.secretLost);
    expect(controller.readbackPending, isTrue);
    expect(controller.securityRecoveryRequired, isTrue);
    expect(await controller.load(), isTrue);
    expect(await controller.startTwoFactor(noVerification), isFalse);
    expect(getWrites(), hasLength(1));
  });

  test('切换到验证器清除密钥，但允许用验证码完成待启用流程', () async {
    create();
    await controller.load();
    await controller.startTwoFactor(noVerification);
    controller.clearSecrets(background: true);
    expect(controller.enrollment, isNull);
    expect(controller.hasPendingEnrollment, isTrue);
    expect(await controller.startTwoFactor(noVerification), isFalse);
    expect(await controller.enableTwoFactor('123456', noVerification), isTrue);
    expect(controller.hasPendingEnrollment, isFalse);
    controller.clearSecrets(background: true);
    expect(controller.backupCodes, isEmpty);
    expect(controller.securityRecoveryRequired, isTrue);
  });

  test('写成功但回读失败时锁定写入，刷新仅 GET', () async {
    var written = false;
    var failRead = true;
    create((r) async {
      if (r.method == 'PUT') {
        written = true;
        return fixture.respond(r);
      }
      if (written && failRead) return meReply({}, status: 503);
      return fixture.respond(r);
    });
    await controller.load();
    expect(await toggle(), isFalse);
    expect(controller.readbackPending, isTrue);
    expect(await toggle(), isFalse);
    failRead = false;
    expect(await controller.load(), isTrue);
    expect(controller.canWrite, isTrue);
    expect(getWrites(), hasLength(1));
  });

  test('普通写入传输异常只允许回读，不自动再次 PUT', () async {
    create((r) async {
      if (r.method == 'PUT') {
        await fixture.respond(r);
        throw StateError('lost response');
      }
      return fixture.respond(r);
    });
    await controller.load();
    expect(await toggle(), isFalse);
    expect(controller.failure, NodeLocAccountFailure.uncertain);
    expect(await toggle(), isFalse);
    expect(await controller.load(), isTrue);
    expect(
      controller.data!.settings.booleans[NodeLocBooleanPreference.showOnline],
      isTrue,
    );
    expect(getWrites(), hasLength(1));
  });

  test('429 暂停请求，不发起自动重试', () async {
    create(
      (r) async => r.method == 'PUT'
          ? meReply({
              'error': {'code': 'rate_limited'},
            }, status: 429)
          : fixture.respond(r),
    );
    await controller.load();
    expect(await toggle(), isFalse);
    expect(controller.failure, NodeLocAccountFailure.rateLimited);
    expect(controller.canRequest, isFalse);
    expect(await controller.load(), isFalse);
    expect(getWrites(), hasLength(1));
  });

  test('后台清理密钥且迟到的密钥响应不会重新出现', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    create((r) async {
      if (r.method == 'POST') {
        started.complete();
        return pending.future;
      }
      return fixture.respond(r);
    });
    await controller.load();
    final operation = controller.startTwoFactor(noVerification);
    await started.future;
    controller.clearSecrets(background: true);
    pending.complete(
      meReply({'secret': 'LATEKEY', 'uri': 'otpauth://totp/late'}),
    );
    await operation;
    expect(controller.enrollment, isNull);
    expect(controller.securityRecoveryRequired, isTrue);
  });

  test('切换账号立即清理数据且丢弃旧账号迟到响应', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    create((r) async {
      if (r.method == 'POST') {
        started.complete();
        return pending.future;
      }
      return fixture.respond(r);
    });
    await controller.load();
    final operation = controller.startTwoFactor(noVerification);
    await started.future;
    session.setAccount(userId: 43, bearerToken: 'other-test-token');
    pending.complete(
      meReply({'secret': 'OLDKEY', 'uri': 'otpauth://totp/old'}),
    );
    expect(await operation, isFalse);
    expect(controller.invalidated, isTrue);
    expect(controller.enrollment, isNull);
    expect(controller.backupCodes, isEmpty);
    expect(controller.data, isNull);
  });

  test('后台发生在重新验证期间不重放安全操作', () async {
    create(
      (r) async => r.method == 'POST' && r.uri.path.endsWith('/two-factor')
          ? reauthRequired()
          : fixture.respond(r),
    );
    await controller.load();
    expect(
      await controller.startTwoFactor(() async {
        controller.clearSecrets(background: true);
        return (method: NodeLocVerificationMethod.code, value: '123456');
      }),
      isFalse,
    );
    expect(getWrites(), hasLength(1));
  });
}
