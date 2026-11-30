import 'dart:async';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'nodeloc_session.dart';

/// NodeLoc 媒体只使用独立 Dio，不带社区 Bearer、Cookie 或重定向。
final class NodeLocImages {
  NodeLocImages(this._session, {HttpClientAdapter? adapter})
    : _dio = Dio(
        BaseOptions(
          followRedirects: false,
          responseType: ResponseType.bytes,
          validateStatus: (status) => status != null,
          headers: const {Headers.acceptHeader: 'image/*'},
        ),
      ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final NodeLocSession _session;
  final Dio _dio;

  NodeLocImageProvider provider(
    String reference, {
    NodeLocSessionScope? scope,
    double scale = 1,
  }) => NodeLocImageProvider._(
    this,
    _session,
    _session.site.resolveResource(reference),
    scope ?? _session.scope,
    scale,
  );

  Future<Uint8List> loadBytes(
    String reference, {
    NodeLocSessionScope? scope,
  }) async {
    final captured = scope ?? _session.scope;
    return _session.runScoped(captured, () async {
      final uri = _session.site.resolveResource(reference);
      final response = await _dio.getUri<List<int>>(uri);
      _session.requireCurrent(captured);
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) {
        throw DioException.badResponse(
          statusCode: status,
          requestOptions: response.requestOptions,
          response: response,
        );
      }
      return Uint8List.fromList(response.data ?? const <int>[]);
    });
  }

  void close({bool force = false}) => _dio.close(force: force);
}

/// Flutter 图片键包含不可变会话范围，因此不同身份不会共享受限图片。
@immutable
final class NodeLocImageKey {
  const NodeLocImageKey(this.uri, this.scope, this.scale);

  final Uri uri;
  final NodeLocSessionScope scope;
  final double scale;

  @override
  bool operator ==(Object other) =>
      other is NodeLocImageKey &&
      other.uri == uri &&
      identical(other.scope, scope) &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(uri, identityHashCode(scope), scale);
}

final class NodeLocImageProvider extends ImageProvider<NodeLocImageKey> {
  const NodeLocImageProvider._(
    this._images,
    this._session,
    this._uri,
    this._scope,
    this.scale,
  );

  final NodeLocImages _images;
  final NodeLocSession _session;
  final Uri _uri;
  final NodeLocSessionScope _scope;
  final double scale;

  @override
  Future<NodeLocImageKey> obtainKey(ImageConfiguration configuration) {
    _session.requireCurrent(_scope);
    return SynchronousFuture(NodeLocImageKey(_uri, _scope, scale));
  }

  @override
  ImageStreamCompleter loadImage(
    NodeLocImageKey key,
    ImageDecoderCallback decode,
  ) {
    final codec = _images
        .loadBytes(key.uri.toString(), scope: key.scope)
        .then((bytes) async {
          _session.requireCurrent(key.scope);
          final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
          if (!_session.isCurrent(key.scope)) {
            buffer.dispose();
            throw const NodeLocStaleSessionException();
          }
          final decoded = await decode(buffer);
          if (!_session.isCurrent(key.scope)) {
            decoded.dispose();
            throw const NodeLocStaleSessionException();
          }
          return _ScopedCodec(decoded, _session, key.scope);
        })
        .onError<Object>((error, stack) {
          scheduleMicrotask(
            () => PaintingBinding.instance.imageCache.evict(key),
          );
          _session.requireCurrent(key.scope);
          Error.throwWithStackTrace(error, stack);
        });

    return _ScopedImageStreamCompleter(
      session: _session,
      key: key,
      codec: codec,
      scale: key.scale,
      debugLabel: 'NodeLocImageProvider(${key.uri})',
      informationCollector: () => [DiagnosticsProperty<Uri>('URL', key.uri)],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NodeLocImageProvider &&
      identical(other._images, _images) &&
      other._uri == _uri &&
      identical(other._scope, _scope) &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(
    identityHashCode(_images),
    _uri,
    identityHashCode(_scope),
    scale,
  );
}

/// 动画帧可能在解码后的下一帧才发布，已缓存的帧也可能在订阅时同步发布。
final class _ScopedImageStreamCompleter extends MultiFrameImageStreamCompleter {
  _ScopedImageStreamCompleter({
    required this._session,
    required this._key,
    required super.codec,
    required super.scale,
    super.debugLabel,
    super.informationCollector,
  });

  final NodeLocSession _session;
  final NodeLocImageKey _key;

  @override
  void setImage(ImageInfo image) {
    if (!_session.isCurrent(_key.scope)) {
      image.dispose();
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(_key));
      return;
    }
    super.setImage(image);
  }

  @override
  void addListener(ImageStreamListener listener) =>
      super.addListener(_ScopedImageListener(_session, _key.scope, listener));

  @override
  void removeListener(ImageStreamListener listener) => super.removeListener(
    _ScopedImageListener(_session, _key.scope, listener),
  );
}

/// 检查同步缓存命中和每个回调，防止多监听器通知期间发生身份切换。
final class _ScopedImageListener extends ImageStreamListener {
  _ScopedImageListener(
    NodeLocSession session,
    NodeLocSessionScope scope,
    this.original,
  ) : super(
        (image, synchronous) {
          if (session.isCurrent(scope)) {
            original.onImage(image, synchronous);
          } else {
            image.dispose();
          }
        },
        onError: switch (original.onError) {
          final handler? => (error, stack) => handler(
            session.isCurrent(scope)
                ? error
                : const NodeLocStaleSessionException(),
            stack,
          ),
          null => null,
        },
        reportErrors: original.reportErrors,
      );

  final ImageStreamListener original;

  @override
  bool operator ==(Object other) =>
      other is _ScopedImageListener && other.original == original;

  @override
  int get hashCode => original.hashCode;
}

/// 防止会话在图片解码期间切换后，解码器再发布旧图片帧。
final class _ScopedCodec implements ui.Codec {
  _ScopedCodec(this._codec, this._session, this._scope);

  final ui.Codec _codec;
  final NodeLocSession _session;
  final NodeLocSessionScope _scope;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    _session.requireCurrent(_scope);
    final frame = await _codec.getNextFrame();
    if (!_session.isCurrent(_scope)) {
      frame.image.dispose();
      throw const NodeLocStaleSessionException();
    }
    return frame;
  }

  @override
  void dispose() => _codec.dispose();
}
