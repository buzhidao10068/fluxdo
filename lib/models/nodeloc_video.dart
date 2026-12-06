/// 上传视频详情。未就绪状态保留服务端原值，不推断为可播放。
final class NodeLocVideo {
  const NodeLocVideo({
    required this.sha1,
    required this.status,
    this.width,
    this.height,
    this.duration,
    this.hlsUrl,
    this.posterUrl,
    this.hlsFallbackUrl,
  });

  final String sha1;
  final String status;
  final int? width;
  final int? height;
  final num? duration;
  final String? hlsUrl;
  final String? posterUrl;
  final String? hlsFallbackUrl;

  bool get isReady => status == 'ready';

  static bool isValidSha1(String value) =>
      RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(value);

  factory NodeLocVideo.fromJson(Object? response) {
    if (response is! Map<String, dynamic> ||
        response['video'] is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 视频详情响应格式无效');
    }
    final json = response['video'] as Map<String, dynamic>;
    final sha1 = json['sha1'];
    final status = json['status'];
    if (sha1 is! String ||
        !isValidSha1(sha1) ||
        status is! String ||
        status.trim().isEmpty) {
      throw const FormatException('NodeLoc 视频缺少有效的标识或状态');
    }
    int? dimension(Object? value) => value is int && value > 0 ? value : null;
    String? reference(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final duration = json['duration'];
    return NodeLocVideo(
      sha1: sha1,
      status: status,
      width: dimension(json['width']),
      height: dimension(json['height']),
      duration: duration is num && duration.isFinite && duration >= 0
          ? duration
          : null,
      hlsUrl: reference(json['hls_url']),
      posterUrl: reference(json['poster_url']),
      hlsFallbackUrl: reference(json['hls_fallback_url']),
    );
  }
}
