import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_user_profile.dart';
import '../models/nodeloc_user_records.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_user_profile_controller.dart';
import '../services/nodeloc/nodeloc_user_records_controller.dart';
import '../services/nodeloc/nodeloc_users_service.dart';
import '../utils/time_utils.dart';
import '../widgets/common/app_bottom_sheet.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart';
import '../widgets/nodeloc/nodeloc_user_title.dart';
import '../widgets/nodeloc/nodeloc_user_records.dart';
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
  String? _language;
  NodeLocUserRecordKind? _selectedRecords;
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
    for (final controller in _records.values) {
      controller.dispose();
    }
    _records.clear();
    _selectedRecords = null;
    _controller?.dispose();
    _controller = null;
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
                title: switch (controller.error) {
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
              listenable: _records[_selectedRecords] ?? controller,
              builder: (context, _) {
                final records = _records[_selectedRecords];
                return IconButton(
                  onPressed: (records?.busy ?? controller.isLoading)
                      ? null
                      : () {
                          if (records == null) {
                            controller.refresh();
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
          value: _selectedRecords == null ? -1 : _selectedRecords!.index,
          items: [
            DropdownMenuItem(value: -1, child: Text(l10n.userProfile_overview)),
            for (final kind in NodeLocUserRecordKind.values)
              DropdownMenuItem(value: kind.index, child: Text(label(kind))),
          ],
          onChanged: (value) {
            if (value == null) return;
            setState(() {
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
          child: _selectedRecords == null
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

  Widget _content(BuildContext context, NodeLocUserProfile profile) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final stats = profile.stats;
    // 无值的项完全省略；显式的零仍然展示。
    final counts = <(String, int?)>[
      (l10n.userProfile_statsTopics, stats.topicCount),
      (l10n.user_nodeLocPosts, stats.postCount),
      (l10n.user_nodeLocVisitDays, stats.daysVisited),
      (l10n.user_nodeLocVotes, stats.votesReceived),
      (l10n.userProfile_followers, profile.followerCount),
      (l10n.userProfile_following, profile.followingCount),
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
