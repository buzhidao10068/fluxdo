import '../utils/time_utils.dart';
import 'nodeloc_display_title.dart';

/// 资料只记录服务端公开的字段；隐私省略不等于零值。
final class NodeLocUserProfile {
  const NodeLocUserProfile({
    required this.id,
    required this.username,
    this.name,
    this.avatarUrl,
    this.coverUrl,
    this.bioHtml,
    this.createdAt,
    this.role,
    this.trustLevel,
    this.tierName,
    this.title = const NodeLocDisplayTitle(),
    this.followerCount,
    this.followingCount,
    this.achievementCount,
    this.achievementsTotal,
    this.achievementsUnlocked,
    this.canMessage,
    this.viewerFollowing,
    this.viewerBlocked,
    this.showUpvotes,
    this.ownedNodes = const [],
    this.stats = const NodeLocUserStats(),
  });

  final int id;
  final String username;
  final String? name;
  final String? avatarUrl;
  final String? coverUrl;
  final String? bioHtml;
  final DateTime? createdAt;
  final String? role;
  final int? trustLevel;
  final String? tierName;
  final NodeLocDisplayTitle title;
  final int? followerCount;
  final int? followingCount;
  final int? achievementCount;
  final int? achievementsTotal;
  final int? achievementsUnlocked;
  final bool? canMessage;
  final bool? viewerFollowing;
  final bool? viewerBlocked;
  final bool? showUpvotes;
  final List<NodeLocOwnedNode> ownedNodes;
  final NodeLocUserStats stats;

  String get displayName => name ?? username;
  bool get hasTier => tierName != null || trustLevel != null;

  factory NodeLocUserProfile.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json['user'] is! Map<String, dynamic>) {
      throw const FormatException('NodeLoc 用户资料响应格式无效');
    }
    final user = json['user'] as Map<String, dynamic>;
    final id = user['id'];
    final username = _text(user['username']);
    if (id is! int || id <= 0 || username == null) {
      throw const FormatException('NodeLoc 用户资料缺少有效身份');
    }
    final nodes = <NodeLocOwnedNode>[];
    if (user['owned_nodes'] case final List rawNodes) {
      for (final raw in rawNodes) {
        if (raw is! Map<String, dynamic>) continue;
        final slug = _text(raw['slug']);
        final name = _text(raw['name']);
        if (slug != null && name != null) {
          nodes.add(NodeLocOwnedNode(slug: slug, name: name));
        }
      }
    }
    return NodeLocUserProfile(
      id: id,
      username: username,
      name: _text(user['name']),
      avatarUrl: _text(user['avatar_url']),
      coverUrl: _text(user['cover_url']),
      bioHtml: _text(user['bio_html']),
      createdAt: TimeUtils.parseUtcTime(_text(user['created_at'])),
      role: _text(user['role']),
      trustLevel: _count(user['trust_level']),
      tierName: _text(user['tier_name']),
      title: NodeLocDisplayTitle(
        text: _text(user['title']),
        source: _text(user['title_source']),
        style: NodeLocTitleStyle.fromJson(user['title_style']),
      ),
      followerCount: _count(user['follower_count']),
      followingCount: _count(user['following_count']),
      achievementCount: _count(user['achievement_count']),
      achievementsTotal: _count(user['achievements_total']),
      achievementsUnlocked: _count(user['achievements_unlocked']),
      canMessage: _flag(user['can_message']),
      viewerFollowing: _flag(user['viewer_following']),
      viewerBlocked: _flag(user['viewer_blocked']),
      showUpvotes: _flag(user['show_upvotes']),
      ownedNodes: List.unmodifiable(nodes),
      stats: NodeLocUserStats.fromJson(json['stats']),
    );
  }
}

final class NodeLocOwnedNode {
  const NodeLocOwnedNode({required this.slug, required this.name});
  final String slug;
  final String name;
}

final class NodeLocUserStats {
  const NodeLocUserStats({
    this.daysVisited,
    this.postCount,
    this.topicCount,
    this.votesReceived,
  });

  final int? daysVisited;
  final int? postCount;
  final int? topicCount;
  final int? votesReceived;

  factory NodeLocUserStats.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return const NodeLocUserStats();
    return NodeLocUserStats(
      daysVisited: _count(json['days_visited']),
      postCount: _count(json['post_count']),
      topicCount: _count(json['topic_count']),
      votesReceived: _count(json['votes_received']),
    );
  }
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;
int? _count(Object? value) => value is int && value >= 0 ? value : null;
bool? _flag(Object? value) => value is bool ? value : null;
