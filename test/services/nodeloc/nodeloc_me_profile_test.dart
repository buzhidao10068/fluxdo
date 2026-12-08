import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_me_profile.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_me_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_me_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

class MeAdapter implements HttpClientAdapter {
  MeAdapter(this.respond);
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

Map<String, dynamic> meUser() => {
  'id': 42,
  'username': 'alice',
  'name': 'Alice',
  'bio_raw': '原来的简介\n第二行',
  'website': 'https://example.com',
  'location': '杭州',
  'email': 'private@example.com',
};

ResponseBody meReply(Object value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status);

void main() {
  test('原始资料区分缺失、空串和空值，三态合并不携带隐私字段', () {
    final json = meUser()..['location'] = null;
    final profile = NodeLocMeProfile.fromJson(json);
    expect(profile.contains(NodeLocProfileField.location), isTrue);
    expect(profile.value(NodeLocProfileField.location), isNull);
    expect(
      () => profile.merge({}),
      throwsA(isA<NodeLocProfileMissingFieldException>()),
    );
    final payload = profile.merge({
      NodeLocProfileField.name: const NodeLocProfileEdit.set('新名称'),
      NodeLocProfileField.bio: const NodeLocProfileEdit.keep(),
      NodeLocProfileField.website: const NodeLocProfileEdit.clear(),
      NodeLocProfileField.location: const NodeLocProfileEdit.clear(),
    });
    expect(payload, {
      'name': '新名称',
      'bio': '原来的简介\n第二行',
      'website': '',
      'location': '',
    });
    json.remove('website');
    json['location'] = '';
    final missing = NodeLocMeProfile.fromJson(json);
    expect(missing.contains(NodeLocProfileField.website), isFalse);
    expect(
      () => missing.merge({}),
      throwsA(isA<NodeLocProfileMissingFieldException>()),
    );
    expect(
      missing.merge({
        NodeLocProfileField.website: const NodeLocProfileEdit.clear(),
      })['website'],
      '',
    );
  });

  late NodeLocSession session;
  late MeAdapter adapter;
  late NodeLocMeController controller;
  late Map<String, dynamic> stored;

  void create(Future<ResponseBody> Function(RequestOptions) respond) {
    adapter = MeAdapter(respond);
    controller = NodeLocMeController(
      service: NodeLocMeService(
        NodeLocApiTransport(
          session: session,
          acceptLanguage: 'zh-CN',
          adapter: adapter,
        ),
      ),
      session: session,
    );
    addTearDown(controller.dispose);
  }

  Future<ResponseBody> normal(RequestOptions request) async {
    if (request.method == 'PUT') {
      final payload =
          jsonDecode(request.data as String) as Map<String, dynamic>;
      for (final field in NodeLocProfileField.values) {
        stored[field.readKey] = payload[field.writeKey];
      }
      return meReply({
        'user': {'id': 42, 'username': 'alice'},
      });
    }
    return meReply({'user': stored});
  }

  setUp(() {
    stored = meUser();
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'fixture-token');
  });

  tearDown(() {
    session.dispose();
  });

  test('仅改名称仍提交全部四字段，并保留保存前其他设备的新资料', () async {
    create(normal);
    expect(await controller.load(), isTrue);
    controller.setValue(NodeLocProfileField.name, '新名称');
    stored['location'] = '北京';
    expect(await controller.save(), isTrue);
    expect(adapter.requests.map((r) => r.method), ['GET', 'GET', 'PUT', 'GET']);
    final put = adapter.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.uri.path, '/api/v1/me');
    expect(put.headers['Authorization'], 'Bearer fixture-token');
    expect(jsonDecode(put.data as String), {
      'name': '新名称',
      'bio': '原来的简介\n第二行',
      'website': 'https://example.com',
      'location': '北京',
    });
    expect(controller.profile!.value(NodeLocProfileField.location), '北京');
    expect(controller.dirty, isFalse);
  });

  test('清空简介使用 bio 空串，其他字段保持原始内容', () async {
    create(normal);
    await controller.load();
    controller.setValue(NodeLocProfileField.bio, '');
    expect(await controller.save(), isTrue);
    expect(stored['bio_raw'], '');
    expect(stored['name'], 'Alice');
  });

  test('保留字段缺失时不发 PUT', () async {
    create(normal);
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    stored.remove('website');
    expect(await controller.save(), isFalse);
    expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
    expect(controller.dirty, isTrue);
  });

  test('422 保留草稿并映射字段错误', () async {
    create(
      (request) async => request.method == 'PUT'
          ? meReply({
              'error': {
                'code': 'invalid',
                'fields': {'name': 'too_long'},
              },
            }, status: 422)
          : normal(request),
    );
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    expect(await controller.save(), isFalse);
    expect(controller.dirty, isTrue);
    expect(controller.fieldErrors, isNotEmpty);
    expect(controller.readbackPending, isFalse);
  });

  test('写入成功回读失败只重试 GET，不重复 PUT', () async {
    var written = false;
    var failRead = true;
    create((request) async {
      if (request.method == 'PUT') {
        written = true;
        return normal(request);
      }
      if (written && failRead) {
        return meReply({
          'error': {'code': 'unavailable'},
        }, status: 503);
      }
      return normal(request);
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    expect(await controller.save(), isFalse);
    expect(controller.readbackPending, isTrue);
    expect(await controller.save(), isFalse);
    failRead = false;
    expect(await controller.retryReadback(), isTrue);
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    expect(controller.profile!.value(NodeLocProfileField.name), '新名称');
    expect(controller.readbackPending, isFalse);
  });

  test('重复保存不会发出第二条写链', () async {
    final gate = Completer<ResponseBody>();
    create(
      (request) async =>
          adapter.requests.length == 2 ? gate.future : normal(request),
    );
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    final saving = controller.save();
    expect(await controller.save(), isFalse);
    gate.complete(meReply({'user': stored}));
    expect(await saving, isTrue);
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.receiveTimeout,
  ]) {
    test('PUT 已落库但 $type 时先回读确认，不重复写入', () async {
      create((request) async {
        final response = await normal(request);
        if (request.method == 'PUT') {
          throw DioException(requestOptions: request, type: type);
        }
        return response;
      });
      await controller.load();
      controller.setValue(NodeLocProfileField.name, '新名称');
      expect(await controller.save(), isFalse);
      expect(stored['name'], '新名称');
      expect(controller.writeUncertain, isTrue);
      expect(controller.readbackPending, isTrue);
      controller.setValue(NodeLocProfileField.name, '不能修改');
      expect(controller.value(NodeLocProfileField.name), '新名称');
      expect(await controller.save(), isFalse);
      expect(await controller.load(), isFalse);
      expect(await controller.retryReadback(), isTrue);
      expect(controller.writeUncertain, isFalse);
      expect(controller.dirty, isFalse);
      expect(adapter.requests.map((r) => r.method), [
        'GET',
        'GET',
        'PUT',
        'GET',
      ]);
    });
  }

  test('PUT 未落库时回读保留草稿，由用户再次保存并保留最新其他字段', () async {
    var failWrite = true;
    create((request) async {
      if (request.method == 'PUT' && failWrite) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        );
      }
      return normal(request);
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '我的草稿');
    expect(await controller.save(), isFalse);
    stored['location'] = '北京';
    expect(await controller.retryReadback(), isFalse);
    expect(controller.error, isA<NodeLocProfileReadbackMismatchException>());
    expect(controller.readbackPending, isFalse);
    expect(controller.writeUncertain, isFalse);
    expect(controller.dirty, isTrue);
    expect(controller.value(NodeLocProfileField.name), '我的草稿');
    expect(controller.value(NodeLocProfileField.location), '北京');
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    failWrite = false;
    expect(await controller.save(), isTrue);
    expect(stored['name'], '我的草稿');
    expect(stored['location'], '北京');
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(2));
  });

  test('结果不确定后回读失败或缺失字段继续锁定，切换身份清除待核对数据', () async {
    var failRead = false;
    create((request) async {
      if (request.method == 'PUT' || failRead) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return normal(request);
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '草稿');
    await controller.save();
    failRead = true;
    expect(await controller.retryReadback(), isFalse);
    expect(controller.readbackPending, isTrue);
    failRead = false;
    stored.remove('website');
    expect(await controller.retryReadback(), isFalse);
    expect(controller.readbackPending, isTrue);
    stored['website'] = null;
    expect(await controller.retryReadback(), isFalse);
    expect(controller.readbackPending, isTrue);
    expect(controller.writeUncertain, isTrue);
    expect(await controller.save(), isFalse);
    final requestCount = adapter.requests.length;
    session.setAnonymous();
    expect(controller.writeUncertain, isFalse);
    expect(controller.readbackPending, isFalse);
    expect(controller.dirty, isFalse);
    expect(controller.profile, isNull);
    expect(await controller.retryReadback(), isFalse);
    expect(adapter.requests, hasLength(requestCount));
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  test('保存前 GET 传输失败仍可重试保存，不误判为写入结果不确定', () async {
    var failRead = false;
    create((request) async {
      if (failRead) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        );
      }
      return normal(request);
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '草稿');
    failRead = true;
    expect(await controller.save(), isFalse);
    expect(controller.readbackPending, isFalse);
    expect(controller.writeUncertain, isFalse);
    expect(controller.dirty, isTrue);
    expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
    failRead = false;
    expect(await controller.save(), isTrue);
  });

  test('回读核对全部四字段，其他字段变化时不能仅凭名称一致报告成功', () async {
    create((request) async {
      final response = await normal(request);
      if (request.method == 'PUT') {
        stored['location'] = '其他设备更新';
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return response;
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    expect(await controller.save(), isFalse);
    expect(await controller.retryReadback(), isFalse);
    expect(controller.error, isA<NodeLocProfileReadbackMismatchException>());
    expect(controller.value(NodeLocProfileField.name), '新名称');
    expect(controller.value(NodeLocProfileField.location), '其他设备更新');
    expect(controller.dirty, isFalse);
    expect(await controller.save(), isFalse);
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  test('PUT 成功状态但响应格式无效时只回读确认', () async {
    create((request) async {
      if (request.method == 'PUT') {
        await normal(request);
        return ResponseBody.fromString('invalid-json', 200);
      }
      return normal(request);
    });
    await controller.load();
    controller.setValue(NodeLocProfileField.name, '新名称');
    expect(await controller.save(), isFalse);
    expect(controller.readbackPending, isTrue);
    expect(await controller.save(), isFalse);
    expect(await controller.retryReadback(), isTrue);
    expect(controller.profile!.value(NodeLocProfileField.name), '新名称');
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
  });

  test('无改动和恢复原值不写入；本地校验保留输入且不请求', () async {
    create(normal);
    await controller.load();
    expect(await controller.save(), isFalse);
    controller.setValue(NodeLocProfileField.name, '临时');
    controller.setValue(NodeLocProfileField.name, 'Alice');
    expect(controller.dirty, isFalse);
    controller.setValue(NodeLocProfileField.website, 'ftp://example.com');
    expect(await controller.save(), isFalse);
    expect(
      controller.fieldErrors[NodeLocProfileField.website],
      NodeLocProfileValidation.invalidUrl,
    );
    expect(controller.value(NodeLocProfileField.website), 'ftp://example.com');
    controller.setValue(
      NodeLocProfileField.website,
      'https://example.com/${List.filled(100, '中').join()}',
    );
    expect(await controller.save(), isFalse);
    expect(
      controller.fieldErrors[NodeLocProfileField.website],
      NodeLocProfileValidation.tooLong,
    );
    expect(adapter.requests, hasLength(1));
  });

  for (final status in [401, 403, 429]) {
    test('HTTP $status 不自动重试或丢弃草稿', () async {
      create(
        (request) async => request.method == 'PUT'
            ? ResponseBody.fromString(
                jsonEncode({
                  'error': {'code': 'denied'},
                }),
                status,
                headers: {
                  'retry-after': ['60'],
                },
              )
            : normal(request),
      );
      await controller.load();
      controller.setValue(NodeLocProfileField.name, '新名称');
      expect(await controller.save(), isFalse);
      expect(controller.dirty, isTrue);
      expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
      if (status == 429) {
        expect(controller.canRetry, isFalse);
        expect(await controller.save(), isFalse);
        expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
      }
    });
  }

  for (final delayedRequest in [1, 2, 3, 4]) {
    test('账号在请求 $delayedRequest 期间切换后丢弃旧结果和草稿', () async {
      final gate = Completer<ResponseBody>();
      final reached = Completer<void>();
      create((request) async {
        if (adapter.requests.length == delayedRequest) {
          reached.complete();
          return gate.future;
        }
        return normal(request);
      });
      Future<bool> pending;
      if (delayedRequest == 1) {
        pending = controller.load();
      } else {
        await controller.load();
        controller.setValue(NodeLocProfileField.name, '旧账号草稿');
        pending = controller.save();
      }
      await reached.future;
      session.setAccount(userId: 43, bearerToken: 'another-token');
      gate.complete(meReply({'user': stored}));
      expect(await pending, isFalse);
      expect(controller.profile, isNull);
      expect(controller.dirty, isFalse);
      expect(controller.invalidated, isTrue);
      expect(adapter.requests, hasLength(delayedRequest));
      expect(await controller.load(), isFalse);
    });
  }

  test('匿名身份不请求个人资料', () async {
    session.setAnonymous();
    create(normal);
    expect(await controller.load(), isFalse);
    expect(await controller.save(), isFalse);
    expect(adapter.requests, isEmpty);
  });

  test('响应用户不符时不能进入编辑状态', () async {
    stored['id'] = 43;
    create(normal);
    expect(await controller.load(), isFalse);
    expect(controller.profile, isNull);
  });
}
