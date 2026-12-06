import 'package:dio/dio.dart';

import '../../models/nodeloc_user_profile.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocUsersService {
  const NodeLocUsersService(this._transport);

  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  Future<NodeLocUserProfile> detail(
    String username, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}',
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserProfile.fromJson(response);
  }
}
