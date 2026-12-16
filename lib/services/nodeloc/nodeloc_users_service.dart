import 'package:dio/dio.dart';

import '../../models/nodeloc_user_profile.dart';
import '../../models/nodeloc_user_records.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';

final class NodeLocUsersService {
  const NodeLocUsersService(this._transport);

  final NodeLocApiTransport _transport;
  NodeLocSession? get session => _transport.session;

  Future<NodeLocUserRecordsPage> records(
    String username,
    NodeLocUserRecordKind kind, {
    int? offset,
    String? cursor,
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    if (username.trim().isEmpty) {
      throw ArgumentError.value(username, 'username');
    }
    final query = switch (kind) {
      NodeLocUserRecordKind.activity ||
      NodeLocUserRecordKind.voted => <String, dynamic>{'offset': ?offset},
      NodeLocUserRecordKind.posts || NodeLocUserRecordKind.topics =>
        <String, dynamic>{'cursor': ?cursor, 'limit': 20},
    };
    final response = await _transport.requestJson(
      'GET',
      'users/${Uri.encodeComponent(username)}/${kind.name}',
      queryParameters: query,
      scope: scope,
      cancelToken: cancelToken,
    );
    return NodeLocUserRecordsPage.fromJson(response, kind);
  }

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
