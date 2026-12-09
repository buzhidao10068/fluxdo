import 'package:dio/dio.dart';

import '../../models/nodeloc_account_settings.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

typedef NodeLocAccountSnapshot = ({
  NodeLocAccountDetails account,
  NodeLocAccountSettings settings,
  NodeLocActivityStatus status,
  NodeLocAvatarPreferences avatar,
  List<NodeLocAccountSession> sessions,
  NodeLocTwoFactor twoFactor,
});

enum NodeLocVerificationMethod { password, code }

final class NodeLocAccountService {
  NodeLocAccountService(this.transport) {
    if (transport.session == null) throw ArgumentError('账号设置需要会话');
    scope = session.scope;
  }
  final NodeLocApiTransport transport;
  late final NodeLocSessionScope scope;
  NodeLocSession get session => transport.session!;

  Future<Object?> _request(
    String method,
    String path,
    CancelToken token, {
    Object? body,
    int status = 200,
  }) async {
    session.requireCurrent(scope);
    if (scope.userId == null) throw const NodeLocStaleSessionException();
    final result = await transport.requestJson(
      method,
      path,
      body: body,
      scope: scope,
      cancelToken: token,
      expectedStatus: status,
    );
    session.requireCurrent(scope);
    return result;
  }

  Future<NodeLocAccountSnapshot> read(CancelToken token) async {
    final results = await Future.wait([
      _request('GET', '/me/account', token),
      _request('GET', '/me/settings', token),
      _request('GET', '/me/status', token),
      _request('GET', '/me/sessions', token),
      _request('GET', '/me/two-factor', token),
    ]);
    final status = results[2];
    if (status is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 状态响应无效');
    }
    return (
      account: NodeLocAccountDetails.fromJson(results[0]),
      settings: NodeLocAccountSettings.fromJson(results[1]),
      status: NodeLocActivityStatus.fromJson(status),
      avatar: NodeLocAvatarPreferences.fromJson(status['me']),
      sessions: NodeLocAccountSession.parseList(results[3]),
      twoFactor: NodeLocTwoFactor.fromJson(results[4]),
    );
  }

  Future<void> setBoolean(
    NodeLocBooleanPreference field,
    bool value,
    CancelToken token,
  ) async {
    NodeLocAccountSettings.fromJson(
      await _request('PUT', '/me/settings', token, body: {field.key: value}),
    );
  }

  Future<void> setMessagePolicy(
    NodeLocMessagePolicy value,
    CancelToken token,
  ) async {
    NodeLocAccountSettings.fromJson(
      await _request(
        'PUT',
        '/me/settings',
        token,
        body: {'message_policy': value.name},
      ),
    );
  }

  Future<void> setNotification(
    NodeLocNotificationPreference field,
    bool value,
    CancelToken token,
  ) async {
    // notify 按键合并，只提交当前项，避免覆盖其他设备的新值。
    NodeLocAccountSettings.fromJson(
      await _request(
        'PUT',
        '/me/settings',
        token,
        body: {
          'notify': {field.key: value},
        },
      ),
    );
  }

  Future<void> setStatus(NodeLocActivityStatus value, CancelToken token) async {
    NodeLocActivityStatus.fromJson(
      await _request('PUT', '/me/status', token, body: value.toRequest()),
    );
  }

  Future<void> clearStatus(CancelToken token) async {
    await _request('DELETE', '/me/status', token, status: 204);
  }

  Future<void> revokeSession(
    NodeLocAccountSession value,
    CancelToken token,
  ) async {
    if (value.current) throw ArgumentError('当前会话应通过登出流程退出');
    await _request('DELETE', '/me/sessions/${value.id}', token, status: 204);
  }

  Future<void> revokeOtherSessions(CancelToken token) async {
    final result = await _request('DELETE', '/me/sessions', token);
    if (result is! Map<String, dynamic> ||
        result['revoked'] is! int ||
        (result['revoked'] as int) < 0) {
      throw const FormatException('NodeLoc 撤销会话响应无效');
    }
  }

  Future<void> reauthenticate(
    NodeLocVerificationMethod method,
    String value,
    CancelToken token,
  ) async {
    if (value.isEmpty) throw ArgumentError('重新验证凭据不能为空');
    parseNodeLocVerification(
      await _request('POST', '/me/reauth', token, body: {method.name: value}),
    );
  }

  Future<NodeLocTwoFactorEnrollment> startTwoFactor(CancelToken token) async =>
      NodeLocTwoFactorEnrollment.fromJson(
        await _request('POST', '/me/two-factor', token),
      );

  Future<List<String>> enableTwoFactor(String code, CancelToken token) async =>
      parseNodeLocBackupCodes(
        await _request('PUT', '/me/two-factor', token, body: {'code': code}),
      );

  Future<void> disableTwoFactor(String code, CancelToken token) async {
    await _request(
      'DELETE',
      '/me/two-factor',
      token,
      body: {'code': code},
      status: 204,
    );
  }

  Future<List<String>> regenerateCodes(String code, CancelToken token) async =>
      parseNodeLocBackupCodes(
        await _request(
          'POST',
          '/me/two-factor/backup-codes',
          token,
          body: {'code': code},
        ),
      );
}
