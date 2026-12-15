import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_history.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_history_controller.dart';
import '../services/nodeloc/nodeloc_history_service.dart';
import '../utils/dialog_utils.dart';
import '../utils/time_utils.dart';
import '../widgets/common/paged_list_footer.dart';
import 'nodeloc_node_detail_page.dart';
import 'nodeloc_topic_detail_page.dart';

class NodeLocHistoryPage extends StatefulWidget {
  const NodeLocHistoryPage({super.key, required this.createTransport});

  final NodeLocApiTransport Function(String language) createTransport;

  @override
  State<NodeLocHistoryPage> createState() => _NodeLocHistoryPageState();
}

class _NodeLocHistoryPageState extends State<NodeLocHistoryPage> {
  String? _language;
  late NodeLocApiTransport _transport;
  late NodeLocHistoryController _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (_language != language) _replaceController(language);
  }

  @override
  void didUpdateWidget(NodeLocHistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceController(_language!);
    }
  }

  void _replaceController(String language) {
    if (_language != null) _closeController();
    _language = language;
    _transport = widget.createTransport(language);
    _controller = NodeLocHistoryController(NodeLocHistoryService(_transport))
      ..refresh();
  }

  void _closeController() {
    _controller.dispose();
    _transport.close(force: true);
  }

  @override
  void dispose() {
    _closeController();
    super.dispose();
  }

  Future<void> _open(NodeLocHistoryItem item) async {
    final identity = _controller.identity;
    await Navigator.of(context).push<void>(
      InteractionPageRoute(
        builder: (_) => item.nodeSlug != null
            ? NodeLocNodeDetailPage(
                slug: item.nodeSlug!,
                createTransport: widget.createTransport,
              )
            : NodeLocTopicDetailPage(
                topicId: item.topicId!,
                createTransport: widget.createTransport,
              ),
      ),
    );
    if (mounted && identical(identity, _controller.identity)) {
      await _controller.refresh();
    }
  }

  Future<void> _confirmRemoval(NodeLocHistoryItem? item) async {
    final identity = _controller.identity;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final l10n = dialogContext.l10n;
        return AlertDialog(
          content: Text(
            item == null
                ? l10n.browsingHistory_clearConfirm
                : l10n.browsingHistory_deleteConfirm,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l10n.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                item == null ? l10n.common_clear : l10n.common_delete,
              ),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true || identity != _controller.identity) {
      return;
    }
    if (item == null) {
      await _controller.clear();
    } else {
      await _controller.remove(item);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(context.l10n.browsingHistory_title),
        actions: [
          if (_controller.items.isNotEmpty)
            IconButton(
              tooltip: context.l10n.myBrowser_clearHistory,
              icon: const Icon(Symbols.delete_sweep_rounded),
              onPressed: _controller.canInteract
                  ? () => _confirmRemoval(null)
                  : null,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_controller.hasUndo)
              ListTile(
                title: Text(context.l10n.common_deleted),
                trailing: TextButton(
                  onPressed: _controller.canUndo ? _controller.undo : null,
                  child: Text(context.l10n.common_undo),
                ),
              ),
            if (_controller.rateLimited && _controller.hasPage)
              ListTile(title: Text(context.l10n.network_rateLimited)),
            Expanded(
              child: M3eRefreshIndicator(
                onRefresh: _controller.refresh,
                child: AppLoadingSwitcher(
                  identity: _controller.identity,
                  loading: _controller.loading,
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

  Widget _results() {
    final items = _controller.items;
    final error = _controller.error;
    final l10n = context.l10n;
    return CustomScrollView(
      key: ObjectKey(_controller.identity),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (_controller.writeFailed && !_controller.rateLimited)
          SliverToBoxAdapter(
            child: ListTile(title: Text(l10n.auth_nodeLocRequestFailed)),
          ),
        if (_controller.paused)
          SliverToBoxAdapter(
            child: ListTile(title: Text(l10n.browsingHistory_paused)),
          ),
        if (_controller.retentionDays case final days?)
          SliverToBoxAdapter(
            child: ListTile(title: Text(l10n.browsingHistory_retention(days))),
          ),
        if (items.isEmpty && !_controller.hasMore)
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppEmptyState(
              icon: const Icon(Symbols.history_rounded),
              title: switch (error) {
                _ when _controller.requiresLogin => l10n.network_unauthorized,
                _ when _controller.hasPage => l10n.browsingHistory_empty,
                _ when _controller.rateLimited => l10n.network_rateLimited,
                NodeLocApiException(statusCode: 401) =>
                  l10n.network_unauthorized,
                NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
                _ => l10n.common_loadFailed,
              },
              action: !_controller.hasPage && _controller.canInteract
                  ? FilledButton(
                      onPressed: _controller.refresh,
                      child: Text(l10n.common_retry),
                    )
                  : null,
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final available = item.topicId != null || item.nodeSlug != null;
              final time = TimeUtils.formatDetailTime(item.viewedAt);
              return ListTile(
                key: ValueKey(item.id),
                title: Text(item.title ?? l10n.browsingHistory_unavailable),
                subtitle: Text(
                  item.nodeSlug == null
                      ? time
                      : '${l10n.category_nodeDetailTitle} · $time',
                ),
                onTap: available && _controller.canInteract
                    ? () => _open(item)
                    : null,
                trailing: IconButton(
                  tooltip: l10n.common_delete,
                  onPressed: _controller.canInteract
                      ? () => _confirmRemoval(item)
                      : null,
                  icon: const Icon(Symbols.delete_rounded),
                ),
              );
            },
          ),
          if (!_controller.rateLimited)
            SliverToBoxAdapter(
              child:
                  _controller.hasMore &&
                      !_controller.loadingMore &&
                      error == null
                  ? TextButton(
                      onPressed: _controller.canInteract
                          ? _controller.loadMore
                          : null,
                      child: Text(l10n.browsingHistory_more),
                    )
                  : PagedListFooter(
                      hasMore: _controller.hasMore,
                      isLoadingMore: _controller.loadingMore,
                      isLoadMoreFailed: error != null,
                      onRetry: _controller.loadMore,
                    ),
            ),
        ],
      ],
    );
  }
}
