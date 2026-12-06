/// 用户资料和帖子作者共享的展示头衔，未知特效由界面静态回退。
final class NodeLocTitleStyle {
  const NodeLocTitleStyle({this.color, this.background, this.effect});

  final String? color;
  final String? background;
  final String? effect;

  static final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

  static NodeLocTitleStyle? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    String? color(Object? value) =>
        value is String && _hex.hasMatch(value) ? value : null;
    return NodeLocTitleStyle(
      color: color(json['color']),
      background: color(json['bg']),
      effect: json['effect'] is String ? json['effect'] as String : null,
    );
  }
}

final class NodeLocDisplayTitle {
  const NodeLocDisplayTitle({this.text, this.source, this.style});

  final String? text;
  final String? source;
  final NodeLocTitleStyle? style;

  bool visible({required bool tierDisplayed}) =>
      (text?.trim().isNotEmpty ?? false) &&
      !(source == 'tier' && tierDisplayed);
}
