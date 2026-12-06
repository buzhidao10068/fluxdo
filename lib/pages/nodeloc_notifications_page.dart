import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_notification.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_notifications_controller.dart';
import '../services/nodeloc/nodeloc_notifications_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../utils/time_utils.dart';
import '../widgets/common/paged_list_footer.dart';
import 'nodeloc_topic_detail_page.dart';

/// 通知列表与显式已读操作；查看主题不会隐式标记已读。
class NodeLocNotificationsPage extends StatefulWidget {
  const NodeLocNotificationsPage({super.key, this.createTransport});

  /// 页面关闭创建的 transport，会话仍由工厂的调用方管理。
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocNotificationsPage> createState() =>
      _NodeLocNotificationsPageState();
}

class _NodeLocNotificationsPageState extends State<NodeLocNotificationsPage>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  NodeLocSession? _ownedSession;
  late NodeLocApiTransport _transport;
  NodeLocImages? _images;
  late NodeLocNotificationsController _notifications;
  String? _language;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_loadMoreIfNeeded);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _language) _replaceController(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocNotificationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceController(_language!);
    }
  }

  void _replaceController(String language) {
    final filter = _language == null
        ? NodeLocNotificationFilter.all
        : _notifications.filter;
    _closeController();
    _transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    final session = _transport.session;
    _images = session == null ? null : NodeLocImages(session);
    _language = language;
    _notifications = NodeLocNotificationsController(
      NodeLocNotificationsService(_transport),
    );
    unawaited(
      filter == NodeLocNotificationFilter.all
          ? _notifications.refresh()
          : _notifications.setFilter(filter),
    );
    _notifications.setRealtime(
      WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _notifications.setRealtime(state == AppLifecycleState.resumed);
  }

  void _closeController() {
    if (_language == null) return;
    _notifications.dispose();
    _images?.close(force: true);
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  void _loadMoreIfNeeded() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 400 &&
        !_notifications.isLoading &&
        !_notifications.loadMoreFailed) {
      unawaited(_notifications.loadMore());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _closeController();
    super.dispose();
  }

  String _filterLabel(NodeLocNotificationFilter filter) => switch (filter) {
    NodeLocNotificationFilter.all => context.l10n.notification_filterAll,
    NodeLocNotificationFilter.unread => context.l10n.notification_filterUnread,
    NodeLocNotificationFilter.reply => context.l10n.notification_tabReplies,
    NodeLocNotificationFilter.mention => context.l10n.notification_tabMentions,
    NodeLocNotificationFilter.vote => context.l10n.notification_nodeLocVote,
    NodeLocNotificationFilter.follow => context.l10n.notification_nodeLocFollow,
    NodeLocNotificationFilter.points => context.l10n.notification_nodeLocPoints,
    NodeLocNotificationFilter.system => context.l10n.notification_nodeLocSystem,
    NodeLocNotificationFilter.moderation =>
      context.l10n.notification_nodeLocModeration,
  };

  String _kindLabel(String kind) {
    for (final filter in NodeLocNotificationFilter.values) {
      if (filter != NodeLocNotificationFilter.all &&
          filter != NodeLocNotificationFilter.unread &&
          filter.name == kind) {
        return _filterLabel(filter);
      }
    }
    return context.l10n.common_notification;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _notifications,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(context.l10n.common_notification),
        actions: [
          IconButton(
            tooltip: context.l10n.notification_markAllRead,
            onPressed: !_notifications.canMarkRead
                ? null
                : () => _notifications.markRead(),
            icon: const Icon(Symbols.done_all_rounded),
          ),
          IconButton(
            tooltip: context.l10n.common_refresh,
            onPressed:
                _notifications.isLoading ||
                    _notifications.requiresLogin ||
                    _notifications.isMarkingRead
                ? null
                : _notifications.refresh,
            icon: const Icon(Symbols.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_notifications.readError != null ||
                _notifications.isReadRateLimited)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      _notifications.isReadRateLimited
                          ? context.l10n.notification_nodeLocReadRateLimited
                          : context.l10n.notification_nodeLocReadFailed,
                    ),
                    if (_notifications.readError != null)
                      TextButton(
                        onPressed: _notifications.canMarkRead
                            ? _notifications.retryMarkRead
                            : null,
                        child: Text(context.l10n.common_retry),
                      ),
                  ],
                ),
              ),
            if (!_notifications.requiresLogin)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child:
                          SwipeDismissiblePopupMenuButton<
                            NodeLocNotificationFilter
                          >(
                            tooltip: context.l10n.notification_nodeLocFilter,
                            enabled: !_notifications.isMarkingRead,
                            initialValue: _notifications.filter,
                            onSelected: _notifications.setFilter,
                            itemBuilder: (_) => [
                              for (final filter
                                  in NodeLocNotificationFilter.values)
                                PopupMenuItem(
                                  value: filter,
                                  child: Text(_filterLabel(filter)),
                                ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(_filterLabel(_notifications.filter)),
                            ),
                          ),
                    ),
                    if (_notifications.unread case final count?)
                      Flexible(
                        child: Text(
                          context.l10n.notification_nodeLocUnread(count),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: M3eRefreshIndicator(
                onRefresh: _notifications.refresh,
                child: AppLoadingSwitcher(
                  identity: _notifications.identity,
                  loading: _notifications.isLoading,
                  loadingBuilder: (_) =>
                      const Center(child: LoadingSpinner.standard()),
                  child: _buildResults(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildResults() {
    final error = _notifications.error;
    final Widget? placeholder = _notifications.requiresLogin
        ? AppEmptyState(
            icon: const Icon(Symbols.notifications_rounded),
            title: context.l10n.notification_nodeLocLoginRequired,
          )
        : _notifications.initialFailed
        ? AppEmptyState(
            icon: const Icon(Symbols.error_outline_rounded),
            title: context.l10n.common_loadFailed,
            message: error is NodeLocApiException ? error.message : null,
            action: FilledButton(
              onPressed: _notifications.refresh,
              child: Text(context.l10n.common_retry),
            ),
          )
        : _notifications.notifications.isEmpty
        ? AppEmptyState(
            icon: const Icon(Symbols.notifications_rounded),
            title: _notifications.filter == NodeLocNotificationFilter.unread
                ? context.l10n.notification_emptyUnread
                : context.l10n.notification_empty,
          )
        : null;
    return CustomScrollView(
      key: ObjectKey(_notifications.identity),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (placeholder != null)
          SliverFillRemaining(hasScrollBody: false, child: placeholder)
        else ...[
          SliverList.builder(
            itemCount: _notifications.notifications.length,
            itemBuilder: (context, index) =>
                _notificationTile(_notifications.notifications[index]),
          ),
          SliverToBoxAdapter(
            child: PagedListFooter(
              hasMore: _notifications.hasMore,
              isLoadingMore: _notifications.isLoadingMore,
              isLoadMoreFailed: _notifications.loadMoreFailed,
              onRetry: _notifications.loadMore,
            ),
          ),
          // 首屏未填满时提供显式入口，不自动连续请求未知数量的空短页。
          if (_notifications.hasMore &&
              !_notifications.isLoadingMore &&
              !_notifications.loadMoreFailed)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: _notifications.loadMore,
                child: Text(context.l10n.notification_nodeLocLoadMore),
              ),
            ),
        ],
      ],
    );
  }

  Widget _notificationTile(NodeLocNotification item) {
    final actor = item.actor;
    final title = [
      _kindLabel(item.kind),
      if (actor != null)
        item.actorCount > 1
            ? context.l10n.notification_nodeLocActors(actor, item.actorCount)
            : actor,
    ].join(' · ');
    return ListTile(
      key: ValueKey(item.id),
      leading: _avatar(item.actorAvatar),
      title: Text(title),
      subtitle: Text(
        [
          ?item.topicTitle,
          ?item.excerpt,
          if (item.createdAt case final time?) TimeUtils.formatDetailTime(time),
        ].join('\n'),
      ),
      trailing: Builder(
        builder: (anchorContext) => Tooltip(
          message: context.l10n.notification_nodeLocReadActions,
          child: InkWell(
            onTap: !_notifications.canMarkRead
                ? null
                : () => _showReadActions(anchorContext, item.id),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: item.read == false
                  ? Text(context.l10n.notification_filterUnread)
                  : const Icon(Symbols.more_horiz_rounded),
            ),
          ),
        ),
      ),
      onTap: item.topicId == null
          ? null
          : () => Navigator.of(context).push<void>(
              InteractionPageRoute(
                builder: (_) => NodeLocTopicDetailPage(
                  topicId: item.topicId!,
                  initialPostNumber: item.postNumber,
                  createTransport: widget.createTransport,
                ),
              ),
            ),
    );
  }

  Future<void> _showReadActions(BuildContext anchorContext, int id) async {
    final controller = _notifications;
    final session = _transport.session!;
    final scope = session.scope;
    final anchor = anchorContext.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final rect = Rect.fromPoints(
      anchor.localToGlobal(Offset.zero, ancestor: overlay),
      anchor.localToGlobal(
        anchor.size.bottomRight(Offset.zero),
        ancestor: overlay,
      ),
    );
    // 已读后列表项可能立即消失，使用位置快照，不在退场动画中读取原条目。
    final upTo = await showSwipeDismissibleMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      animationAnchorRect: rect,
      items: [
        PopupMenuItem(
          value: false,
          child: Text(context.l10n.notification_nodeLocMarkRead),
        ),
        PopupMenuItem(
          value: true,
          child: Text(context.l10n.notification_nodeLocReadUpTo),
        ),
      ],
    );
    if (!mounted ||
        !identical(controller, _notifications) ||
        !session.isCurrent(scope) ||
        upTo == null) {
      return;
    }
    await controller.markRead(id: upTo ? null : id, upToId: upTo ? id : null);
  }

  Widget _avatar(String? reference) {
    const fallback = Icon(Symbols.notifications_rounded);
    if (reference == null || _images == null) return fallback;
    final uri = Uri.tryParse(reference);
    if (uri == null ||
        (uri.hasScheme && uri.scheme != 'https' && uri.scheme != 'http')) {
      return fallback;
    }
    return ClipOval(
      child: Image(
        image: _images!.provider(reference),
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
