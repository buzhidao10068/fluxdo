import 'dart:async';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_node.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_directory_controller.dart';
import '../services/nodeloc/nodeloc_nodes_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/common/paged_list_footer.dart';
import 'nodeloc_node_detail_page.dart';

/// 首版首页：匿名浏览和搜索 NodeLoc 节点目录。
class NodeLocDirectoryPage extends StatefulWidget {
  const NodeLocDirectoryPage({
    super.key,
    this.createTransport,
    this.selectNode = false,
  });

  final bool selectNode;

  /// 页面关闭创建的 transport；若工厂为 transport 提供会话，会话由调用方管理。
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocDirectoryPage> createState() => _NodeLocDirectoryPageState();
}

class _NodeLocDirectoryPageState extends State<NodeLocDirectoryPage> {
  final _search = TextEditingController();
  NodeLocSession? _ownedSession;
  late NodeLocApiTransport _transport;
  late NodeLocDirectoryController _directory;
  String? _acceptLanguage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _acceptLanguage) _replaceDirectory(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocDirectoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceDirectory(_acceptLanguage!);
    }
  }

  void _replaceDirectory(String acceptLanguage) {
    _closeDirectory();
    final createTransport = widget.createTransport;
    _transport = createTransport != null
        ? createTransport(acceptLanguage)
        : NodeLocApiTransport(
            acceptLanguage: acceptLanguage,
            session: _ownedSession = NodeLocSession(
              NodeLocSiteConfig.production,
            ),
          );
    _acceptLanguage = acceptLanguage;
    _directory = NodeLocDirectoryController(NodeLocNodesService(_transport));
    _directory.setQuery(_search.text);
    unawaited(_directory.refresh());
  }

  void _closeDirectory() {
    if (_acceptLanguage == null) return;
    _directory.dispose();
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  @override
  void dispose() {
    _closeDirectory();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _directory,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(context.l10n.category_nodeLocTitle),
        actions: [
          IconButton(
            onPressed: _directory.isLoading ? null : _directory.refresh,
            tooltip: context.l10n.common_refresh,
            icon: const Icon(Symbols.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: InputFieldShell(
                child: ValueListenableBuilder(
                  valueListenable: _search,
                  builder: (context, value, _) => TextField(
                    controller: _search,
                    onChanged: _directory.setQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: context.l10n.category_searchNodes,
                      prefixIcon: const Icon(Symbols.search_rounded),
                      suffixIcon: value.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _search.clear();
                                _directory.setQuery('');
                              },
                              tooltip: context.l10n.common_clear,
                              icon: const Icon(Symbols.close_rounded),
                            ),
                    ).withoutBorder(),
                  ),
                ),
              ),
            ),
            Expanded(
              child: M3eRefreshIndicator(
                onRefresh: _directory.refresh,
                child: AppLoadingSwitcher(
                  identity: _directory.identity,
                  loading: _directory.isLoading,
                  loadingBuilder: (_) =>
                      const Center(child: LoadingSpinner.standard()),
                  child: _buildResults(context),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildResults(BuildContext context) {
    final entries = _directory.entries;
    final hasMore = _directory.hasMore;
    final isLoadingMore = _directory.isLoadingMore;
    final loadMoreFailed = _directory.loadMoreFailed;
    final Widget? placeholder = _directory.initialFailed
        ? AppEmptyState(
            icon: const Icon(Symbols.error_outline_rounded),
            title: context.l10n.common_loadFailed,
            action: FilledButton(
              onPressed: _directory.refresh,
              child: Text(context.l10n.common_retry),
            ),
          )
        : entries.isEmpty && !hasMore
        ? AppEmptyState(
            icon: const Icon(Symbols.search_off_rounded),
            title: context.l10n.category_noNodesFound,
          )
        : null;
    return CustomScrollView(
      key: ObjectKey(_directory.identity),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (placeholder != null)
          SliverFillRemaining(hasScrollBody: false, child: placeholder)
        else ...[
          SliverList.builder(
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final (node: node, depth: depth) = entries[index];
              return ListTile(
                key: ValueKey(node.id),
                contentPadding: EdgeInsetsDirectional.only(
                  start: 16.0 + math.min(depth, 4) * 16.0,
                  end: 16,
                ),
                title: Text(node.name),
                subtitle: Text(node.slug),
                onTap: () => widget.selectNode
                    ? Navigator.of(context).pop(node)
                    : _openNode(context, node),
                trailing: widget.selectNode
                    ? IconButton(
                        tooltip: context.l10n.category_nodeDetailTitle,
                        icon: const Icon(Symbols.info_rounded),
                        onPressed: () => _openNode(context, node),
                      )
                    : null,
              );
            },
          ),
          SliverToBoxAdapter(
            child: hasMore && !isLoadingMore && !loadMoreFailed
                ? Center(
                    child: TextButton(
                      onPressed: _directory.loadMore,
                      child: Text(context.l10n.category_loadMoreNodes),
                    ),
                  )
                : PagedListFooter(
                    hasMore: hasMore,
                    isLoadingMore: isLoadingMore,
                    isLoadMoreFailed: loadMoreFailed,
                    onRetry: _directory.loadMore,
                  ),
          ),
        ],
      ],
    );
  }

  void _openNode(BuildContext context, NodeLocNode node) {
    Navigator.of(context).push(
      InteractionPageRoute(
        builder: (_) => NodeLocNodeDetailPage(
          slug: node.slug,
          createTransport: widget.createTransport,
        ),
      ),
    );
  }
}
