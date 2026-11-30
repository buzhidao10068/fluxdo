/// NodeLoc 网站资源和 API 各自使用的地址。构造时只接受 HTTP(S) origin。
final class NodeLocSiteConfig {
  NodeLocSiteConfig({required String siteOrigin, String? apiOrigin})
    : siteOrigin = _parseOrigin(siteOrigin, 'siteOrigin'),
      apiOrigin = _parseOrigin(apiOrigin ?? siteOrigin, 'apiOrigin');

  /// 兼容旧版 transport 接收的 API 基址；网站与 API 使用相同的 origin。
  factory NodeLocSiteConfig.fromApiBaseUrl(String apiBaseUrl) {
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null ||
        !_isHttpOrigin(uri) ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path != _apiPath && uri.path != '$_apiPath/')) {
      throw ArgumentError('apiBaseUrl 必须是 $_apiPath 的 HTTP(S) 基址');
    }
    return NodeLocSiteConfig(siteOrigin: uri.origin);
  }

  static final production = NodeLocSiteConfig(
    siteOrigin: 'https://www.nodeloc.com',
  );

  static const _apiPath = '/api/v1';
  static final _invalidSegment = RegExp(r'[/\\%\x00-\x1f\x7f]');

  final Uri siteOrigin;
  final Uri apiOrigin;

  Uri get apiBaseUri => apiOrigin.replace(path: '$_apiPath/');

  /// 正文、上传等相对地址以网站为基准；绝对地址保持原去向。
  Uri resolveResource(String reference) => siteOrigin.resolve(reference);

  /// 只接受相对 API 路径，查询参数由 transport 单独传入。
  Uri resolveEndpoint(String path) {
    final relative = path.startsWith('/') ? path.substring(1) : path;
    final endpoint = Uri.tryParse(relative);
    if (endpoint == null ||
        endpoint.hasScheme ||
        endpoint.hasAuthority ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        relative.startsWith('/') ||
        !_hasSafeSegments(relative)) {
      throw ArgumentError('path 必须是 API 相对路径，查询参数需单独传入');
    }
    final uri = apiBaseUri.resolveUri(endpoint);
    if (!isApiUri(uri)) {
      throw ArgumentError('path 必须位于 $_apiPath 下');
    }
    return uri;
  }

  /// 在请求即将发出时，用实际 URI 再校验一次目的地。
  bool isApiUri(Uri uri) =>
      uri.scheme == apiOrigin.scheme &&
      uri.host == apiOrigin.host &&
      uri.port == apiOrigin.port &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      uri.path.startsWith('$_apiPath/') &&
      _hasSafeSegments(uri.path);

  static Uri _parseOrigin(String value, String name) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !_isHttpOrigin(uri) ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw ArgumentError('$name 必须是 HTTP(S) origin');
    }
    return Uri.parse(uri.origin);
  }

  static bool _isHttpOrigin(Uri uri) =>
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      uri.port > 0 &&
      uri.port <= 65535;

  static bool _hasSafeSegments(String path) {
    // 在 Uri 规范化之前识别点路径和编码的分隔符。拒绝转义后的百分号，
    // 避免上游多次解码将一个路径段变为分隔符或点路径。
    try {
      return path.split('/').every((segment) {
        final decoded = Uri.decodeComponent(segment);
        return decoded != '.' &&
            decoded != '..' &&
            !_invalidSegment.hasMatch(decoded);
      });
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }
}
