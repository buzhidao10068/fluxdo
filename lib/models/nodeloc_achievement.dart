/// NodeLoc 成就对象。字段按服务端返回的可选数据解析，未知字段会被忽略。
final class NodeLocAchievement {
  const NodeLocAchievement({
    this.key,
    required this.name,
    this.description,
    this.level,
    this.unlocked,
    this.pinned,
    this.icon,
    this.color,
    this.current,
    this.target,
  });

  final String? key;
  final String name;
  final String? description;
  final String? level;
  final bool? unlocked;
  final bool? pinned;
  final String? icon;
  final String? color;
  final num? current;
  final num? target;

  NodeLocAchievement copyWith({bool? pinned}) => NodeLocAchievement(
    key: key,
    name: name,
    description: description,
    level: level,
    unlocked: unlocked,
    pinned: pinned ?? this.pinned,
    icon: icon,
    color: color,
    current: current,
    target: target,
  );

  factory NodeLocAchievement.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 成就对象格式无效');
    }
    String? text(Object? raw) =>
        raw is String && raw.trim().isNotEmpty ? raw.trim() : null;
    String? level(Object? raw) {
      if (raw is String) return text(raw);
      if (raw is num) return raw.toString();
      return null;
    }

    bool? flag(Object? raw) => raw is bool ? raw : null;
    final key = text(value['key'] ?? value['slug'] ?? value['id']);
    final name =
        text(value['name']) ??
        text(value['title']) ??
        text(value['text']) ??
        key;
    if (name == null) throw const FormatException('NodeLoc 成就缺少名称');
    return NodeLocAchievement(
      key: key,
      name: name,
      description: text(value['description']) ?? text(value['note']),
      level:
          text(value['tier_name']) ??
          level(value['level'] ?? value['tier'] ?? value['rank']),
      unlocked: flag(
        value['unlocked'] ?? value['earned'] ?? value['completed'],
      ),
      pinned: flag(value['pinned'] ?? value['shown'] ?? value['in_showcase']),
      icon: text(value['icon_url']) ?? text(value['icon']),
      color: text(value['color']),
      current: value['current'] is num ? value['current'] as num : null,
      target: value['target'] is num ? value['target'] as num : null,
    );
  }
}

List<NodeLocAchievement> parseNodeLocAchievements(Object? value) {
  if (value is! List) return const [];
  final result = <NodeLocAchievement>[];
  for (final item in value) {
    if (item is! Map<String, dynamic>) continue;
    try {
      result.add(NodeLocAchievement.fromJson(item));
    } on FormatException {
      // 单个未知或不完整的对象不应阻止其余成就展示。
    }
  }
  return List.unmodifiable(result);
}

final class NodeLocAchievements {
  const NodeLocAchievements({
    this.achievements = const [],
    this.showcase = const [],
    this.maxShowcase,
    this.unlockedCount,
    this.total,
    this.reputation,
    this.energyEarned,
    this.reputationEarned,
  });

  final List<NodeLocAchievement> achievements;
  final List<NodeLocAchievement> showcase;
  final int? maxShowcase;
  final int? unlockedCount;
  final int? total;
  final num? reputation;
  final num? energyEarned;
  final num? reputationEarned;

  factory NodeLocAchievements.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 成就响应格式无效');
    }
    int? count(Object? raw) => raw is int && raw >= 0 ? raw : null;
    num? number(Object? raw) => raw is num ? raw : null;
    final rawShowcase = value['showcase'];
    final showcase = parseNodeLocAchievements(rawShowcase);
    // 本人接口返回成就 key；公开用户接口则直接返回展示成就对象。
    final showcasedKeys = rawShowcase is List
        ? rawShowcase.whereType<String>().toSet()
        : const <String>{};
    final achievements = parseNodeLocAchievements(value['achievements'])
        .map(
          (achievement) => showcasedKeys.isEmpty && rawShowcase is! List
              ? achievement
              : achievement.copyWith(
                  pinned:
                      achievement.key != null &&
                      showcasedKeys.contains(achievement.key),
                ),
        )
        .toList(growable: false);
    return NodeLocAchievements(
      achievements: achievements,
      showcase: showcase.isNotEmpty
          ? showcase
          : List.unmodifiable(
              achievements.where(
                (achievement) =>
                    achievement.key != null &&
                    showcasedKeys.contains(achievement.key),
              ),
            ),
      maxShowcase: count(value['max_showcase']),
      unlockedCount: count(value['unlocked_count']),
      total: count(value['total']),
      reputation: number(value['reputation']),
      energyEarned: number(value['energy_earned']),
      reputationEarned: number(value['reputation_earned']),
    );
  }
}

final class NodeLocUserAchievements {
  const NodeLocUserAchievements({
    this.showcase = const [],
    this.achievements = const [],
    this.reputation,
  });

  final List<NodeLocAchievement> showcase;
  final List<NodeLocAchievement> achievements;
  final num? reputation;

  factory NodeLocUserAchievements.fromJson(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 用户成就响应格式无效');
    }
    return NodeLocUserAchievements(
      showcase: parseNodeLocAchievements(value['showcase']),
      achievements: parseNodeLocAchievements(value['achievements']),
      reputation: value['reputation'] is num
          ? value['reputation'] as num
          : null,
    );
  }
}
