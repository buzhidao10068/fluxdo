import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:fluxdo_render/fluxdo_render.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_topic_detail.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../services/nodeloc/nodeloc_topic_detail_controller.dart';
import '../services/nodeloc/nodeloc_topic_detail_service.dart';

/// 以主题 ID 加载 NodeLoc 主题、首批帖子和当前会话权限。
class NodeLocTopicDetailPage extends StatefulWidget {
  const NodeLocTopicDetailPage({
    super.key,
    required this.topicId,
    this.createTransport,
  });

  final int topicId;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  State<NodeLocTopicDetailPage> createState() => _NodeLocTopicDetailPageState();
}

class _NodeLocTopicDetailPageState extends State<NodeLocTopicDetailPage> {
  NodeLocSession? _ownedSession;
  NodeLocApiTransport? _transport;
  NodeLocTopicDetailController? _controller;
  String? _acceptLanguage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _acceptLanguage) _replaceController(language);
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
    final transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _transport = transport;
    _controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      widget.topicId,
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
          title: Text(detail?.topic.title ?? context.l10n.nodeLoc_topicDetail),
          actions: [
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
                      NodeLocApiException(statusCode: 401) ||
                      NodeLocApiException(statusCode: 403) =>
                        context.l10n.nodeLoc_topicAccessDenied,
                      NodeLocApiException(statusCode: 404) =>
                        context.l10n.nodeLoc_topicNotFound,
                      _ => context.l10n.nodeLoc_topicLoadFailed,
                    },
                    action: FilledButton(
                      onPressed: controller.refresh,
                      child: Text(context.l10n.common_retry),
                    ),
                  )
                : _TopicDetailContent(detail: detail),
          ),
        ),
      );
    },
  );
}

class _TopicDetailContent extends StatelessWidget {
  const _TopicDetailContent({required this.detail});

  final NodeLocTopicDetail detail;

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.symmetric(vertical: 12),
    itemCount: detail.posts.length,
    itemBuilder: (context, index) {
      final post = detail.posts[index];
      return Padding(
        key: ValueKey(post.id),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (post.author != null || post.authorTitle != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  [post.author, post.authorTitle]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join(' · '),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            FluxdoRender(cookedHtml: post.html, selectionEnabled: false),
          ],
        ),
      );
    },
  );
}
