import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_preview_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart';

class NodeLocPreviewPage extends StatefulWidget {
  const NodeLocPreviewPage({
    super.key,
    required this.transport,
    required this.raw,
  });

  final NodeLocApiTransport transport;
  final String raw;

  @override
  State<NodeLocPreviewPage> createState() => _NodeLocPreviewPageState();
}

class _NodeLocPreviewPageState extends State<NodeLocPreviewPage> {
  NodeLocImages? _images;
  NodeLocSessionScope? _scope;
  String? _html;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final session = widget.transport.session;
    _scope = session?.scope;
    session?.addListener(_onSessionChanged);
    if (session != null) _images = NodeLocImages(session);
    unawaited(_load());
  }

  void _onSessionChanged() {
    if (!mounted) return;
    setState(() {
      _html = null;
      _error = StateError('会话已切换');
      _loading = false;
    });
  }

  Future<void> _load() async {
    final session = widget.transport.session;
    final scope = _scope;
    if (session == null ||
        scope == null ||
        scope.userId == null ||
        !session.isCurrent(scope)) {
      setState(() {
        _error = StateError('预览会话已失效');
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _html = null;
    });
    try {
      final html = await NodeLocPreviewService(widget.transport)
          .preview(raw: widget.raw, scope: scope);
      if (!mounted || !session.isCurrent(scope)) return;
      setState(() => _html = html);
    } on NodeLocStaleSessionException {
      return;
    } on Exception catch (error) {
      if (!mounted || !session.isCurrent(scope)) return;
      setState(() => _error = error);
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    widget.transport.session?.removeListener(_onSessionChanged);
    _images?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.common_preview)),
    body: SafeArea(
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.l10n.common_previewFailed),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Symbols.refresh_rounded),
                    label: Text(context.l10n.common_retry),
                  ),
                ],
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: NodeLocPostContent(
                html: _html ?? '',
                site: widget.transport.site,
                images: _images!,
              ),
            ),
    ),
  );
}
