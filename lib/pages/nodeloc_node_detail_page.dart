import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_node_detail.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_node_detail_controller.dart';
import '../services/nodeloc/nodeloc_nodes_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import 'nodeloc_topics_page.dart';

/// 按节点 slug 读取详情、规则和当前读者权限。
class NodeLocNodeDetailPage extends StatefulWidget {
  const NodeLocNodeDetailPage({
    super.key,
    required this.slug,
    this.createTransport,
  });

  final String slug;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocNodeDetailPage> createState() => _NodeLocNodeDetailPageState();
}

class _NodeLocNodeDetailPageState extends State<NodeLocNodeDetailPage> {
  NodeLocSession? _ownedSession;
  NodeLocApiTransport? _transport;
  NodeLocNodeDetailController? _controller;
  String? _acceptLanguage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _acceptLanguage) _replaceController(language);
  }

  @override
  void didUpdateWidget(covariant NodeLocNodeDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slug != widget.slug ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceController(_acceptLanguage!);
    }
  }

  void _replaceController(String language) {
    _closeController();
    final transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _transport = transport;
    _controller = NodeLocNodeDetailController(
      NodeLocNodesService(transport),
      widget.slug,
    )..refresh();
    _acceptLanguage = language;
  }

  void _closeController() {
    _controller?.dispose();
    _controller = null;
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
      final detail = controller.detail;
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(
          title: Text(
            detail?.node.name ?? context.l10n.category_nodeDetailTitle,
          ),
          actions: [
            IconButton(
              tooltip: context.l10n.nodeLoc_nodeTopics,
              icon: const Icon(Symbols.article_rounded),
              onPressed: () => Navigator.of(context).push(
                InteractionPageRoute(
                  builder: (_) => NodeLocTopicsPage(
                    node: widget.slug,
                    nodeName: detail?.node.name,
                    createTransport: widget.createTransport,
                  ),
                ),
              ),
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
                    title: switch (controller.error) {
                      NodeLocApiException(statusCode: 404) =>
                        context.l10n.category_nodeNotFound,
                      NodeLocApiException(statusCode: 403) =>
                        context.l10n.category_nodeAccessDenied,
                      _ => context.l10n.category_nodeDetailLoadFailed,
                    },
                    action: FilledButton(
                      onPressed: controller.refresh,
                      child: Text(context.l10n.common_retry),
                    ),
                  )
                : _NodeDetailContent(detail: detail),
          ),
        ),
      );
    },
  );
}

class _NodeDetailContent extends StatelessWidget {
  const _NodeDetailContent({required this.detail});

  final NodeLocNodeDetail detail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final node = detail.node;
    final rules = detail.rules;
    final posting = detail.posting;
    final permissions = detail.permissions;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(node.name, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(node.slug, style: Theme.of(context).textTheme.bodySmall),
        if (node.description?.isNotEmpty ?? false) ...[
          const SizedBox(height: 20),
          _SectionTitle(l10n.category_nodeDescription),
          const SizedBox(height: 8),
          Text(node.description!),
        ],
        const SizedBox(height: 24),
        _SectionTitle(l10n.category_nodeRules),
        const SizedBox(height: 8),
        if (rules == null)
          Text(l10n.category_nodeRulesUnavailable)
        else if (rules.isEmpty)
          Text(l10n.category_nodeRulesEmpty)
        else
          for (final rule in rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rule.title?.isNotEmpty ?? false)
                    Text(
                      rule.title!,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  if (rule.description?.isNotEmpty ?? false) ...[
                    if (rule.title?.isNotEmpty ?? false)
                      const SizedBox(height: 4),
                    Text(rule.description!),
                  ],
                ],
              ),
            ),
        if (posting != null) ...[
          const SizedBox(height: 12),
          _SectionTitle(l10n.category_nodePosting),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(switch (posting.tagsRestricted) {
              true => l10n.category_nodeTagsRestricted,
              false => l10n.category_nodeTagsUnrestricted,
              null => l10n.category_nodeTagsRestrictionUnknown,
            }),
          ),
          if (posting.minTags != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.category_nodeMinTags(posting.minTags!)),
            ),
          if ((posting.slowModeSeconds ?? 0) > 0)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.category_nodeSlowMode(posting.slowModeSeconds!)),
            ),
          if (posting.tagOptions?.isNotEmpty ?? false)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.category_nodeTagOptions),
              subtitle: Text(posting.tagOptions!.join('、')),
            ),
        ],
        const SizedBox(height: 12),
        _SectionTitle(l10n.category_nodePermissions),
        _permissionRow(
          context,
          l10n.category_nodePermissionCreateTopic,
          permissions.createTopic,
        ),
        _permissionRow(
          context,
          l10n.category_nodePermissionReply,
          permissions.reply,
        ),
        _permissionRow(
          context,
          l10n.category_nodePermissionModerate,
          permissions.moderate,
        ),
      ],
    );
  }

  Widget _permissionRow(BuildContext context, String label, bool? allowed) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          allowed == true ? Symbols.check_circle_rounded : Symbols.info_rounded,
        ),
        title: Text(label),
        trailing: Text(switch (allowed) {
          true => context.l10n.category_nodePermissionAllowed,
          false => context.l10n.category_nodePermissionDenied,
          null => context.l10n.category_nodePermissionUnknown,
        }),
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) =>
      Text(title, style: Theme.of(context).textTheme.titleMedium);
}
