import 'package:dio/dio.dart';

import '../../models/nodeloc_account_export.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

/// 已核实的创建接口。读取及下载契约确认前，不向页面开放创建入口。
final class NodeLocAccountExportService {
  NodeLocAccountExportService(this._transport) {
    if (_transport.session == null) throw ArgumentError('账号导出需要账号会话');
  }

  final NodeLocApiTransport _transport;
  NodeLocSession get session => _transport.session!;

  NodeLocSessionScope get scope => session.scope;

  Future<NodeLocAccountExport> read({
    required NodeLocSessionScope scope,
    CancelToken? cancelToken,
  }) async {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    final response = await _transport.requestJson(
      'GET',
      'me/export',
      scope: scope,
      cancelToken: cancelToken,
      expectedStatus: 200,
    );
    session.requireCurrent(scope);
    if (response is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 导出状态响应无效');
    }
    return NodeLocAccountExport.fromJson(response['export']);
  }

  Future<String> download({
    required NodeLocAccountExport export,
    required NodeLocSessionScope scope,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) {
    if (export.status != 'ready' || export.downloadUrl == null) {
      throw StateError('NodeLoc 导出任务尚未就绪');
    }
    final expiresAt = export.expiresAt;
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now())) {
      throw StateError('NodeLoc 导出文件已过期');
    }
    return _transport.downloadAccountExport(
      exportId: export.id,
      downloadUrl: export.downloadUrl!,
      scope: scope,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
  }

  // 保护跟随会话范围，页面或 service 重建不能再次提交同一请求。
  // 弱引用避免延长已退出账号的任务及响应的生命周期。
  static final _attempts = Expando<Future<NodeLocAccountExport>>();

  /// 同一会话只发送一次 POST，并向并发调用共享结果。
  ///
  /// 包括失败也保留原结果：超时、取消或损坏的成功响应都不能证明服务端
  /// 没有创建任务。后续必须通过 GET 核对才能设计安全的重新创建流程。
  /// 这不是跨登录或跨进程的去重保证，不能替代进入页面时的服务端回读。
  Future<NodeLocAccountExport> requestOnce({
    required NodeLocSessionScope scope,
  }) {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    final existing = _attempts[scope];
    if (existing != null) return existing;
    return _attempts[scope] = _create(scope);
  }

  Future<NodeLocAccountExport> _create(NodeLocSessionScope scope) async {
    final cancelToken = CancelToken();
    void changed() {
      if (!session.isCurrent(scope)) cancelToken.cancel();
    }

    session.addListener(changed);
    try {
      return await session.runScoped(scope, () async {
        final response = await _transport.requestJson(
          'POST',
          'me/export',
          scope: scope,
          cancelToken: cancelToken,
          body: const <String, dynamic>{},
          expectedStatus: 202,
        );
        if (response is! Map<String, dynamic>) {
          throw const FormatException('NodeLoc 创建导出响应无效');
        }
        return NodeLocAccountExport.fromJson(response['export']);
      });
    } finally {
      session.removeListener(changed);
    }
  }
}
