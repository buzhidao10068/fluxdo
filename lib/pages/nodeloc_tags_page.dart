import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_tags_controller.dart';
import '../services/nodeloc/nodeloc_tags_service.dart';
import '../services/toast_service.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';

/// 浏览全站或当前节点的标签，选择后返回单个标签用于主题筛选。
class NodeLocTagsPage extends StatefulWidget {
  const NodeLocTagsPage({
    super.key,
    this.node,
    this.nodeName,
    this.selectedTag,
    this.createTransport,
  });

  final String? node;
  final String? nodeName;
  final String? selectedTag;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocTagsPage> createState() => _NodeLocTagsPageState();
}

class _NodeLocTagsPageState extends State<NodeLocTagsPage> {
  final _search = TextEditingController();
  NodeLocSession? _ownedSession;
  late NodeLocApiTransport _transport;
  late NodeLocTagsController _tags;
  String? _acceptLanguage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _acceptLanguage) _replaceTags(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocTagsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node != widget.node ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceTags(_acceptLanguage!);
    }
  }

  void _replaceTags(String language) {
    _closeTags();
    final createTransport = widget.createTransport;
    final auth = NodeLocAuthScope.maybeOf(context);
    _transport = auth != null
        ? auth.createTransport(auth.session, language)
        : createTransport != null
        ? createTransport(language)
        : NodeLocApiTransport(
            acceptLanguage: language,
            session: _ownedSession = NodeLocSession(
              NodeLocSiteConfig.production,
            ),
          );
    _acceptLanguage = language;
    _tags = NodeLocTagsController(
      NodeLocTagsService(_transport),
      node: widget.node,
    );
    _tags.setQuery(_search.text);
    unawaited(_tags.refresh());
  }

  Future<void> _setFollowing(String name, bool following) async {
    final tags = _tags;
    await tags.setFollowing(name, following);
    if (!mounted || !identical(tags, _tags)) return;
    final error = tags.followError(name);
    if (error == null) return;
    final message = error is NodeLocApiException
        ? error.message ?? context.l10n.tag_followFailed
        : context.l10n.tag_followFailed;
    ToastService.showError(message);
  }

  void _closeTags() {
    if (_acceptLanguage == null) return;
    _tags.dispose();
    _transport.close(force: true);
    _ownedSession?.dispose();
    _ownedSession = null;
  }

  @override
  void dispose() {
    _closeTags();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _tags,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(
          widget.node == null
              ? context.l10n.search_tags
              : context.l10n.nodeLoc_nodeTags(widget.nodeName ?? widget.node!),
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.common_refresh,
            onPressed: _tags.isLoading ? null : _tags.refresh,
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
                    onChanged: _tags.setQuery,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: context.l10n.tag_searchHint,
                      prefixIcon: const Icon(Symbols.search_rounded),
                      suffixIcon: value.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: context.l10n.common_clear,
                              onPressed: () {
                                _search.clear();
                                _tags.setQuery('');
                              },
                              icon: const Icon(Symbols.close_rounded),
                            ),
                    ).withoutBorder(),
                  ),
                ),
              ),
            ),
            Expanded(
              child: M3eRefreshIndicator(
                onRefresh: _tags.refresh,
                child: AppLoadingSwitcher(
                  identity: _tags.identity,
                  loading: _tags.isLoading,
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
    final error = _tags.error;
    final Widget? placeholder = error != null
        ? AppEmptyState(
            icon: const Icon(Symbols.error_outline_rounded),
            title: context.l10n.common_loadFailed,
            message: error is NodeLocApiException ? error.message : null,
            action: FilledButton(
              onPressed: _tags.refresh,
              child: Text(context.l10n.common_retry),
            ),
          )
        : _tags.tags.isEmpty
        ? AppEmptyState(
            icon: const Icon(Symbols.search_off_rounded),
            title: context.l10n.tag_noTagsFound,
          )
        : null;
    return CustomScrollView(
      key: ObjectKey(_tags.identity),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (placeholder != null)
          SliverFillRemaining(hasScrollBody: false, child: placeholder)
        else
          SliverList.builder(
            itemCount: _tags.tags.length,
            itemBuilder: (context, index) {
              final tag = _tags.tags[index];
              final count = tag.topicCount;
              final following = _tags.following(tag.name);
              final followStatus = following == null
                  ? context.l10n.tag_followUnknown
                  : following
                  ? context.l10n.tag_following
                  : context.l10n.tag_notFollowing;
              return ListTile(
                key: ValueKey(tag.name),
                title: Text(tag.name),
                subtitle: count == null
                    ? null
                    : Text(context.l10n.tag_topicCount(count)),
                selected: tag.name == widget.selectedTag,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (tag.name == widget.selectedTag)
                      const Icon(Symbols.check_rounded),
                    if (_tags.canFollow)
                      SwipeDismissiblePopupMenuButton<bool>(
                        tooltip:
                            '${context.l10n.tag_followAction}：$followStatus',
                        enabled: !_tags.isFollowingPending(tag.name),
                        onSelected: (value) =>
                            unawaited(_setFollowing(tag.name, value)),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            enabled: false,
                            child: Text(followStatus),
                          ),
                          CheckedPopupMenuItem(
                            value: true,
                            checked: following == true,
                            child: Text(context.l10n.tag_follow),
                          ),
                          CheckedPopupMenuItem(
                            value: false,
                            checked: following == false,
                            child: Text(context.l10n.tag_unfollow),
                          ),
                        ],
                        icon: const Icon(Symbols.more_vert_rounded),
                      ),
                  ],
                ),
                onTap: () => Navigator.of(context).pop(tag),
              );
            },
          ),
      ],
    );
  }
}
