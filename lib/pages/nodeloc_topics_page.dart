import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/s.dart';
import '../models/nodeloc_topic.dart';
import '../models/nodeloc_node.dart';
import '../models/nodeloc_tag.dart';
import '../models/nodeloc_search.dart';
import '../providers/preferences_provider.dart';
import '../providers/theme_provider.dart' show sharedPreferencesProvider;
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_topics_controller.dart';
import '../services/nodeloc/nodeloc_topics_service.dart';
import '../widgets/common/paged_list_footer.dart';
import '../widgets/topic/topic_card.dart';
import 'nodeloc_directory_page.dart';
import 'nodeloc_groups_page.dart';
import 'nodeloc_topic_detail_page.dart';
import 'nodeloc_tags_page.dart';
import 'nodeloc_search_page.dart';
import 'nodeloc_notifications_page.dart';
import 'nodeloc_messages_page.dart';
import 'nodeloc_auth_page.dart';
import 'nodeloc_create_topic_page.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';

const _sortPreferenceKey = 'nodeloc_topics_sort';

/// 首页支持最后活动排序和按创建时间排序，并保存用户选择。
class NodeLocTopicsPage extends ConsumerStatefulWidget {
  const NodeLocTopicsPage({
    super.key,
    this.createTransport,
    this.node,
    this.nodeName,
    this.tag,
  });

  final String? node;
  final String? nodeName;
  final String? tag;

  /// 页面关闭创建的 transport，工厂提供的会话由调用方管理。
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  ConsumerState<NodeLocTopicsPage> createState() => _NodeLocTopicsPageState();
}

class _NodeLocTopicsPageState extends ConsumerState<NodeLocTopicsPage> {
  final _scroll = ScrollController();
  NodeLocSession? _ownedSession;
  late NodeLocApiTransport _transport;
  late NodeLocTopicsController _topics;
  String? _acceptLanguage;
  late final SharedPreferences _preferences;
  late NodeLocTopicSort _sort;
  String? _node;
  String? _nodeName;
  String? _tag;

  @override
  void initState() {
    super.initState();
    _node = widget.node;
    _nodeName = widget.nodeName;
    _tag = widget.tag;
    _scroll.addListener(_loadMoreIfNeeded);
    _preferences = ref.read(sharedPreferencesProvider);
    _sort = NodeLocTopicSort.fromString(
      _preferences.getString(_sortPreferenceKey),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _acceptLanguage) _replaceTopics(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocTopicsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node != widget.node ||
        oldWidget.nodeName != widget.nodeName) {
      _node = widget.node;
      _nodeName = widget.nodeName;
      unawaited(_topics.setNode(_node));
    }
    if (oldWidget.tag != widget.tag) {
      _selectTag(widget.tag);
    }
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceTopics(_acceptLanguage!);
    }
  }

  void _replaceTopics(String language) {
    _closeTopics();
    final createTransport = widget.createTransport;
    _transport = createTransport != null
        ? createTransport(language)
        : NodeLocApiTransport(
            acceptLanguage: language,
            session: _ownedSession = NodeLocSession(
              NodeLocSiteConfig.production,
            ),
          );
    _acceptLanguage = language;
    _topics = NodeLocTopicsController(
      NodeLocTopicsService(_transport),
      sort: _sort,
      node: _node,
      tag: _tag,
    );
    unawaited(_topics.refresh());
  }

  void _closeTopics() {
    if (_acceptLanguage == null) return;
    _topics.dispose();
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  void _loadMoreIfNeeded() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 400 &&
        !_topics.isLoading &&
        !_topics.loadMoreFailed) {
      unawaited(_topics.loadMore());
    }
  }

  void _selectNode(String? slug, String? name) {
    _node = slug;
    _nodeName = name;
    unawaited(_topics.setNode(slug));
  }

  Future<void> _chooseNode() async {
    final node = await Navigator.of(context).push<NodeLocNode>(
      InteractionPageRoute(
        builder: (_) => NodeLocDirectoryPage(
          selectNode: true,
          createTransport: widget.createTransport,
        ),
      ),
    );
    if (mounted && node != null) _selectNode(node.slug, node.name);
  }

  void _selectTag(String? tag) {
    _tag = tag;
    unawaited(_topics.setTag(tag));
  }

  Future<void> _chooseTag() async {
    final tag = await Navigator.of(context).push<NodeLocTag>(
      InteractionPageRoute(
        builder: (_) => NodeLocTagsPage(
          node: _node,
          nodeName: _nodeName,
          selectedTag: _tag,
          createTransport: widget.createTransport,
        ),
      ),
    );
    if (mounted && tag != null) _selectTag(tag.name);
  }

  Future<void> _openSearch() async {
    final selection = await Navigator.of(context).push<NodeLocSearchSelection>(
      InteractionPageRoute(
        builder: (_) => NodeLocSearchPage(
          node: _node,
          nodeName: _nodeName,
          createTransport: widget.createTransport,
        ),
      ),
    );
    if (!mounted || selection == null) return;
    final hit = selection.hit;
    if (hit.type == NodeLocSearchType.nodes) {
      _node = hit.nodeSlug;
      _nodeName = hit.title;
      _tag = null;
    } else if (hit.type == NodeLocSearchType.tags) {
      _nodeName = selection.node == _node ? _nodeName : null;
      _node = selection.node;
      _tag = hit.tagName;
    }
    await _topics.setFilters(node: _node, tag: _tag);
  }

  Future<void> _createTopic() async {
    final node = _node;
    if (node == null) return;
    final result = await Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => NodeLocCreateTopicPage(
          node: node,
          nodeName: _nodeName,
          createTransport: widget.createTransport,
        ),
      ),
    );
    if (!mounted || result == null) return;
    await _topics.refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.held
              ? context.l10n.nodeLoc_createTopicHeld
              : context.l10n.nodeLoc_createTopicSuccess,
        ),
      ),
    );
    final topicId = result.topicId;
    if (topicId != null && !result.held) {
      await Navigator.of(context).push<void>(
        InteractionPageRoute(
          builder: (_) => NodeLocTopicDetailPage(
            topicId: topicId,
            createTransport: widget.createTransport,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _closeTopics();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _topics,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(_nodeName ?? _node ?? context.l10n.category_nodeLocTitle),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _tag == null
                        ? null
                        : InputChip(
                            label: Text(_tag!, overflow: TextOverflow.ellipsis),
                            onDeleted: () => _selectTag(null),
                            deleteButtonTooltipMessage:
                                context.l10n.nodeLoc_clearTagFilter,
                          ),
                  ),
                ),
                IconButton(
                  tooltip: context.l10n.group_allGroups,
                  icon: const Icon(Symbols.group_rounded),
                  onPressed: () => Navigator.of(context).push<void>(
                    InteractionPageRoute(
                      builder: (_) => NodeLocGroupsPage(
                        createTransport: widget.createTransport,
                      ),
                    ),
                  ),
                ),
                if (NodeLocAuthScope.maybeOf(context) case final auth?)
                  IconButton(
                    tooltip: context.l10n.auth_nodeLocAccount,
                    icon: const Icon(Symbols.account_circle_rounded),
                    onPressed: () => Navigator.of(context).push<void>(
                      InteractionPageRoute(
                        builder: (_) => NodeLocAuthPage(auth: auth),
                      ),
                    ),
                  ),
                TextButton.icon(
                  icon: const Icon(Symbols.notifications_rounded),
                  label: Text(context.l10n.common_notification),
                  onPressed: () => Navigator.of(context).push<void>(
                    InteractionPageRoute(
                      builder: (_) => NodeLocNotificationsPage(
                        createTransport: widget.createTransport,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (NodeLocAuthScope.maybeOf(context)?.session.scope.userId != null &&
              widget.createTransport != null)
            IconButton(
              tooltip: context.l10n.chat_nodeLocDirects,
              icon: const Icon(Symbols.mail_rounded),
              onPressed: () => Navigator.of(context).push<void>(
                InteractionPageRoute(
                  builder: (_) => NodeLocMessagesPage(
                    createTransport: widget.createTransport!,
                  ),
                ),
              ),
            ),
          if (_node != null &&
              NodeLocAuthScope.maybeOf(context)?.session.scope.userId != null)
            IconButton(
              tooltip: context.l10n.nodeLoc_createTopic,
              icon: const Icon(Symbols.edit_square_rounded),
              onPressed: _createTopic,
            ),
          IconButton(
            tooltip: context.l10n.common_search,
            icon: const Icon(Symbols.search_rounded),
            onPressed: _openSearch,
          ),
          if (_node != null)
            IconButton(
              tooltip: context.l10n.nodeLoc_clearNodeFilter,
              icon: const Icon(Symbols.filter_alt_off_rounded),
              onPressed: () => _selectNode(null, null),
            ),
          SwipeDismissiblePopupMenuButton<NodeLocTopicSort>(
            tooltip: context.l10n.nodeLoc_topicsSortTooltip,
            icon: const Icon(Symbols.sort_rounded),
            initialValue: _topics.sort,
            onSelected: (sort) {
              _sort = sort;
              unawaited(_preferences.setString(_sortPreferenceKey, sort.name));
              unawaited(_topics.setSort(sort));
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: NodeLocTopicSort.activity,
                child: Text(context.l10n.nodeLoc_topicsSortActivity),
              ),
              PopupMenuItem(
                value: NodeLocTopicSort.fresh,
                child: Text(context.l10n.nodeLoc_topicsSortFresh),
              ),
            ],
          ),
          IconButton(
            tooltip: context.l10n.nodeLoc_browseTags,
            icon: const Icon(Symbols.tag_rounded),
            onPressed: _chooseTag,
          ),
          IconButton(
            tooltip: context.l10n.category_searchNodes,
            icon: const Icon(Symbols.account_tree_rounded),
            onPressed: _chooseNode,
          ),
          IconButton(
            tooltip: context.l10n.common_refresh,
            icon: const Icon(Symbols.refresh_rounded),
            onPressed: _topics.isLoading ? null : _topics.refresh,
          ),
        ],
      ),
      body: SafeArea(
        child: M3eRefreshIndicator(
          onRefresh: _topics.refresh,
          child: AppLoadingSwitcher(
            identity: _topics.identity,
            loading: _topics.isLoading,
            loadingBuilder: (_) =>
                const Center(child: LoadingSpinner.standard()),
            child: _buildResults(context),
          ),
        ),
      ),
    ),
  );

  Widget _buildResults(BuildContext context) {
    // 首屏不足一屏时继续消费游标，分页失败后等待用户重试。
    final controller = _topics;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(controller, _topics)) _loadMoreIfNeeded();
    });
    final Widget? placeholder = _topics.initialFailed
        ? AppEmptyState(
            icon: const Icon(Symbols.error_outline_rounded),
            title: switch (_topics.error) {
              NodeLocApiException(statusCode: 404) when _node != null =>
                context.l10n.category_nodeNotFound,
              NodeLocApiException(statusCode: 403) when _node != null =>
                context.l10n.category_nodeAccessDenied,
              _ => context.l10n.common_loadFailed,
            },
            message: switch (_topics.error) {
              NodeLocApiException(:final message) => message,
              _ => null,
            },
            action: FilledButton(
              onPressed: _topics.refresh,
              child: Text(context.l10n.common_retry),
            ),
          )
        : _topics.topics.isEmpty && !_topics.hasMore
        ? AppEmptyState(
            icon: const Icon(Symbols.article_rounded),
            title: context.l10n.topics_noTopics,
          )
        : null;
    return CustomScrollView(
      key: ObjectKey(_topics.identity),
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (placeholder != null)
          SliverFillRemaining(hasScrollBody: false, child: placeholder)
        else ...[
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverList.builder(
              itemCount: _topics.topics.length,
              itemBuilder: (context, index) {
                final topic = _topics.topics[index];
                return _TopicCard(
                  key: ValueKey(topic.id),
                  topic: topic,
                  onTap: () => Navigator.of(context).push(
                    InteractionPageRoute(
                      builder: (_) => NodeLocTopicDetailPage(
                        topicId: topic.id,
                        createTransport: widget.createTransport,
                      ),
                    ),
                  ),
                  onNodeTap: topic.nodeSlug == null
                      ? null
                      : () => _selectNode(topic.nodeSlug, topic.nodeName),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: PagedListFooter(
              hasMore: _topics.hasMore,
              isLoadingMore: _topics.isLoadingMore,
              isLoadMoreFailed: _topics.loadMoreFailed,
              onRetry: _topics.loadMore,
            ),
          ),
        ],
      ],
    );
  }
}

class _TopicCard extends ConsumerWidget {
  const _TopicCard({
    super.key,
    required this.topic,
    this.onNodeTap,
    this.onTap,
  });

  final NodeLocTopic topic;
  final VoidCallback? onNodeTap;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(
      preferencesProvider.select((p) => p.topicCardStyle),
    );
    final fontScale = ref.watch(
      preferencesProvider.select((p) => p.contentFontScale),
    );
    final cardTopic = topic.toCardTopic();
    final isFullyRead =
        topic.unreadCount == 0 && topic.lastReadPostNumber != null;
    final excerpt = topic.excerpt?.trim() ?? '';
    return TopicCard(
      topic: cardTopic,
      categoryMap: const {},
      categoryName: topic.nodeName ?? topic.nodeSlug,
      onCategoryTap: onNodeTap,
      onTap: onTap,
      // 列表摘要直接展示，避免旧站摘要缓存和首帖补取参与 NodeLoc 首页。
      middleWidget: style.showExcerpt && excerpt.isNotEmpty
          ? Text(
              excerpt,
              maxLines: style.maxCollapsedLines,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 13 * fontScale,
                height: 1.45,
                color: Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: isFullyRead ? 0.7 : 1),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
