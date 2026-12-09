import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_groups_controller.dart';
import '../services/nodeloc/nodeloc_groups_service.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/common/paged_list_footer.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart'
    show resolveNodeLocContentUrl;
import 'nodeloc_user_profile_page.dart';

/// 目录和详情共用会话生命周期，只有明确返回的资料才展示。
class NodeLocGroupsPage extends StatefulWidget {
  const NodeLocGroupsPage({super.key, this.groupName, this.createTransport});

  final String? groupName;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocGroupsPage> createState() => _NodeLocGroupsPageState();
}

class _NodeLocGroupsPageState extends State<NodeLocGroupsPage> {
  NodeLocSession? _ownedSession;
  NodeLocSession? _ownedMediaSession;
  late NodeLocImages _images;
  late NodeLocApiTransport _transport;
  late NodeLocGroupsController _groups;
  String? _language;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (_language != language) _replace(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocGroupsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groupName != oldWidget.groupName ||
        widget.createTransport != oldWidget.createTransport) {
      _replace(_language!);
    }
  }

  void _replace(String language) {
    _close();
    _transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _images = NodeLocImages(
      _transport.session ??
          (_ownedMediaSession = NodeLocSession(_transport.site)),
    );
    _language = language;
    _groups = NodeLocGroupsController(
      NodeLocGroupsService(_transport),
      groupName: widget.groupName,
    );
    unawaited(_groups.refresh());
  }

  void _close() {
    if (_language == null) return;
    _groups.dispose();
    _images.close(force: true);
    _ownedMediaSession?.dispose();
    _ownedMediaSession = null;
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _groups,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(
          _groups.group?.label ??
              widget.groupName ??
              context.l10n.group_allGroups,
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.common_refresh,
            onPressed: _groups.loading ? null : _groups.refresh,
            icon: const Icon(Symbols.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: M3eRefreshIndicator(
          onRefresh: _groups.refresh,
          child: CustomScrollView(
            key: ObjectKey(_groups.identity),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: widget.groupName == null
                ? _directory(context)
                : _detail(context),
          ),
        ),
      ),
    ),
  );

  Widget _failure(String title, Object error, VoidCallback retry) =>
      AppEmptyState(
        icon: const Icon(Symbols.error_outline_rounded),
        title: title,
        message: error is NodeLocApiException ? error.message : null,
        action: FilledButton(
          onPressed: retry,
          child: Text(context.l10n.common_retry),
        ),
      );

  List<Widget> _directory(BuildContext context) {
    if (_groups.loading) {
      return [
        const SliverFillRemaining(
          child: Center(child: LoadingSpinner.standard()),
        ),
      ];
    }
    final error = _groups.error;
    if (error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _failure(
            context.l10n.group_directoryLoadFailed,
            error,
            _groups.retryInfo,
          ),
        ),
      ];
    }
    if (_groups.groups.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: AppEmptyState(
            icon: const Icon(Symbols.group_rounded),
            title: context.l10n.group_noGroups,
          ),
        ),
      ];
    }
    return [
      SliverList.builder(
        itemCount: _groups.groups.length,
        itemBuilder: (context, index) {
          final group = _groups.groups[index];
          final count = group.memberCount;
          return ListTile(
            key: ValueKey(group.name),
            title: Text(group.label),
            subtitle: Text(
              count == null
                  ? group.name
                  : '${group.name} · ${context.l10n.group_memberCount(count)}',
            ),
            trailing: const Icon(Symbols.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              InteractionPageRoute(
                builder: (_) => NodeLocGroupsPage(
                  groupName: group.name,
                  createTransport: widget.createTransport,
                ),
              ),
            ),
          );
        },
      ),
    ];
  }

  Widget _avatar(String? reference) {
    final uri = reference == null
        ? null
        : resolveNodeLocContentUrl(_transport.site, reference);
    const fallback = Icon(Symbols.person_rounded);
    return SizedBox.square(
      dimension: 40,
      child: ClipOval(
        child: uri == null
            ? fallback
            : Image(
                image: _images.provider(uri.toString()),
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }

  List<Widget> _detail(BuildContext context) {
    final group = _groups.group;
    final error = _groups.error;
    final membersError = _groups.membersError;
    return [
      SliverToBoxAdapter(
        child: AppLoadingSwitcher(
          delay: Duration.zero,
          identity: _groups.identity,
          loading: _groups.loading,
          loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
          child: error != null
              ? _failure(
                  context.l10n.group_detailLoadFailed,
                  error,
                  _groups.retryInfo,
                )
              : group == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(group.name),
                      if (group.memberCount case final count?)
                        Text(context.l10n.group_memberCount(count)),
                      if (group.description case final description?)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(description),
                        ),
                      if (group.member)
                        Text(context.l10n.group_joined)
                      else if (group.pending)
                        Text(context.l10n.group_requestSent),
                      if (group.joinPolicy == 'closed')
                        Text(context.l10n.group_closedGroups),
                    ],
                  ),
                ),
        ),
      ),
      SliverToBoxAdapter(
        child: ListTile(title: Text(context.l10n.group_members)),
      ),
      if (_groups.members.isEmpty && _groups.membersLoading)
        const SliverToBoxAdapter(
          child: Center(child: LoadingSpinner.standard()),
        )
      else if (membersError != null && _groups.members.isEmpty)
        SliverToBoxAdapter(
          child: _failure(
            _groups.membersHidden
                ? context.l10n.group_membersHidden
                : context.l10n.group_membersLoadFailed,
            membersError,
            _groups.membersHidden ? _groups.reloadMembers : _groups.loadMore,
          ),
        )
      else ...[
        if (_groups.members.isEmpty)
          SliverToBoxAdapter(
            child: AppEmptyState(
              icon: const Icon(Symbols.group_rounded),
              title: context.l10n.group_noMembers,
            ),
          ),
        SliverList.builder(
          itemCount: _groups.members.length,
          itemBuilder: (context, index) {
            final member = _groups.members[index];
            return ListTile(
              key: ValueKey(member.username),
              leading: _avatar(member.avatarUrl),
              title: Text(member.name ?? member.username),
              subtitle: member.name == null ? null : Text(member.username),
              trailing: member.owner ? Text(context.l10n.group_owner) : null,
              onTap: () => Navigator.of(context).push<void>(
                InteractionPageRoute(
                  builder: (_) => NodeLocUserProfilePage(
                    username: member.username,
                    createTransport: widget.createTransport,
                  ),
                ),
              ),
            );
          },
        ),
        SliverToBoxAdapter(
          child: PagedListFooter(
            hasMore: _groups.hasMore,
            isLoadingMore: _groups.membersLoading,
            isLoadMoreFailed: membersError != null,
            onRetry: _groups.loadMore,
          ),
        ),
        if (_groups.hasMore && !_groups.membersLoading && membersError == null)
          SliverToBoxAdapter(
            child: TextButton(
              onPressed: _groups.loadMore,
              child: Text(context.l10n.group_loadMoreMembers),
            ),
          ),
      ],
    ];
  }
}
