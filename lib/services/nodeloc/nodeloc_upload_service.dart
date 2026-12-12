import 'dart:async';

import 'package:dio/dio.dart';

import '../../models/nodeloc_upload.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocUploadService {
  const NodeLocUploadService(this._transport);

  static const maxFileBytes = 15 * 1024 * 1024;

  final NodeLocApiTransport _transport;

  /// 附件由服务端校验 uploads.attach，不从账号等级推断权限。
  /// 文件通过 clone 创建新表单，失败后可显式重试，但不会自动重放。
  Future<NodeLocUpload> upload({
    required MultipartFile file,
    bool attachment = false,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onSendProgress,
    NodeLocSessionScope? scope,
  }) async {
    final session = _transport.session;
    if (session == null) throw StateError('上传需要登录');
    final capturedScope = scope ?? session.scope;
    session.requireCurrent(capturedScope);
    if (capturedScope.userId == null) throw StateError('上传需要登录');
    if (file.length > maxFileBytes) {
      throw NodeLocUploadTooLargeException(file.length);
    }
    if (file.length <= 0 || file.filename?.trim().isNotEmpty != true) {
      throw ArgumentError('上传文件不能为空且必须提供文件名');
    }

    final connection = CancelToken();
    void changed() {
      if (!session.isCurrent(capturedScope)) connection.cancel();
    }

    session.addListener(changed);
    if (cancelToken != null) {
      // 请求结束后解除对内部令牌的引用，避免外部令牌长期持有上传状态。
      CancelToken? activeConnection = connection;
      unawaited(cancelToken.whenCancel.then((_) => activeConnection?.cancel()));
      if (cancelToken.isCancelled) connection.cancel();
      return _upload(
        file: file,
        attachment: attachment,
        session: session,
        scope: capturedScope,
        connection: connection,
        onSendProgress: onSendProgress,
      ).whenComplete(() {
        activeConnection = null;
        session.removeListener(changed);
      });
    }
    try {
      return await _upload(
        file: file,
        attachment: attachment,
        session: session,
        scope: capturedScope,
        connection: connection,
        onSendProgress: onSendProgress,
      );
    } finally {
      session.removeListener(changed);
    }
  }

  Future<NodeLocUpload> _upload({
    required MultipartFile file,
    required bool attachment,
    required NodeLocSession session,
    required NodeLocSessionScope scope,
    required CancelToken connection,
    required void Function(int sent, int total)? onSendProgress,
  }) => session.runScoped(scope, () async {
    final response = await _transport.uploadMultipart(
      'POST',
      'uploads',
      formData: FormData.fromMap({
        'file': file.clone(),
        if (attachment) 'kind': 'attachment',
      }),
      scope: scope,
      cancelToken: connection,
      onSendProgress: onSendProgress,
      expectedStatus: 201,
    );
    try {
      return NodeLocUpload.fromJson(response, _transport.site);
    } on FormatException catch (error) {
      throw NodeLocProtocolException(
        statusCode: 201,
        body: response.toString(),
        cause: error,
      );
    }
  });
}

final class NodeLocUploadTooLargeException implements Exception {
  const NodeLocUploadTooLargeException(this.size);

  final int size;
}
