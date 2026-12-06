import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_search.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_search_controller.dart';
import '../services/nodeloc/nodeloc_search_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/common/paged_list_footer.dart';
import 'nodeloc_topic_detail_page.dart';
import 'nodeloc_user_profile_page.dart';

/// 返回结果时保留搜索范围，避免全站标签又被调用页的旧节点限制。
class NodeLocSearchSelection {
  const NodeLocSearchSelection(this.hit, {this.node});

  final NodeLocSearchHit hit;
  final String? node;
}

/// 节点和标签结果返回调用页，由主题列表接续对应筛选。
class NodeLocSearchPage extends StatefulWidget {
  const NodeLocSearchPage({
    super.key,
    this.node,
    this.nodeName,
    this.createTransport,
  });

  final String? node;
  final String? nodeName;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocSearchPage> createState() => _NodeLocSearchPageState();
}

class _NodeLocSearchPageState extends State<NodeLocSearchPage> {
  final _input = TextEditingController();
  NodeLocSession? _ownedSession;
  late NodeLocApiTransport _transport;
  late NodeLocSearchController _search;
  String? _language;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (_language != language) _replaceSearch(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceSearch(_language!);
    }
    if (oldWidget.node != widget.node) {
      unawaited(_search.setNode(widget.node));
    }
  }

  void _replaceSearch(String language) {
    final type = _language == null ? NodeLocSearchType.all : _search.type;
    final node = _language == null ? widget.node : _search.node;
    final submitted = _language != null && _search.submitted;
    _closeSearch();
    _transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _language = language;
    _search = NodeLocSearchController(
      NodeLocSearchService(_transport),
      node: node,
    );
    // 先恢复类型，再恢复输入，避免初始化时发出重复请求。
    unawaited(_search.setType(type));
    _search.setQuery(_input.text);
    if (submitted) unawaited(_search.submit());
  }

  void _closeSearch() {
    if (_language == null) return;
    _search.dispose();
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  @override
  void dispose() {
    _closeSearch();
    _input.dispose();
    super.dispose();
  }

  void _submit([String? query]) {
    if (query != null) {
      _input.text = query;
      _search.setQuery(query);
    }
    FocusScope.of(context).unfocus();
    unawaited(_search.submit());
  }

  void _openHit(NodeLocSearchHit hit) {
    final topicId = hit.topicId;
    if (topicId != null) {
      unawaited(
        Navigator.of(context).push<void>(
          InteractionPageRoute(
            builder: (_) => NodeLocTopicDetailPage(
              topicId: topicId,
              initialPostNumber: hit.postNumber,
              createTransport: widget.createTransport,
            ),
          ),
        ),
      );
    } else if (hit.type == NodeLocSearchType.users && hit.username != null) {
      unawaited(
        Navigator.of(context).push<void>(
          InteractionPageRoute(
            builder: (_) => NodeLocUserProfilePage(
              username: hit.username!,
              createTransport: widget.createTransport,
            ),
          ),
        ),
      );
    } else if (hit.type == NodeLocSearchType.nodes ||
        hit.type == NodeLocSearchType.tags) {
      Navigator.of(context)
          .pop(NodeLocSearchSelection(hit, node: _search.node));
    }
  }

  String _typeLabel(NodeLocSearchType type) => switch (type) {
    NodeLocSearchType.all => context.l10n.search_nodeLocPreview,
    NodeLocSearchType.topics => context.l10n.search_nodeLocTopics,
    NodeLocSearchType.posts => context.l10n.search_nodeLocPosts,
    NodeLocSearchType.users => context.l10n.search_users,
    NodeLocSearchType.nodes => context.l10n.search_nodeLocNodes,
    NodeLocSearchType.tags => context.l10n.search_tags,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _search,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(title: Text(context.l10n.common_search)),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: InputFieldShell(
                child: TextField(
                  controller: _input,
                  onChanged: _search.setQuery,
                  onSubmitted: (_) => _submit(),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: context.l10n.search_emptyHint,
                    prefixIcon: IconButton(
                      tooltip: context.l10n.common_search,
                      onPressed: _search.retryAfterSeconds > 0
                          ? null
                          : () => _submit(),
                      icon: const Icon(Symbols.search_rounded),
                    ),
                    suffixIcon: _input.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: context.l10n.common_clear,
                            onPressed: () {
                              _input.clear();
                              _search.setQuery('');
                            },
                            icon: const Icon(Symbols.close_rounded),
                          ),
                  ).withoutBorder(),
                ),
              ),
            ),
            if (_search.node != null)
              InputChip(
                label: Text(widget.nodeName ?? _search.node!),
                onDeleted: () => unawaited(_search.setNode(null)),
                deleteButtonTooltipMessage:
                    context.l10n.nodeLoc_clearNodeFilter,
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 8,
                children: [
                  for (final type in NodeLocSearchType.values)
                    ChoiceChip(
                      key: ValueKey('search-type-${type.name}'),
                      label: Text(_typeLabel(type)),
                      selected: _search.type == type,
                      onSelected: (_) => unawaited(_search.setType(type)),
                    ),
                ],
              ),
            ),
            if (_search.retryAfterSeconds > 0)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.l10n.search_nodeLocRetryAfter(
                    _search.retryAfterSeconds,
                  ),
                ),
              ),
            if (_search.isSuggesting) const M3eLinearProgress(),
            Expanded(
              child: M3eRefreshIndicator(
                onRefresh: _search.refresh,
                child: AppLoadingSwitcher(
                  identity: _search.identity,
                  loading: _search.isLoading,
                  loadingBuilder: (_) =>
                      const Center(child: LoadingSpinner.standard()),
                  child: _results(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _hitTile(NodeLocSearchHit hit) => ListTile(
    key: ValueKey('search-hit-${hit.key}'),
    title: Text(hit.title),
    subtitle: hit.subtitle == null ? null : Text(hit.subtitle!),
    onTap: () => _openHit(hit),
  );

  Widget _results() {
    final suggestions = _search.suggestions;
    final groups = _search.submitted ? _search.groups : suggestions?.groups;
    final queries = _search.submitted ? <String>[] : suggestions?.queries ?? [];
    final hasResults = groups?.values.any((hits) => hits.isNotEmpty) ?? false;
    final error = _search.error;
    final Widget? placeholder = error != null
        ? AppEmptyState(
            icon: const Icon(Symbols.error_outline_rounded),
            title: context.l10n.search_error,
            message: error is NodeLocApiException ? error.message : null,
            action: FilledButton(
              onPressed: _search.retryAfterSeconds > 0 ? null : _search.submit,
              child: Text(context.l10n.common_retry),
            ),
          )
        : !hasResults && queries.isEmpty
        ? AppEmptyState(
            icon: const Icon(Symbols.search_rounded),
            title: _search.submitted
                ? context.l10n.search_noResults
                : context.l10n.search_emptyHint,
          )
        : null;
    return CustomScrollView(
      key: ObjectKey(_search.identity),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (placeholder != null)
          SliverFillRemaining(hasScrollBody: false, child: placeholder)
        else ...[
          if (!_search.submitted)
            SliverToBoxAdapter(
              child: ListTile(
                title: Text(context.l10n.search_nodeLocSuggestions),
              ),
            ),
          SliverList.builder(
            itemCount: queries.length,
            itemBuilder: (context, index) => ListTile(
              leading: const Icon(Symbols.search_rounded),
              title: Text(queries[index]),
              onTap: () => _submit(queries[index]),
            ),
          ),
          for (final type in NodeLocSearchType.values)
            if ((groups?[type]?.isNotEmpty ?? false) &&
                (!_search.submitted ||
                    _search.type == NodeLocSearchType.all ||
                    _search.type == type)) ...[
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text(_typeLabel(type)),
                  trailing:
                      _search.submitted && _search.type == NodeLocSearchType.all
                      ? TextButton(
                          key: ValueKey('search-more-${type.name}'),
                          onPressed: () => unawaited(_search.setType(type)),
                          child: Text(context.l10n.common_searchMore),
                        )
                      : null,
                ),
              ),
              SliverList.builder(
                itemCount: groups![type]!.length,
                itemBuilder: (_, index) => _hitTile(groups[type]![index]),
              ),
            ],
        ],
        if (_search.submitted &&
            error == null &&
            _search.type != NodeLocSearchType.all) ...[
          if (_search.hasMore &&
              !_search.isLoadingMore &&
              _search.loadMoreError == null)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton(
                  key: const ValueKey('search-load-more'),
                  onPressed: _search.retryAfterSeconds > 0
                      ? null
                      : _search.loadMore,
                  child: Text(context.l10n.common_searchMore),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: PagedListFooter(
              hasMore: _search.hasMore,
              isLoadingMore: _search.isLoadingMore,
              isLoadMoreFailed: _search.loadMoreError != null,
              onRetry: () => unawaited(_search.loadMore()),
            ),
          ),
        ],
      ],
    );
  }
}
