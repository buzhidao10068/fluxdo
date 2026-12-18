import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart';

import '../l10n/s.dart';
import '../models/nodeloc_reply.dart';
import '../models/nodeloc_topic.dart';
import '../models/nodeloc_topic_detail.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_topic_detail_controller.dart';
import '../services/nodeloc/nodeloc_topic_detail_service.dart';
import '../services/nodeloc/nodeloc_videos_service.dart';
import '../utils/dialog_utils.dart';
import '../widgets/common/paged_list_footer.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';
import '../widgets/nodeloc/nodeloc_poll_widget.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart';
import '../widgets/nodeloc/nodeloc_post_report_sheet.dart';
import '../widgets/nodeloc/nodeloc_user_title.dart';
import '../widgets/common/app_bottom_sheet.dart';
import 'nodeloc_reply_page.dart';
import 'nodeloc_post_management_page.dart';
import 'nodeloc_user_profile_page.dart';

/// 以主题 ID 加载 NodeLoc 主题、首批帖子和当前会话权限。
class NodeLocTopicDetailPage extends StatefulWidget {
  const NodeLocTopicDetailPage({
    super.key,
    required this.topicId,
    this.initialPostNumber,
    this.createTransport,
  });

  final int topicId;
  final int? initialPostNumber;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocTopicDetailPage> createState() => _NodeLocTopicDetailPageState();
}

class _NodeLocTopicDetailPageState extends State<NodeLocTopicDetailPage> {
  NodeLocSession? _ownedSession;
  NodeLocSession? _ownedMediaSession;
  NodeLocImages? _images;
  NodeLocApiTransport? _transport;
  NodeLocVideosService? _videos;
  NodeLocTopicDetailController? _controller;
  String? _acceptLanguage;
  NodeLocAuthController? _auth;
  NodeLocSession? _reportSession;
  NodeLocSessionScope? _reportScope;
  final _reportedPosts = <int>{};
  final _reportingPosts = <int>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    final auth = NodeLocAuthScope.maybeOf(context);
    if (language != _acceptLanguage || !identical(auth, _auth)) {
      _auth = auth;
      _replaceController(language);
    }
  }

  @override
  void didUpdateWidget(covariant NodeLocTopicDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topicId != widget.topicId ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceController(_acceptLanguage!);
    }
  }

  void _replaceController(String language) {
    _closeController();
    _reportedPosts.clear();
    _reportingPosts.clear();
    final transport =
        _auth?.createTransport(_auth!.session, language) ??
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _transport = transport;
    _reportSession = transport.session;
    _reportScope = _reportSession?.scope;
    _reportSession?.addListener(_onReportSessionChanged);
    _videos = NodeLocVideosService(transport);
    _images = NodeLocImages(
      transport.session ??
          (_ownedMediaSession = NodeLocSession(transport.site)),
    );
    _controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      widget.topicId,
    )..refresh();
    _acceptLanguage = language;
  }

  void _closeController() {
    _reportSession?.removeListener(_onReportSessionChanged);
    _reportSession = null;
    _reportScope = null;
    _images?.close(force: true);
    _images = null;
    _ownedMediaSession?.dispose();
    _ownedMediaSession = null;
    final pending = _controller?.finishWrites();
    _controller?.dispose();
    _controller = null;
    final transport = _transport;
    if (pending == null) {
      transport?.close(force: true);
    } else {
      unawaited(pending.then((_) => transport?.close(force: true)));
    }
    _transport = null;
    _videos = null;
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  void _onReportSessionChanged() {
    final session = _reportSession;
    if (session == null || identical(session.scope, _reportScope)) return;
    _reportScope = session.scope;
    _reportedPosts.clear();
    _reportingPosts.clear();
    if (mounted) setState(() {});
  }

  Future<void> _reply({int? postNumber}) async {
    final controller = _controller!;
    final detail = controller.detail;
    final transport = _transport;
    if (detail == null || transport == null) return;
    var identity = controller.identity;
    final result = await Navigator.of(context).push<NodeLocReplyResult>(
      InteractionPageRoute(
        builder: (_) => NodeLocReplyPage(
          readDetail: () {
            identity = controller.identity;
            return controller.detail;
          },
          replyToPostNumber: postNumber,
          transport: transport,
          onRejected: (error) => controller.handleActionRejection(
            error,
            requestIdentity: identity,
          ),
        ),
      ),
    );
    if (result != null) {
      controller.applyReply(result, requestIdentity: identity);
    }
  }

  Future<void> _manage(NodeLocTopicPost post) async {
    final controller = _controller!;
    final transport = _transport!;
    final identity = controller.identity;
    final scope = transport.session?.scope;
    final changed = await Navigator.of(context).push<bool>(
      InteractionPageRoute(
        builder: (_) => NodeLocPostManagementPage(
          post: post,
          canModerate: controller.detail?.permissions.canModerate ?? false,
          transport: transport,
          trackWrite: controller.trackManagementWrite,
          onRejected: (error) => controller.handleActionRejection(
            error,
            requestIdentity: identity,
          ),
        ),
      ),
    );
    if (changed == true &&
        mounted &&
        identical(controller, _controller) &&
        (scope == null || transport.session!.isCurrent(scope))) {
      await controller.refresh();
    }
  }

  Future<void> _report(NodeLocTopicPost post) async {
    final controller = _controller;
    final transport = _transport;
    final session = transport?.session;
    if (controller == null ||
        transport == null ||
        session == null ||
        !controller.signedIn ||
        !post.canReport ||
        _reportedPosts.contains(post.id) ||
        !_reportingPosts.add(post.id)) {
      return;
    }
    setState(() {});
    final identity = controller.identity;
    final scope = session.scope;
    try {
      final submitted = await AppBottomSheet.show<bool>(
        context: context,
        style: AppSheetStyle.card,
        title: context.l10n.post_flagTitle,
        builder: (_) => NodeLocPostReportSheet(
          postId: post.id,
          transport: transport,
          scope: scope,
        ),
      );
      if (submitted == true &&
          mounted &&
          identical(controller, _controller) &&
          identical(identity, controller.identity) &&
          session.isCurrent(scope)) {
        _reportedPosts.add(post.id);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.post_flagSubmitted)),
        );
      }
    } finally {
      // 会话切换时状态集合已清空。旧请求结束后不能清掉新会话对同一帖子的状态。
      if (identical(controller, _controller) && session.isCurrent(scope)) {
        _reportingPosts.remove(post.id);
      }
      if (mounted) setState(() {});
    }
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
      final detail = controller.detail;
      final identity = controller.identity;
      final session = _transport?.session;
      final scope = session?.scope;
      final contentKey = GlobalObjectKey<_TopicDetailContentState>(
        controller.identity,
      );
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(
          title: Text(detail?.topic.title ?? context.l10n.nodeLoc_topicDetail),
          actions: [
            if (controller.signedIn && detail != null)
              SwipeDismissiblePopupMenuButton<NodeLocTopicFollowLevel>(
                key: ObjectKey(identity),
                tooltip:
                    '${context.l10n.nodeLoc_topicFollow}：${_followLabel(context, detail.topic.followLevel)}',
                enabled: controller.canSetFollow,
                onSelected: (level) {
                  if (identical(controller, _controller) &&
                      identical(identity, controller.identity) &&
                      scope != null &&
                      session!.isCurrent(scope)) {
                    unawaited(controller.setFollowLevel(level));
                  }
                },
                itemBuilder: (_) => [
                  for (final level in NodeLocTopicFollowLevel.values)
                    CheckedPopupMenuItem(
                      value: level,
                      checked: detail.topic.followLevel == level,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_followLabel(context, level)),
                          Text(_followDescription(context, level)),
                        ],
                      ),
                    ),
                ],
                icon: const Icon(Symbols.notifications_rounded),
              ),
            if (detail != null &&
                controller.permissions.canReply &&
                !detail.topic.closed)
              IconButton(
                onPressed: () => _reply(),
                tooltip: context.l10n.nodeLoc_replyTopic,
                icon: const Icon(Symbols.reply_rounded),
              ),
            IconButton(
              onPressed: detail == null
                  ? null
                  : () => contentKey.currentState?.promptForPost(),
              tooltip: context.l10n.nodeLoc_jumpToPost,
              icon: const Icon(Symbols.tag_rounded),
            ),
            IconButton(
              onPressed: controller.isLoading ? null : controller.refresh,
              tooltip: context.l10n.common_refresh,
              icon: const Icon(Symbols.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: AppLoadingSwitcher(
            identity: controller.identity,
            loading: controller.isLoading,
            loadingBuilder: (_) =>
                const Center(child: LoadingSpinner.standard()),
            child: detail == null
                ? AppEmptyState(
                    icon: const Icon(Symbols.error_outline_rounded),
                    title: _restrictionTitle(
                      context,
                      controller.actionError ?? controller.error,
                      fallback: controller.isMerged
                          ? context.l10n.nodeLoc_mergedLoadFailed
                          : null,
                    ),
                    message: controller.actionError != null
                        ? [
                            ?controller.actionError!.message,
                            context.l10n.nodeLoc_topicPermissionRefreshFailed,
                          ].join('\n')
                        : switch (controller.error) {
                            NodeLocApiException(:final message) => message,
                            _ => null,
                          },
                    action: FilledButton(
                      onPressed: controller.refresh,
                      child: Text(context.l10n.common_retry),
                    ),
                  )
                : _TopicDetailContent(
                    key: contentKey,
                    detail: detail,
                    controller: controller,
                    images: _images!,
                    videos: _videos!,
                    site: _transport!.site,
                    initialPostNumber: widget.initialPostNumber,
                    createTransport: widget.createTransport,
                    onReply: _reply,
                    onManage: _manage,
                    onReport: _report,
                    reportedPosts: _reportedPosts,
                    reportingPosts: _reportingPosts,
                  ),
          ),
        ),
      );
    },
  );
}

String _followLabel(BuildContext context, NodeLocTopicFollowLevel? level) =>
    switch (level) {
      NodeLocTopicFollowLevel.watching => context.l10n.nodeLoc_followWatching,
      NodeLocTopicFollowLevel.tracking => context.l10n.nodeLoc_followTracking,
      NodeLocTopicFollowLevel.normal => context.l10n.nodeLoc_followNormal,
      NodeLocTopicFollowLevel.muted => context.l10n.nodeLoc_followMuted,
      null => context.l10n.nodeLoc_followUnknown,
    };

String _followDescription(
  BuildContext context,
  NodeLocTopicFollowLevel level,
) => switch (level) {
  NodeLocTopicFollowLevel.watching =>
    context.l10n.nodeLoc_followWatchingDescription,
  NodeLocTopicFollowLevel.tracking =>
    context.l10n.nodeLoc_followTrackingDescription,
  NodeLocTopicFollowLevel.normal =>
    context.l10n.nodeLoc_followNormalDescription,
  NodeLocTopicFollowLevel.muted => context.l10n.nodeLoc_followMutedDescription,
};

String _restrictionTitle(
  BuildContext context,
  Exception? error, {
  String? fallback,
}) {
  final l10n = context.l10n;
  return switch (error) {
    NodeLocApiException(statusCode: 401) ||
    NodeLocApiException(
      statusCode: 403,
      code: 'login_required',
    ) => l10n.network_unauthorized,
    NodeLocApiException(statusCode: 403, code: 'trust_level_too_low') =>
      l10n.nodeLoc_topicTrustLevelRequired,
    NodeLocApiException(statusCode: 403, code: 'members_only') =>
      l10n.nodeLoc_topicMembersOnly,
    NodeLocApiException(code: 'topic_closed') => l10n.nodeLoc_topicClosed,
    NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
    NodeLocApiException(statusCode: 404) =>
      fallback ?? l10n.nodeLoc_topicNotFound,
    _ => fallback ?? l10n.nodeLoc_topicLoadFailed,
  };
}

class _TopicDetailContent extends StatefulWidget {
  const _TopicDetailContent({
    super.key,
    required this.detail,
    required this.controller,
    required this.images,
    required this.videos,
    required this.site,
    this.initialPostNumber,
    this.createTransport,
    required this.onReply,
    required this.onManage,
    required this.onReport,
    required this.reportedPosts,
    required this.reportingPosts,
  });

  final NodeLocTopicDetail detail;
  final NodeLocTopicDetailController controller;
  final NodeLocImages images;
  final NodeLocVideosService videos;
  final NodeLocSiteConfig site;
  final int? initialPostNumber;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;
  final Future<void> Function({int? postNumber}) onReply;
  final Future<void> Function(NodeLocTopicPost post) onManage;
  final Future<void> Function(NodeLocTopicPost post) onReport;
  final Set<int> reportedPosts;
  final Set<int> reportingPosts;

  @override
  State<_TopicDetailContent> createState() => _TopicDetailContentState();
}

class _TopicDetailContentState extends State<_TopicDetailContent>
    with WidgetsBindingObserver {
  final _scrollController = ScrollController();
  final _listController = ListController();
  final _expandedBlockedPosts = <int>{};
  Timer? _readingTimer;
  Timer? _activeWindow;
  bool _observationScheduled = false;
  bool _readingReady = false;
  bool _jumpPending = false;
  ModalRoute<dynamic>? _route;
  bool _tickerEnabled = false;
  bool _foreground = true;
  bool _locating = false;
  NodeLocPostLocation? _location;
  int? _target;
  bool _mergedLocation = false;

  Future<void> _reply({int? postNumber}) =>
      widget.onReply(postNumber: postNumber);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    _listController.addListener(_scheduleObservation);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    final initial =
        widget.initialPostNumber ??
        (widget.controller.signedIn
            ? widget.detail.topic.lastReadPostNumber
            : null);
    if (widget.controller.isMerged) {
      _mergedLocation = true;
      final postNumber = widget.controller.mergedPostNumber;
      if (postNumber == null) {
        _location = NodeLocPostLocation.missing;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_locate(postNumber, merged: true));
        });
      }
    } else if (initial != null && initial > 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_locate(initial));
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncReading();
  }

  @override
  void didUpdateWidget(_TopicDetailContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detail != widget.detail) {
      _readingReady = false;
      _readingTimer?.cancel();
      _readingTimer = null;
      _syncReading();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncReading();
  }

  bool get _canRead =>
      _foreground &&
      _route?.isCurrent == true &&
      !_route!.offstage &&
      _tickerEnabled &&
      !_locating &&
      !_jumpPending &&
      widget.controller.signedIn;

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) _touch();
    return false;
  }

  void _touch() {
    if (!_canRead) return;
    _activeWindow?.cancel();
    _activeWindow = Timer(
      const Duration(minutes: 1),
      () => _activeWindow = null,
    );
  }

  void _syncReading() {
    if (!_canRead) {
      _readingTimer?.cancel();
      _readingTimer = null;
      _readingReady = false;
      _activeWindow?.cancel();
      widget.controller.flushReading();
      return;
    }
    _scheduleObservation();
    if (_readingTimer != null || !_readingReady) return;
    _touch();
    _readingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_canRead) return;
      if (_observeReading()) {
        widget.controller.tickReading(active: _activeWindow?.isActive ?? false);
      }
    });
  }

  void _scheduleObservation() {
    if (_observationScheduled || !_canRead) return;
    _observationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _observationScheduled = false;
      if (mounted && _canRead) _observeReading();
    });
  }

  bool _observeReading() {
    if (!_listController.isAttached || !_scrollController.hasClients) {
      return false;
    }
    final range = _listController.unobstructedVisibleRange;
    final posts = widget.detail.posts;
    if (range == null || range.first >= posts.length) return false;
    final position = _scrollController.position;
    if (!position.hasContentDimensions || position.viewportDimension <= 0) {
      return false;
    }
    widget.controller.observeReading(
      widget.detail,
      range.last.clamp(0, posts.length - 1).toInt(),
      atBottom: position.extentAfter == 0,
    );
    if (!_readingReady) {
      _readingReady = true;
      _syncReading();
    }
    return true;
  }

  Future<void> promptForPost() async {
    final controller = widget.controller;
    final identity = controller.identity;
    final postNumber = await showAppDialog<int>(
      context: context,
      builder: (_) => const _PostNumberDialog(),
    );
    if (!mounted || !identical(identity, controller.identity)) return;
    if (postNumber != null) await _locate(postNumber);
  }

  Future<void> _locate(int postNumber, {bool merged = false}) async {
    if (_locating) return;
    final controller = widget.controller;
    final identity = controller.identity;
    setState(() {
      _locating = true;
      _readingReady = false;
      _target = postNumber;
      _mergedLocation = merged;
      _location = null;
    });
    _syncReading();
    final result = await controller.locatePost(postNumber);
    if (!mounted || !identical(identity, controller.identity)) return;
    setState(() {
      _locating = false;
      _location = result;
      _jumpPending = result == NodeLocPostLocation.found;
    });
    if (result != NodeLocPostLocation.found) {
      _syncReading();
      return;
    }
    // 等待追加的楼层完成布局后，按楼层号对应的列表索引定位。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(identity, controller.identity)) return;
      final index = widget.detail.posts.indexWhere(
        (post) => post.postNumber == postNumber,
      );
      if (index >= 0 &&
          _listController.isAttached &&
          _scrollController.hasClients) {
        _listController.jumpToItem(
          index: index,
          scrollController: _scrollController,
          alignment: 0,
        );
      }
      _jumpPending = false;
      _syncReading();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _activeWindow?.cancel();
    _readingTimer?.cancel();
    _scrollController.dispose();
    _listController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _touch(),
    onPointerMove: (_) => _touch(),
    onPointerHover: (_) => _touch(),
    onPointerSignal: (_) => _touch(),
    child: _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final detail = widget.detail;
    final controller = widget.controller;
    final message = switch (_location) {
      NodeLocPostLocation.failed =>
        _mergedLocation
            ? context.l10n.nodeLoc_mergedLocationLimited
            : context.l10n.nodeLoc_postLocationFailed,
      NodeLocPostLocation.missing =>
        _mergedLocation
            ? context.l10n.nodeLoc_mergedLocationLimited
            : context.l10n.nodeLoc_postLocationMissing,
      _ => controller.isMerged ? context.l10n.nodeLoc_mergedOpened : null,
    };
    return Column(
      children: [
        if (_locating) const M3eLinearProgress(),
        if (controller.followBusy) const M3eLinearProgress(),
        if (controller.followError case final error?)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              [
                _restrictionTitle(
                  context,
                  error,
                  fallback: context.l10n.nodeLoc_followUnconfirmed,
                ),
                if (error is NodeLocApiException) ?error.message,
              ].join('\n'),
            ),
          ),
        if (controller.actionError case final error?)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              [_restrictionTitle(context, error), ?error.message].join('\n'),
            ),
          )
        else if (!controller.permissions.canReply || detail.topic.closed)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(switch ((
              detail.topic.closed,
              controller.permissions.reply,
            )) {
              (true, _) => context.l10n.nodeLoc_topicClosed,
              (_, false) => context.l10n.nodeLoc_topicReplyDenied,
              _ => context.l10n.nodeLoc_topicReplyUnconfirmed,
            }),
          ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(child: Text(message)),
                if (_location == NodeLocPostLocation.failed)
                  TextButton(
                    onPressed: _locating
                        ? null
                        : () => _locate(_target!, merged: _mergedLocation),
                    child: Text(context.l10n.common_retry),
                  ),
              ],
            ),
          ),
        Expanded(
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (notification) {
              _touch();
              _scheduleObservation();
              if (notification.metrics.extentAfter < 300 &&
                  controller.loadMoreError == null &&
                  !_locating) {
                unawaited(controller.loadMore());
              }
              return false;
            },
            child: SuperListView.builder(
              controller: _scrollController,
              listController: _listController,
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: detail.posts.length + 1,
              itemBuilder: (context, index) {
                if (index == detail.posts.length) {
                  if (controller.hasMore &&
                      !controller.isLoadingMore &&
                      controller.loadMoreError == null) {
                    return Center(
                      child: TextButton(
                        onPressed: controller.loadMore,
                        child: Text(context.l10n.nodeLoc_loadMorePosts),
                      ),
                    );
                  }
                  return PagedListFooter(
                    hasMore: controller.hasMore,
                    isLoadingMore: controller.isLoadingMore,
                    isLoadMoreFailed: controller.loadMoreError != null,
                    onRetry: controller.loadMore,
                  );
                }
                final post = detail.posts[index];
                final blockedContentFolded =
                    post.authorBlocked &&
                    !_expandedBlockedPosts.contains(post.id);
                final canReply =
                    controller.permissions.canReply && !detail.topic.closed;
                final bookmarked = controller.signedIn
                    ? post.viewerBookmarked
                    : null;
                final busy = controller.bookmarkBusy(post.id);
                final unconfirmed = controller.bookmarkUnconfirmed(post.id);
                final vote = controller.signedIn ? post.vote : null;
                final canVote = vote != null && controller.canToggleVote(post);
                final accepted = detail.answer?.matches(post) == true;
                final canManageAnswer = controller.canManageAnswer(post);
                return Padding(
                  key: ValueKey(post.id),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (post.author != null || post.authorTitle != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (post.author?.isNotEmpty ?? false)
                                TextButton(
                                  onPressed: () => showNodeLocUserCard(
                                    context,
                                    username: post.author!,
                                    createTransport: widget.createTransport,
                                  ),
                                  child: Text(post.author!),
                                ),
                              NodeLocUserTitle(title: post.displayTitle),
                            ],
                          ),
                        ),
                      if (post.deleted) ...[
                        Text(switch (post.deletedBy) {
                          'author' => context.l10n.nodeLoc_postDeletedByAuthor,
                          'moderator' =>
                            context.l10n.nodeLoc_postDeletedByModerator,
                          _ => context.l10n.common_deleted,
                        }),
                        if (post.deletedBy == 'author' &&
                            controller.signedIn &&
                            (controller.isOwnPost(post) ||
                                detail.permissions.canModerate) &&
                            post.html.isNotEmpty &&
                            !blockedContentFolded)
                          ExpansionTile(
                            title: Text(
                              context.l10n.nodeLoc_deletedPostOriginal,
                            ),
                            children: [
                              // 删除态仅展示接口返回的原文，不创建投票等互动。
                              NodeLocPostContent(
                                html: post.html,
                                images: widget.images,
                                videos: widget.videos,
                                site: widget.site,
                              ),
                            ],
                          ),
                        if ((post.deletedBy == 'author' &&
                                controller.isOwnPost(post)) ||
                            (post.deletedBy == 'moderator' &&
                                detail.permissions.canModerate))
                          TextButton(
                            onPressed: () => widget.onManage(post),
                            child: Text(context.l10n.common_restore),
                          ),
                      ] else if (blockedContentFolded)
                        TextButton(
                          onPressed: () => setState(() {
                            _expandedBlockedPosts.add(post.id);
                          }),
                          child: Text(
                            context.l10n.user_nodeLocBlockedContentExpand,
                          ),
                        )
                      else ...[
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              TextButton(
                                onPressed: () => widget.onManage(post),
                                child: Text(
                                  context.l10n.nodeLoc_postManagement,
                                ),
                              ),
                              if (controller.signedIn &&
                                  post.canReport &&
                                  !widget.reportedPosts.contains(post.id))
                                TextButton(
                                  onPressed:
                                      widget.reportingPosts.contains(post.id)
                                      ? null
                                      : () => widget.onReport(post),
                                  child: Text(context.l10n.post_flagTitle),
                                ),
                              if (canManageAnswer)
                                IconButton(
                                  onPressed: controller.answerBusy
                                      ? null
                                      : () => controller.setAccepted(
                                          post,
                                          accepted: !accepted,
                                        ),
                                  tooltip: accepted
                                      ? context.l10n.post_unacceptSolution
                                      : context.l10n.post_acceptSolution,
                                  icon: Icon(
                                    Symbols.check_circle_rounded,
                                    fill: accepted ? 1 : 0,
                                  ),
                                )
                              else if (accepted)
                                Tooltip(
                                  message: context.l10n.post_solutionAccepted,
                                  child: const Icon(
                                    Symbols.check_circle_rounded,
                                    fill: 1,
                                  ),
                                ),
                              if (vote != null)
                                for (final direction
                                    in NodeLocVoteDirection.values)
                                  _VoteButton(
                                    vote: vote,
                                    direction: direction,
                                    ownPost: controller.isOwnPost(post),
                                    onPressed: canVote
                                        ? () => controller.toggleVote(
                                            post,
                                            direction,
                                          )
                                        : null,
                                  ),
                              if (bookmarked != null && !unconfirmed)
                                IconButton(
                                  onPressed: busy
                                      ? null
                                      : () => controller.toggleBookmark(post),
                                  tooltip: bookmarked
                                      ? context.l10n.bookmark_nodeLocRemove
                                      : context.l10n.bookmark_nodeLocAdd,
                                  icon: Icon(
                                    bookmarked
                                        ? Symbols.bookmark_rounded
                                        : Symbols.bookmark_border_rounded,
                                    fill: bookmarked ? 1 : 0,
                                  ),
                                ),
                              if (canReply)
                                TextButton.icon(
                                  onPressed: () =>
                                      _reply(postNumber: post.postNumber),
                                  icon: const Icon(Symbols.reply_rounded),
                                  label: Text(
                                    context.l10n.nodeLoc_replyPost(
                                      post.postNumber,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (controller.answerError(post.id) case final error?)
                          Text(
                            [
                              context.l10n.nodeLoc_answerUnconfirmed,
                              if (error is NodeLocApiException) ?error.message,
                            ].join('\n'),
                          ),
                        if (controller.voteRetrySeconds(post.id)
                            case final seconds?)
                          Text(context.l10n.nodeLoc_replyRateLimited(seconds))
                        else if (controller.voteError(post.id)
                            case final error?)
                          Text(
                            [
                              if (controller.voteUnconfirmed(post.id))
                                context.l10n.nodeLoc_voteUnconfirmed
                              else
                                context.l10n.nodeLoc_voteFailed,
                              if (error is NodeLocApiException) ?error.message,
                            ].join('\n'),
                          ),
                        if (controller.bookmarkError(post.id) case final error?)
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                [
                                  _restrictionTitle(
                                    context,
                                    error,
                                    fallback:
                                        error is NodeLocApiException &&
                                            error.statusCode == 404
                                        ? context.l10n.network_notFound
                                        : context
                                              .l10n
                                              .bookmark_nodeLocUnconfirmed,
                                  ),
                                  if (error is NodeLocApiException)
                                    ?error.message,
                                ].join('\n'),
                              ),
                              if (unconfirmed)
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => controller.toggleBookmark(post),
                                  child: Text(context.l10n.common_retry),
                                ),
                            ],
                          ),
                        NodeLocPostContent(
                          html: post.html,
                          pollBuilder: (context, node) => NodeLocPollWidget(
                            controller: controller.pollsFor(post.id),
                            name: node.pollName,
                            title: node.title,
                            enabled:
                                post.pollActionable &&
                                !detail.topic.closed &&
                                controller.actionError?.statusCode != 401,
                          ),
                          images: widget.images,
                          videos: widget.videos,
                          site: widget.site,
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _VoteButton extends StatelessWidget {
  const _VoteButton({
    required this.vote,
    required this.direction,
    required this.ownPost,
    required this.onPressed,
  });

  final NodeLocPostVote vote;
  final NodeLocVoteDirection direction;
  final bool ownPost;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final up = direction == NodeLocVoteDirection.up;
    final voted = vote.viewerVote == direction.value;
    final l10n = context.l10n;
    final message = switch ((up, voted)) {
      _ when ownPost => l10n.nodeLoc_voteOwnPost,
      _ when onPressed == null => l10n.nodeLoc_voteUnavailable,
      (true, true) => l10n.nodeLoc_undoUpvote,
      (true, false) => l10n.nodeLoc_upvote,
      (false, true) => l10n.nodeLoc_undoDownvote,
      (false, false) => l10n.nodeLoc_downvote,
    };
    return Tooltip(
      message: message,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(
          up ? AppIcons.thumbUp : AppIcons.thumbDown,
          fill: voted ? 1 : 0,
        ),
        label: Text('${up ? vote.upvotes : vote.downvotes}'),
      ),
    );
  }
}

class _PostNumberDialog extends StatefulWidget {
  const _PostNumberDialog();

  @override
  State<_PostNumberDialog> createState() => _PostNumberDialogState();
}

class _PostNumberDialogState extends State<_PostNumberDialog> {
  final _input = TextEditingController();
  int? get _postNumber {
    final value = int.tryParse(_input.text.trim());
    return value != null && value > 0 ? value : null;
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.nodeLoc_jumpToPost),
    content: TextField(
      controller: _input,
      autofocus: true,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: context.l10n.nodeLoc_postNumber),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) {
        if (_postNumber != null) Navigator.of(context).pop(_postNumber);
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.common_cancel),
      ),
      FilledButton(
        onPressed: _postNumber == null
            ? null
            : () => Navigator.of(context).pop(_postNumber),
        child: Text(context.l10n.common_confirm),
      ),
    ],
  );
}
