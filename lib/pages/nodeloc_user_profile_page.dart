import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_user_profile.dart';
import '../models/nodeloc_user_follows.dart';
import '../models/nodeloc_user_records.dart';
import '../models/nodeloc_achievement.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_user_profile_controller.dart';
import '../services/nodeloc/nodeloc_user_follows_controller.dart';
import '../services/nodeloc/nodeloc_user_records_controller.dart';
import '../services/nodeloc/nodeloc_achievements_controller.dart';
import '../services/nodeloc/nodeloc_users_service.dart';
import '../utils/time_utils.dart';
import '../widgets/common/app_bottom_sheet.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart';
import '../widgets/nodeloc/nodeloc_user_title.dart';
import '../widgets/nodeloc/nodeloc_user_records.dart';
import '../widgets/nodeloc/nodeloc_user_follows.dart';
import 'nodeloc_node_detail_page.dart';

/// 卡片和完整资料共用原生接口；退出弹层后才打开资料路由。
Future<void> showNodeLocUserCard(
  BuildContext context, {
  required String username,
  NodeLocApiTransport Function(String acceptLanguage)? createTransport,
}) async {
  final openProfile = await AppBottomSheet.show<bool>(
    context: context,
    title: context.l10n.user_nodeLocProfile,
    builder: (_) => SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: _UserView(
        username: username,
        createTransport: createTransport,
        compact: true,
      ),
    ),
  );
  if (openProfile == true && context.mounted) {
    await Navigator.of(context).push<void>(
      InteractionPageRoute(
        builder: (_) => NodeLocUserProfilePage(
          username: username,
          createTransport: createTransport,
        ),
      ),
    );
  }
}

class NodeLocUserProfilePage extends StatelessWidget {
  const NodeLocUserProfilePage({
    super.key,
    required this.username,
    this.createTransport,
  });

  final String username;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  Widget build(BuildContext context) => _UserView(
    username: username,
    createTransport: createTransport,
    compact: false,
  );
}

class _UserView extends StatefulWidget {
  const _UserView({
    required this.username,
    required this.createTransport,
    required this.compact,
  });

  final String username;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;
  final bool compact;

  @override
  State<_UserView> createState() => _UserViewState();
}

class _UserViewState extends State<_UserView> {
  NodeLocSession? _ownedSession;
  NodeLocSession? _ownedMediaSession;
  NodeLocApiTransport? _transport;
  NodeLocImages? _images;
  NodeLocUserProfileController? _controller;
  NodeLocAchievementsController? _achievementsController;
  int? _achievementsProfileId;
  String? _language;
  NodeLocUserRecordKind? _selectedRecords;
  NodeLocUserFollowKind? _selectedFollows;
  final _follows = <NodeLocUserFollowKind, NodeLocUserFollowsController>{};
  final _records = <NodeLocUserRecordKind, NodeLocUserRecordsController>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _language) _replaceController(language);
  }

  @override
  void didUpdateWidget(covariant _UserView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceController(_language!);
    }
  }

  void _replaceController(String language) {
    _closeController();
    final transport = _transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _images = NodeLocImages(
      transport.session ??
          (_ownedMediaSession = NodeLocSession(transport.site)),
    );
    _controller = NodeLocUserProfileController(
      NodeLocUsersService(transport),
      widget.username,
    )..refresh();
    _language = language;
  }

  void _closeController() {
    for (final controller in _follows.values) {
      controller.dispose();
    }
    _follows.clear();
    _selectedFollows = null;
    for (final controller in _records.values) {
      controller.dispose();
    }
    _records.clear();
    _selectedRecords = null;
    _controller?.dispose();
    _controller = null;
    _achievementsController?.dispose();
    _achievementsController = null;
    _achievementsProfileId = null;
    _images?.close(force: true);
    _images = null;
    _ownedMediaSession?.dispose();
    _ownedMediaSession = null;
    _transport?.close(force: true);
    _transport = null;
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  @override
  void dispose() {
    _closeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller!,
    builder: (context, _) {
      final controller = _controller!;
      final profile = controller.profile;
      final body = AppLoadingSwitcher(
        identity: controller.identity,
        loading: controller.isLoading,
        loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
        child: profile == null
            ? AppEmptyState(
                icon: const Icon(Symbols.person_rounded),
                title: controller.blockReadbackPending
                    ? context.l10n.user_nodeLocBlockReadbackPending
                    : switch (controller.error) {
                        NodeLocApiException(statusCode: 404) =>
                          context.l10n.user_nodeLocNotFound,
                        NodeLocApiException(statusCode: 401) =>
                          context.l10n.network_unauthorized,
                        NodeLocApiException(statusCode: 403) =>
                          context.l10n.network_forbidden,
                        _ => context.l10n.user_nodeLocLoadFailed,
                      },
                action: FilledButton(
                  onPressed: controller.refresh,
                  child: Text(context.l10n.common_retry),
                ),
              )
            : widget.compact
            ? _content(context, profile)
            : _fullContent(profile),
      );
      if (widget.compact) return body;
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(
          title: Text(context.l10n.user_nodeLocProfile),
          actions: [
            ListenableBuilder(
              listenable:
                  _follows[_selectedFollows] ??
                  _records[_selectedRecords] ??
                  controller,
              builder: (context, _) {
                final records = _records[_selectedRecords];
                final follows = _follows[_selectedFollows];
                return IconButton(
                  onPressed:
                      (controller.changingRelation ||
                          (follows?.busy ??
                              records?.busy ??
                              controller.isLoading) ||
                          (follows?.rateLimited ?? false))
                      ? null
                      : () {
                          if (follows != null) {
                            follows.refresh();
                          } else if (records == null) {
                            controller.refresh();
                            _achievementsController?.refresh();
                          } else {
                            records.refresh();
                          }
                        },
                  tooltip: context.l10n.common_refresh,
                  icon: const Icon(Symbols.refresh_rounded),
                );
              },
            ),
          ],
        ),
        body: SafeArea(child: body),
      );
    },
  );

  Widget _fullContent(NodeLocUserProfile profile) {
    final l10n = context.l10n;
    String label(NodeLocUserRecordKind kind) => switch (kind) {
      NodeLocUserRecordKind.activity => l10n.userProfile_allActivity,
      NodeLocUserRecordKind.posts => l10n.user_nodeLocRecordPosts,
      NodeLocUserRecordKind.topics => l10n.user_nodeLocRecordTopics,
      NodeLocUserRecordKind.voted => l10n.user_nodeLocRecordVotes,
    };
    return Column(
      children: [
        DropdownButton<int>(
          value: _selectedFollows != null
              ? NodeLocUserRecordKind.values.length + _selectedFollows!.index
              : _selectedRecords?.index ?? -1,
          items: [
            DropdownMenuItem(value: -1, child: Text(l10n.userProfile_overview)),
            for (final kind in NodeLocUserRecordKind.values)
              DropdownMenuItem(value: kind.index, child: Text(label(kind))),
            for (final kind in NodeLocUserFollowKind.values)
              DropdownMenuItem(
                value: NodeLocUserRecordKind.values.length + kind.index,
                child: Text(
                  kind == NodeLocUserFollowKind.followers
                      ? l10n.userProfile_followers
                      : l10n.userProfile_following,
                ),
              ),
          ],
          onChanged: (value) {
            if (value == null) return;
            if (value >= NodeLocUserRecordKind.values.length) {
              _selectFollows(
                NodeLocUserFollowKind.values[value -
                    NodeLocUserRecordKind.values.length],
              );
              return;
            }
            setState(() {
              _selectedFollows = null;
              _selectedRecords = value == -1
                  ? null
                  : NodeLocUserRecordKind.values[value];
              final kind = _selectedRecords;
              if (kind != null) {
                _records.putIfAbsent(
                  kind,
                  () => NodeLocUserRecordsController(
                    NodeLocUsersService(_transport!),
                    widget.username,
                    kind,
                  )..refresh(),
                );
              }
            });
          },
        ),
        Expanded(
          child: _selectedFollows != null
              ? NodeLocUserFollows(
                  key: ValueKey(_selectedFollows),
                  controller: _follows[_selectedFollows]!,
                  avatarBuilder: (user) => user.avatarUrl == null
                      ? _avatarFallback()
                      : _image(
                          user.avatarUrl!,
                          width: 56,
                          height: 56,
                          avatar: true,
                        ),
                  onOpenUser: (username) => Navigator.of(context).push<void>(
                    InteractionPageRoute(
                      builder: (_) => NodeLocUserProfilePage(
                        username: username,
                        createTransport: widget.createTransport,
                      ),
                    ),
                  ),
                )
              : _selectedRecords == null
              ? _content(context, profile)
              : NodeLocUserRecords(
                  key: ValueKey(_selectedRecords),
                  controller: _records[_selectedRecords]!,
                  createTransport: widget.createTransport,
                ),
        ),
      ],
    );
  }

  void _selectFollows(NodeLocUserFollowKind kind) {
    setState(() {
      _selectedRecords = null;
      _selectedFollows = kind;
      _follows.putIfAbsent(
        kind,
        () => NodeLocUserFollowsController(
          NodeLocUsersService(_transport!),
          widget.username,
          kind,
        )..refresh(),
      );
    });
  }

  Widget _content(BuildContext context, NodeLocUserProfile profile) {
    _ensureAchievements(profile);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final stats = profile.stats;
    // 无值的项完全省略；显式的零仍然展示。
    final counts = <(String, int?)>[
      (l10n.userProfile_statsTopics, stats.topicCount),
      (l10n.user_nodeLocPosts, stats.postCount),
      (l10n.user_nodeLocVisitDays, stats.daysVisited),
      (l10n.user_nodeLocVotes, stats.votesReceived),
      (
        l10n.user_nodeLocAchievements,
        profile.achievementsUnlocked ?? profile.achievementCount,
      ),
    ].where((entry) => entry.$2 != null);
    return ListView(
      padding: widget.compact ? EdgeInsets.zero : const EdgeInsets.all(16),
      children: [
        if (!widget.compact && profile.coverUrl != null) ...[
          _image(profile.coverUrl!, height: 140),
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            ClipOval(
              child: profile.avatarUrl == null
                  ? _avatarFallback()
                  : _image(
                      profile.avatarUrl!,
                      width: 56,
                      height: 56,
                      avatar: true,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(profile.displayName, style: theme.textTheme.titleLarge),
                  Text(
                    '@${profile.username}',
                    style: theme.textTheme.bodySmall,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (profile.hasTier)
                        Chip(
                          label: Text(
                            [
                              if (profile.trustLevel != null)
                                l10n.user_trustLevelShort(profile.trustLevel!),
                              ?profile.tierName,
                            ].join(' · '),
                          ),
                        ),
                      NodeLocUserTitle(
                        title: profile.title,
                        tierDisplayed: profile.hasTier,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_transport!.session?.scope.userId case final int userId)
          if (userId != profile.id && profile.viewerFollowing != null)
            FilledButton.tonal(
              key: const ValueKey('nodeloc-user-follow'),
              onPressed: _controller!.canChangeFollow
                  ? _controller!.toggleFollow
                  : null,
              child: Text(
                profile.viewerFollowing!
                    ? l10n.userProfile_followed
                    : l10n.userProfile_follow,
              ),
            ),
        if (_transport!.session?.scope.userId case final int userId)
          if (userId != profile.id && profile.viewerBlocked != null)
            FilledButton.tonal(
              key: const ValueKey('nodeloc-user-block'),
              onPressed: _controller!.canChangeBlock
                  ? _controller!.toggleBlock
                  : null,
              child: Text(
                profile.viewerBlocked!
                    ? l10n.user_nodeLocUnblock
                    : l10n.user_nodeLocBlock,
              ),
            ),
        if (_controller!.blockError case final Exception error)
          Text(switch (error) {
            NodeLocApiException(:final message)
                when message != null && message.trim().isNotEmpty =>
              message,
            NodeLocApiException(statusCode: 401) => l10n.network_unauthorized,
            NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
            NodeLocApiException(statusCode: 404) => l10n.user_nodeLocNotFound,
            NodeLocApiException(statusCode: 429) => l10n.network_rateLimited,
            FormatException() => l10n.user_nodeLocBlockReadbackMismatch,
            _ => l10n.user_nodeLocBlockFailed,
          }),
        if (_controller!.followError != null)
          Text(switch (_controller!.followError) {
            NodeLocApiException(statusCode: 401) => l10n.network_unauthorized,
            NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
            NodeLocApiException(statusCode: 429) => l10n.network_rateLimited,
            _ => l10n.common_failed,
          }),
        if (widget.compact) ...[
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.userCard_viewProfile),
          ),
        ],
        if (profile.bioHtml != null) ...[
          const SizedBox(height: 16),
          NodeLocPostContent(
            html: profile.bioHtml!,
            site: _transport!.site,
            images: _images!,
          ),
        ],
        if (profile.createdAt != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.userProfile_joinDate),
            subtitle: Text(TimeUtils.formatFullDate(profile.createdAt)),
          ),
        if (!widget.compact && profile.role != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.user_nodeLocRole),
            subtitle: Text(profile.role!),
          ),
        for (final (label, value) in counts)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            trailing: Text('$value'),
          ),
        _achievementsSection(_achievementsController!),
        for (final kind in NodeLocUserFollowKind.values)
          if ((kind == NodeLocUserFollowKind.followers
                  ? profile.followerCount
                  : profile.followingCount)
              case final int count)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                kind == NodeLocUserFollowKind.followers
                    ? l10n.userProfile_followers
                    : l10n.userProfile_following,
              ),
              trailing: Text('$count'),
              onTap: widget.compact ? null : () => _selectFollows(kind),
            ),
        if (!widget.compact && profile.ownedNodes.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.user_nodeLocOwnedNodes, style: theme.textTheme.titleMedium),
          for (final node in profile.ownedNodes)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(node.name),
              subtitle: Text(node.slug),
              onTap: () => Navigator.of(context).push<void>(
                InteractionPageRoute(
                  builder: (_) => NodeLocNodeDetailPage(
                    slug: node.slug,
                    createTransport: widget.createTransport,
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  void _ensureAchievements(NodeLocUserProfile profile) {
    if (_achievementsController != null &&
        _achievementsProfileId == profile.id) {
      return;
    }
    _achievementsController?.dispose();
    _achievementsProfileId = profile.id;
    final service = NodeLocUsersService(_transport!);
    _achievementsController = NodeLocAchievementsController(
      service,
      widget.username,
      () => _transport?.session?.scope.userId == profile.id,
    )..refresh();
  }

  Widget _achievementsSection(NodeLocAchievementsController controller) =>
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final l10n = context.l10n;
          final error = controller.error;
          final errorText = switch (error) {
            NodeLocApiException(statusCode: 401) => l10n.network_unauthorized,
            NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
            NodeLocApiException(statusCode: 404) => l10n.user_nodeLocNotFound,
            _ when error != null => l10n.user_nodeLocLoadFailed,
            _ => null,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              Text(
                l10n.user_nodeLocAchievements,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (controller.isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: LoadingSpinner.standard(),
                )
              else if (errorText != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(errorText),
                  trailing: IconButton(
                    onPressed: controller.refresh,
                    tooltip: l10n.common_retry,
                    icon: const Icon(Symbols.refresh_rounded),
                  ),
                )
              else if (controller.items.isEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.user_nodeLocAchievementsEmpty),
                )
              else
                for (final achievement in controller.items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(achievement.name),
                    subtitle: _achievementSubtitle(achievement),
                    trailing:
                        controller.canPin &&
                            achievement.unlocked == true &&
                            achievement.key != null
                        ? IconButton(
                            onPressed:
                                controller.busyKey == null &&
                                    controller.canPinAchievement(achievement)
                                ? () => controller.setPinned(
                                    achievement,
                                    achievement.pinned != true,
                                  )
                                : null,
                            tooltip: achievement.pinned == true
                                ? l10n.user_nodeLocAchievementUnpin
                                : l10n.user_nodeLocAchievementPin,
                            icon: Icon(
                              Symbols.push_pin_rounded,
                              fill: achievement.pinned == true ? 1 : 0,
                            ),
                          )
                        : null,
                  ),
            ],
          );
        },
      );

  Widget? _achievementSubtitle(NodeLocAchievement achievement) {
    final parts = <String>[
      if (achievement.level != null)
        context.l10n.user_nodeLocAchievementLevel(achievement.level!),
      if (achievement.description != null) achievement.description!,
      if (achievement.unlocked != null)
        achievement.unlocked!
            ? context.l10n.user_nodeLocAchievementUnlocked
            : context.l10n.user_nodeLocAchievementLocked,
      if (achievement.current != null && achievement.target != null)
        context.l10n.user_nodeLocAchievementProgress(
          achievement.current.toString(),
          achievement.target.toString(),
        ),
    ];
    return parts.isEmpty ? null : Text(parts.join(' · '));
  }

  Widget _avatarFallback() => SizedBox(
    width: 56,
    height: 56,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Icon(Symbols.person_rounded),
    ),
  );

  Widget _image(
    String reference, {
    double? width,
    required double height,
    bool avatar = false,
  }) {
    final uri = resolveNodeLocContentUrl(_transport!.site, reference);
    if (uri == null) {
      return avatar ? _avatarFallback() : const SizedBox.shrink();
    }
    return Image(
      image: _images!.provider(uri.toString()),
      width: width ?? double.infinity,
      height: height,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) =>
          avatar ? _avatarFallback() : const SizedBox.shrink(),
    );
  }
}
