import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_account_cache.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_images.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/storage/app_database.dart';
import 'package:hive_ce/hive.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    await requestStream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

class _AnimatedCodec implements ui.Codec {
  final nextFrame = Completer<ui.FrameInfo>();

  @override
  int get frameCount => 2;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() => nextFrame.future;

  @override
  void dispose() {}
}

class _Frame implements ui.FrameInfo {
  _Frame(this.image);

  @override
  final ui.Image image;

  @override
  Duration get duration => const Duration(milliseconds: 100);
}

final _site = NodeLocSiteConfig(
  siteOrigin: 'https://community.example',
  apiOrigin: 'https://api.community.example:8443',
);

const _imageUrl = '/uploads/example.png';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII=',
);
const _aliceToken = 'mock.reader.101';
const _bobToken = 'mock.reader.202';
final _stale = throwsA(isA<NodeLocStaleSessionException>());

void _alice(NodeLocSession session) =>
    session.setAccount(userId: 101, bearerToken: _aliceToken);

void _bob(NodeLocSession session) =>
    session.setAccount(userId: 202, bearerToken: _bobToken);

Object? _header(RequestOptions request, String name) => request.headers.entries
    .where((entry) => entry.key.toLowerCase() == name)
    .firstOrNull
    ?.value;

NodeLocApiTransport _api(NodeLocSession session, _Adapter adapter) =>
    NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('站点资源和 API 使用各自的 origin，绝对外链及第三方地址不改写', () {
    expect(
      NodeLocSiteConfig.production.apiBaseUri,
      Uri.parse('https://www.nodeloc.com/api/v1/'),
    );
    expect(
      _site.resolveEndpoint('/topics'),
      _site.apiBaseUri.resolve('topics'),
    );
    for (final resource in [_imageUrl, _imageUrl.substring(1)]) {
      expect(
        _site.resolveResource(resource),
        Uri.parse('https://community.example$_imageUrl'),
      );
    }
    expect(
      _site.resolveResource('//cdn.example/p.png'),
      Uri.parse('https://cdn.example/p.png'),
    );
    for (final link in [
      'https://external.example/notes?i=1#part',
      'https://api.notion.com/v1/pages',
      'https://cdk.linux.do/dashboard',
    ]) {
      expect(_site.resolveResource(link), Uri.parse(link));
    }
  });

  test('JSON、multipart 仅向配置的 API origin 发送当前账号的 Bearer', () async {
    final session = NodeLocSession(_site);
    final adapter = _Adapter((_) => ResponseBody.fromString('{}', 200));
    final api = _api(session, adapter);
    addTearDown(session.dispose);
    addTearDown(api.close);

    await api.requestJson('GET', '/topics');
    _alice(session);
    await api.requestJson('GET', '/topics', headers: {'X-Request-Id': 'test'});
    _bob(session);
    await api.uploadMultipart(
      'POST',
      '/uploads',
      formData: FormData.fromMap({'kind': 'attachment'}),
    );
    session.setAnonymous();
    await api.requestJson('GET', '/topics');

    expect(adapter.requests.map((r) => _header(r, 'authorization')), [
      null,
      'Bearer $_aliceToken',
      'Bearer $_bobToken',
      null,
    ]);
    expect(_header(adapter.requests[1], 'x-request-id'), 'test');
    for (final request in adapter.requests) {
      expect(request.uri.origin, _site.apiOrigin.origin);
      expect(request.uri.path, startsWith('/api/v1/'));
      expect(_header(request, 'cookie'), isNull);
      expect(request.followRedirects, isFalse);
    }
  });

  test('拒绝外部 API 地址和调用方凭据，API 重定向不产生后续请求', () async {
    final session = NodeLocSession(_site);
    final adapter = _Adapter(
      (_) => ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://external.example/target'],
        },
      ),
    );
    final api = _api(session, adapter);
    addTearDown(session.dispose);
    addTearDown(api.close);
    _alice(session);

    for (final endpoint in [
      'https://external.example/api/v1/topics',
      'https://api.community.example/api/v1/topics',
      '//api.notion.com/v1/pages',
      '//cdk.linux.do/dashboard',
      '/../../uploads/example.png',
    ]) {
      await expectLater(api.requestJson('GET', endpoint), throwsArgumentError);
    }
    for (final name in ['aUtHoRiZaTiOn', 'COOKIE', 'Host']) {
      await expectLater(
        api.requestJson('GET', 'topics', headers: {name: 'fake-other-value'}),
        throwsArgumentError,
      );
    }
    expect(adapter.requests, isEmpty);
    await expectLater(
      api.requestJson('GET', '/topics'),
      throwsA(
        isA<NodeLocApiException>().having((e) => e.statusCode, 'HTTP', 302),
      ),
    );
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.followRedirects, isFalse);
  });

  test('不允许通过明文 API 发送社区令牌', () async {
    final session = NodeLocSession(
      NodeLocSiteConfig(siteOrigin: 'http://community.example'),
    );
    final adapter = _Adapter((_) => ResponseBody.fromString('{}', 200));
    final api = _api(session, adapter);
    addTearDown(session.dispose);
    addTearDown(api.close);
    await api.requestJson('GET', '/topics');
    expect(_header(adapter.requests.single, 'authorization'), isNull);
    expect(() => _alice(session), throwsStateError);
    expect(session.scope.userId, isNull);
    expect(adapter.requests, hasLength(1));
  });

  test('身份监听可刷新已展示的数据，其他会话的范围不能复用', () {
    final session = NodeLocSession(_site);
    final other = NodeLocSession(_site);
    addTearDown(session.dispose);
    addTearDown(other.dispose);
    final scopes = [session.scope];
    session.addListener(() => scopes.add(session.scope));

    _alice(session);
    _bob(session);
    session.setAnonymous();
    _alice(session);
    _alice(other);

    expect(scopes.map((scope) => scope.userId), [null, 101, 202, null, 101]);
    expect(scopes.toSet(), hasLength(5));
    expect(scopes[1].cacheNamespace, scopes[4].cacheNamespace);
    expect(scopes[0].cacheNamespace, scopes[3].cacheNamespace);
    expect(session.isCurrent(other.scope), isFalse);
    expect(() => session.requireCurrent(other.scope), _stale);
    expect(session.isCurrent(scopes.last), isTrue);
  });

  test('切回同一账号也拒绝晚到的 API 成功及错误响应', () async {
    final session = NodeLocSession(_site);
    final arrived = Completer<void>();
    final success = Completer<ResponseBody>();
    final error = Completer<ResponseBody>();
    var pending = 0;
    final adapter = _Adapter((r) {
      if (++pending == 2) arrived.complete();
      return r.uri.path.endsWith('/me') ? success.future : error.future;
    });
    final api = _api(session, adapter);
    addTearDown(session.dispose);
    addTearDown(api.close);

    _alice(session);
    final original = session.scope;
    final oldSuccess = expectLater(api.requestJson('GET', '/me'), _stale);
    final oldError = expectLater(
      api.requestJson('GET', '/notifications'),
      _stale,
    );
    await arrived.future;
    _bob(session);
    session.setAnonymous();
    _alice(session);
    success.complete(ResponseBody.fromString('{"private":"alice"}', 200));
    error.complete(
      ResponseBody.fromString('{"error":{"message":"alice"}}', 403),
    );

    await Future.wait([oldSuccess, oldError]);
    await expectLater(api.requestJson('GET', '/me', scope: original), _stale);
    expect(adapter.requests, hasLength(2));
  });

  test('匿名与两个账号的数据在 Hive 重开后仍隔离', () async {
    final directory = await Directory.systemTemp.createTemp('nodeloc-cache-');
    addTearDown(() async {
      await Hive.close();
      await AppDatabase.debugReset();
      await directory.delete(recursive: true);
    });
    Hive.init(directory.path);
    AppDatabase.debugMarkInitialized();

    final first = NodeLocSession(_site);
    addTearDown(first.dispose);
    final cache = NodeLocAccountCache(first);
    const data = {
      'profile': {'username': 'reader'},
      'permissions': {'post': true},
      'notifications': [1],
      'bookmarks': [2],
      'history': [3],
      'search:suggestions': ['restricted'],
    };
    await cache.write('reader-state', {'public': true});
    _alice(first);
    expect(await cache.read('reader-state'), isNull);
    await cache.write('reader-state', data);
    _bob(first);
    expect(await cache.read('reader-state'), isNull);
    await cache.write('reader-state', {
      'bookmarks': [9],
    });

    await Hive.close();
    await AppDatabase.debugReset();
    Hive.init(directory.path);
    AppDatabase.debugMarkInitialized();
    final second = NodeLocSession(_site);
    addTearDown(second.dispose);
    final reopened = NodeLocAccountCache(second);
    expect(await reopened.read('reader-state'), {'public': true});
    _bob(second);
    expect(await reopened.read('reader-state'), {
      'bookmarks': [9],
    });
    second.setAccount(userId: 101, bearerToken: 'renewed.reader.101');
    expect(await reopened.read('reader-state'), data);

    final other = NodeLocSession(
      NodeLocSiteConfig(
        siteOrigin: 'https://other.example',
        apiOrigin: _site.apiOrigin.origin,
      ),
    );
    addTearDown(other.dispose);
    _alice(other);
    expect(await NodeLocAccountCache(other).read('reader-state'), isNull);
  });

  test('切换身份后丢弃尚在打开 Hive 的旧读取和写入', () async {
    final directory = await Directory.systemTemp.createTemp('nodeloc-cache-');
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });
    final session = NodeLocSession(_site);
    addTearDown(session.dispose);
    _alice(session);
    final box = await Hive.openBox<Map>('reader_cache', path: directory.path);
    final opened = Completer<Box<Map>>();
    var hold = false;
    final cache = NodeLocAccountCache(
      session,
      openBox: (_) => hold ? opened.future : Future.value(box),
    );
    await cache.write('private', '原来的结果');
    hold = true;
    final read = expectLater(cache.read('private'), _stale);
    final write = expectLater(cache.write('private', '迟到的结果'), _stale);
    _bob(session);
    _alice(session);
    opened.complete(box);
    await Future.wait([read, write]);
    expect(await cache.read('private'), '原来的结果');
  });

  test('退出清理等待旧缓存操作完成，拒绝清理后排队的旧写入', () async {
    final directory = await Directory.systemTemp.createTemp('nodeloc-clear-');
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });
    final session = NodeLocSession(_site);
    addTearDown(session.dispose);
    _alice(session);
    final scope = session.scope;
    final box = await Hive.openBox<Map>('clear_cache', path: directory.path);
    final opened = Completer<Box<Map>>();
    final opening = Completer<void>();
    var hold = false;
    final cache = NodeLocAccountCache(
      session,
      openBox: (_) {
        if (!hold) return Future.value(box);
        if (!opening.isCompleted) opening.complete();
        return opened.future;
      },
    );
    await cache.write('private', '旧账号缓存');
    hold = true;
    final write = expectLater(cache.write('private', '迟到写入'), _stale);
    await opening.future;
    session.setAnonymous();
    final clear = cache.clearScope(scope);
    final stale = expectLater(
      cache.write('private', '不能写回', scope: scope),
      _stale,
    );
    opened.complete(box);
    await Future.wait([write, clear, stale]);
    expect(box.isEmpty, isTrue);
  });

  test('图片按会话生成内存键，媒体和外部请求从不带社区凭据', () async {
    final session = NodeLocSession(_site);
    final adapter = _Adapter(
      (_) => ResponseBody.fromBytes(
        _png,
        200,
        headers: {
          'content-type': ['image/png'],
        },
      ),
    );
    final images = NodeLocImages(session, adapter: adapter);
    addTearDown(session.dispose);
    addTearDown(images.close);

    final keys = <Object>{};
    for (final change in [
      _alice,
      _bob,
      (NodeLocSession s) => s.setAnonymous(),
      _alice,
    ]) {
      change(session);
      final key = await images
          .provider(_imageUrl)
          .obtainKey(ImageConfiguration.empty);
      expect(keys.add(key), isTrue);
      expect(
        await images.provider(_imageUrl).obtainKey(ImageConfiguration.empty),
        key,
      );
      expect(await images.loadBytes(_imageUrl), _png);
    }
    for (final url in [
      'https://external.example/p.png',
      'https://api.notion.com/v1/p.png',
      'https://cdk.linux.do/dashboard/p.png',
    ]) {
      expect(await images.loadBytes(url), _png);
      expect(adapter.requests.last.uri, Uri.parse(url));
    }
    expect(adapter.requests.first.uri, _site.resolveResource(_imageUrl));
    for (final request in adapter.requests) {
      expect(_header(request, 'authorization'), isNull);
      expect(_header(request, 'cookie'), isNull);
      expect(request.followRedirects, isFalse);
    }
  });

  test('切换账号后拒绝原请求迟到的图片，原 provider 也不能重用', () async {
    final session = NodeLocSession(_site);
    final arrived = Completer<void>();
    final reply = Completer<ResponseBody>();
    final adapter = _Adapter((_) {
      arrived.complete();
      return reply.future;
    });
    final images = NodeLocImages(session, adapter: adapter);
    addTearDown(session.dispose);
    addTearDown(images.close);

    _alice(session);
    final previous = images.provider(_imageUrl);
    final result = expectLater(images.loadBytes(_imageUrl), _stale);
    await arrived.future;
    _bob(session);
    reply.complete(ResponseBody.fromBytes([1, 2, 3], 200));
    await result;
    await expectLater(
      Future.sync(() => previous.obtainKey(ImageConfiguration.empty)),
      _stale,
    );
    expect(adapter.requests, hasLength(1));
  });

  test('切换账号后，已排队的动画帧不交付给监听器', () async {
    final session = NodeLocSession(_site);
    final images = NodeLocImages(
      session,
      adapter: _Adapter((_) => ResponseBody.fromBytes([1], 200)),
    );
    addTearDown(session.dispose);
    addTearDown(images.close);
    _alice(session);
    final codec = _AnimatedCodec();
    final decoded = Completer<void>();
    final provider = images.provider(_imageUrl);
    final key = await provider.obtainKey(ImageConfiguration.empty);
    var frames = 0;
    final listener = ImageStreamListener(
      (image, _) {
        frames++;
        image.dispose();
      },
      onError: (error, stack) {
        if (!decoded.isCompleted) decoded.completeError(error, stack);
      },
      reportErrors: false,
    );
    final completer = provider.loadImage(key, (buffer, {getTargetSize}) async {
      buffer.dispose();
      decoded.complete();
      return codec;
    });
    completer.addListener(listener);
    await decoded.future;
    final image = await createTestImage(cache: false);
    codec.nextFrame.complete(_Frame(image));
    await Future<void>.delayed(Duration.zero);
    expect(frames, isZero);
    expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));

    _bob(session);
    SchedulerBinding.instance.handleBeginFrame(Duration.zero);
    SchedulerBinding.instance.handleDrawFrame();

    expect(frames, isZero);
    completer.removeListener(listener);
  });

  test('切换账号后不向新监听器重放已缓存的图片帧', () async {
    final session = NodeLocSession(_site);
    final images = NodeLocImages(
      session,
      adapter: _Adapter((_) => ResponseBody.fromBytes(_png, 200)),
    );
    addTearDown(session.dispose);
    addTearDown(images.close);
    _alice(session);
    final seen = Completer<void>();
    final listener = ImageStreamListener((image, _) {
      image.dispose();
      seen.complete();
    }, onError: (error, stack) => seen.completeError(error, stack));
    final stream = images.provider(_imageUrl).resolve(ImageConfiguration.empty);
    stream.addListener(listener);
    await seen.future;
    var replayed = false;
    final lateListener = ImageStreamListener((image, _) {
      replayed = true;
      image.dispose();
    });
    _bob(session);
    stream.addListener(lateListener);
    expect(replayed, isFalse);
    stream.removeListener(lateListener);
    stream.removeListener(listener);
    PaintingBinding.instance.imageCache.clear();
  });

  test('媒体重定向不向目标发送后续请求', () async {
    final session = NodeLocSession(_site);
    final adapter = _Adapter(
      (_) => ResponseBody.fromBytes(
        [],
        302,
        headers: {
          'location': ['https://external.example/private.png'],
        },
      ),
    );
    final images = NodeLocImages(session, adapter: adapter);
    addTearDown(session.dispose);
    addTearDown(images.close);
    _alice(session);

    await expectLater(images.loadBytes(_imageUrl), throwsException);
    expect(adapter.requests, hasLength(1));
    expect(adapter.requests.single.followRedirects, isFalse);
    expect(_header(adapter.requests.single, 'authorization'), isNull);
  });
}
