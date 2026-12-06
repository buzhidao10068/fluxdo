import 'package:dio/dio.dart';

import '../../models/nodeloc_video.dart';
import 'nodeloc_api_transport.dart';
import 'nodeloc_session.dart';
import 'nodeloc_site_config.dart';

final class NodeLocVideosService {
  const NodeLocVideosService(this._transport);

  final NodeLocApiTransport _transport;

  NodeLocSession? get session => _transport.session;
  NodeLocSiteConfig get site => _transport.site;

  Uri endpoint(String sha1) {
    if (!NodeLocVideo.isValidSha1(sha1)) {
      throw ArgumentError.value(sha1, 'sha1');
    }
    return site.resolveEndpoint('videos/$sha1');
  }

  Future<NodeLocVideo> detail(
    String sha1, {
    NodeLocSessionScope? scope,
    CancelToken? cancelToken,
  }) async {
    endpoint(sha1);
    final response = await _transport.requestJson(
      'GET',
      'videos/$sha1',
      scope: scope,
      cancelToken: cancelToken,
    );
    final video = NodeLocVideo.fromJson(response);
    if (video.sha1 != sha1) {
      throw const FormatException('NodeLoc 视频详情与请求的标识不一致');
    }
    return video;
  }

  /// 仅使用响应提供的地址；相对回退地址属于网站，不属于 API origin。
  Uri? playbackUri(NodeLocVideo video) {
    if (!video.isReady) return null;
    for (final reference in [video.hlsUrl, video.hlsFallbackUrl]) {
      if (reference == null) continue;
      try {
        final uri = site.resolveResource(reference);
        if ((uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty) {
          return uri;
        }
      } on FormatException {
        continue;
      } on ArgumentError {
        continue;
      }
    }
    return null;
  }
}
