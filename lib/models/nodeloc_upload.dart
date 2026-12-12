import '../services/nodeloc/nodeloc_site_config.dart';

/// NodeLoc 已保存的图片或附件；正文直接使用站点资源地址。
final class NodeLocUpload {
  const NodeLocUpload({
    required this.id,
    required this.url,
    required this.image,
    required this.filename,
    required this.size,
    this.width,
    this.height,
  });

  final int id;
  final Uri url;
  final bool image;
  final String filename;
  final int size;
  final int? width;
  final int? height;

  factory NodeLocUpload.fromJson(Object? json, NodeLocSiteConfig site) {
    final upload = json is Map<String, dynamic> ? json['upload'] : null;
    if (upload is! Map<String, dynamic> ||
        upload['id'] is! int ||
        (upload['id'] as int) <= 0 ||
        upload['image'] is! bool ||
        upload['filename'] is! String ||
        (upload['filename'] as String).trim().isEmpty ||
        upload['size'] is! int ||
        (upload['size'] as int) < 0 ||
        !_validDimension(upload['width']) ||
        !_validDimension(upload['height'])) {
      throw const FormatException('NodeLoc 上传响应无效');
    }
    final reference = upload['url'];
    final uri = reference is String ? Uri.tryParse(reference) : null;
    if (uri == null ||
        reference is! String ||
        !reference.startsWith('/') ||
        reference.startsWith('//') ||
        uri.hasScheme ||
        uri.hasAuthority ||
        uri.path == '/' ||
        RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(reference)) {
      throw const FormatException('NodeLoc 上传地址必须是站点相对路径');
    }
    final resolved = site.resolveResource(reference);
    if (resolved.origin != site.siteOrigin.origin) {
      throw const FormatException('NodeLoc 上传地址不在当前站点');
    }
    return NodeLocUpload(
      id: upload['id'] as int,
      url: resolved,
      image: upload['image'] as bool,
      filename: upload['filename'] as String,
      size: upload['size'] as int,
      width: upload['width'] as int?,
      height: upload['height'] as int?,
    );
  }

  static bool _validDimension(Object? value) =>
      value == null || (value is int && value > 0);

  /// 转义文件名，目标用尖括号包裹，保留 URL 中的括号。
  String get markdown {
    final label = StringBuffer();
    for (final rune in filename.replaceAll(RegExp(r'[\r\n]+'), ' ').runes) {
      final character = String.fromCharCode(rune);
      if (r'\[]`*_<>!'.contains(character)) label.write('\\');
      label.write(character);
    }
    return '${image ? '!' : ''}[$label](<$url>)';
  }
}
