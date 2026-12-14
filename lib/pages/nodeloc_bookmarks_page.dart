import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_bookmark.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_bookmarks_controller.dart';
import '../services/nodeloc/nodeloc_bookmarks_service.dart';
import '../widgets/common/paged_list_footer.dart';
import 'nodeloc_topic_detail_page.dart';

class NodeLocBookmarksPage extends StatefulWidget {
  const NodeLocBookmarksPage({super.key, required this.createTransport});

  final NodeLocApiTransport Function(String language) createTransport;

  @override
  State<NodeLocBookmarksPage> createState() => _NodeLocBookmarksPageState();
}

class _NodeLocBookmarksPageState extends State<NodeLocBookmarksPage> {
  String? _language;
  late NodeLocApiTransport _transport;
  late NodeLocBookmarksController _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (_language != language) _replaceController(language);
  }

  @override
  void didUpdateWidget(NodeLocBookmarksPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport) {
      _replaceController(_language!);
    }
  }

  void _replaceController(String language) {
    if (_language != null) _closeController();
    _language = language;
    _transport = widget.createTransport(language);
    _controller = NodeLocBookmarksController(
      NodeLocBookmarksService(_transport),
    )..refresh();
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

  Future<void> _open(NodeLocBookmark item) async {
    final identity = _controller.identity;
    await Navigator.of(context).push<void>(
      InteractionPageRoute(
        builder: (_) => NodeLocTopicDetailPage(
          topicId: item.topicId,
          initialPostNumber: item.postNumber,
          createTransport: widget.createTransport,
        ),
      ),
    );
    if (mounted && identical(identity, _controller.identity)) {
      await _controller.refresh();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: PageBackgroundScope.contentColor(
      context,
      Theme.of(context).scaffoldBackgroundColor,
    ),
    appBar: AppBar(title: Text(context.l10n.bookmark_nodeLocTitle)),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => M3eRefreshIndicator(
          onRefresh: _controller.refresh,
          child: AppLoadingSwitcher(
            identity: _controller.identity,
            loading: _controller.isLoading,
            loadingBuilder: (_) =>
                const Center(child: LoadingSpinner.standard()),
            child: _results(),
          ),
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
        if (items.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppEmptyState(
              icon: const Icon(Symbols.bookmark_rounded),
              title: _controller.requiresLogin
                  ? l10n.network_unauthorized
                  : switch (error) {
                      null => l10n.bookmark_nodeLocEmpty,
                      NodeLocApiException(statusCode: 401) =>
                        l10n.network_unauthorized,
                      NodeLocApiException(statusCode: 403) =>
                        l10n.network_forbidden,
                      _ => l10n.common_loadFailed,
                    },
              message: error is NodeLocApiException ? error.message : null,
              action: error == null
                  ? null
                  : FilledButton(
                      onPressed: _controller.refresh,
                      child: Text(l10n.common_retry),
                    ),
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return ListTile(
                key: ValueKey(item.id),
                title: Text(item.topicTitle),
                subtitle: Text('${item.author} · #${item.postNumber}'),
                onTap: () => _open(item),
              );
            },
          ),
          SliverToBoxAdapter(
            child:
                _controller.hasMore &&
                    !_controller.isLoadingMore &&
                    error == null
                ? TextButton(
                    onPressed: _controller.loadMore,
                    child: Text(l10n.bookmark_nodeLocMore),
                  )
                : PagedListFooter(
                    hasMore: _controller.hasMore,
                    isLoadingMore: _controller.isLoadingMore,
                    isLoadMoreFailed: error != null,
                    onRetry: _controller.loadMore,
                  ),
          ),
        ],
      ],
    );
  }
}
