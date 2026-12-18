import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_node_review.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_node_review_controller.dart';
import '../services/nodeloc/nodeloc_node_review_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';

/// 显示单个节点的审核队列概览。条目操作等待服务端契约确认。
class NodeLocNodeReviewPage extends StatefulWidget {
  const NodeLocNodeReviewPage({
    super.key,
    required this.slug,
    this.createTransport,
  });

  final String slug;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocNodeReviewPage> createState() => _NodeLocNodeReviewPageState();
}

class _NodeLocNodeReviewPageState extends State<NodeLocNodeReviewPage> {
  NodeLocSession? _ownedSession;
  NodeLocApiTransport? _transport;
  NodeLocNodeReviewController? _controller;
  String? _acceptLanguage;
  NodeLocAuthController? _auth;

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
  void didUpdateWidget(covariant NodeLocNodeReviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slug != widget.slug ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceController(_acceptLanguage!);
    }
  }

  void _replaceController(String language) {
    _closeController();
    final auth = _auth;
    final transport = auth != null
        ? auth.createTransport(auth.session, language)
        : widget.createTransport?.call(language) ??
              NodeLocApiTransport(
                acceptLanguage: language,
                session: _ownedSession = NodeLocSession(
                  NodeLocSiteConfig.production,
                ),
              );
    _transport = transport;
    _controller = NodeLocNodeReviewController(
      NodeLocNodeReviewService(transport),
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
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(
          title: Text(context.l10n.category_nodeReviewTitle),
          actions: [
            IconButton(
              tooltip: context.l10n.common_refresh,
              onPressed: controller.isLoading ? null : controller.refresh,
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
            child: controller.queue == null
                ? AppEmptyState(
                    icon: const Icon(Symbols.error_outline_rounded),
                    title: switch (controller.error) {
                      NodeLocApiException(statusCode: 403) =>
                        context.l10n.category_nodeReviewForbidden,
                      _ => context.l10n.category_nodeReviewLoadFailed,
                    },
                    action: FilledButton(
                      onPressed: controller.refresh,
                      child: Text(context.l10n.common_retry),
                    ),
                  )
                : _ReviewQueueContent(queue: controller.queue!),
          ),
        ),
      );
    },
  );
}

class _ReviewQueueContent extends StatelessWidget {
  const _ReviewQueueContent({required this.queue});

  final NodeLocNodeReviewQueue queue;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final statuses = <(String, String)>[
      ('approved', l10n.category_nodeReviewApproved),
      ('ignored', l10n.category_nodeReviewIgnored),
      ('pending', l10n.category_nodeReviewPending),
      ('rejected', l10n.category_nodeReviewRejected),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final (key, label) in statuses)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            trailing: Text(
              '${queue.counts[key]}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        const SizedBox(height: 12),
        if (queue.items.isEmpty)
          Text(l10n.category_nodeReviewEmpty)
        else
          Text(l10n.category_nodeReviewItemsUnsupported),
      ],
    );
  }
}
