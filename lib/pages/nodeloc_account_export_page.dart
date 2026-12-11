import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';

import '../models/nodeloc_account_export.dart';
import '../services/nodeloc/nodeloc_account_export_controller.dart';
import '../services/nodeloc/nodeloc_account_export_service.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/toast_service.dart';
import '../utils/time_utils.dart';
import '../l10n/s.dart';

class NodeLocAccountExportPage extends StatefulWidget {
  const NodeLocAccountExportPage({super.key, required this.auth});
  final NodeLocAuthController auth;

  @override
  State<NodeLocAccountExportPage> createState() =>
      _NodeLocAccountExportPageState();
}

class _NodeLocAccountExportPageState extends State<NodeLocAccountExportPage> {
  NodeLocApiTransport? _transport;
  NodeLocAccountExportController? _controller;
  NodeLocAccountExportController get controller => _controller!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final transport = widget.auth.createTransport(
      widget.auth.session,
      Localizations.localeOf(context).toLanguageTag(),
    );
    _transport = transport;
    _controller = NodeLocAccountExportController.create(
      NodeLocAccountExportService(transport),
    )..addListener(_changed);
    unawaited(controller.refresh());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant NodeLocAccountExportPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.auth, widget.auth)) return;
    _release();
    didChangeDependencies();
  }

  void _release() {
    _controller?.removeListener(_changed);
    _controller?.dispose();
    _transport?.close(force: true);
    _controller = null;
    _transport = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  String _error(Object? error) {
    if (error is NodeLocApiException) {
      if (error.statusCode == 401) return context.l10n.auth_loginExpiredRelogin;
      if (error.statusCode == 403) return context.l10n.invite_permissionDenied;
      if (error.statusCode == 429) return context.l10n.auth_nodeLocRateLimited;
    }
    return context.l10n.user_nodeLocExportFailed;
  }

  Future<void> _download() async {
    final toast = ToastService.showDownload(
      context.l10n.user_nodeLocExportTitle,
    );
    final path = await controller.download();
    if (!mounted) return;
    if (path == null) {
      toast.complete(_error(controller.error), type: ToastType.error);
      return;
    }
    toast.complete(context.l10n.user_nodeLocExportSaved(path));
  }

  Widget _content(NodeLocAccountExport? export) {
    if (export == null) {
      return Text(
        controller.error == null
            ? context.l10n.user_nodeLocExportNotRequested
            : _error(controller.error),
        style: controller.error == null
            ? null
            : TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    final status = switch (export.status) {
      'pending' => context.l10n.user_nodeLocExportPending,
      'ready'
          when export.expiresAt != null &&
              !export.expiresAt!.isAfter(DateTime.now()) =>
        context.l10n.user_nodeLocExportExpired,
      'ready' => context.l10n.user_nodeLocExportReady(
        TimeUtils.formatDetailTime(export.expiresAt),
      ),
      _ => export.status,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(status),
        if (controller.downloading) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: controller.total > 0
                ? controller.received / controller.total
                : null,
          ),
        ],
        if (controller.error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error(controller.error),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final export = controller.export;
    final expiresAt = export?.expiresAt;
    final isReady =
        export?.status == 'ready' &&
        (expiresAt == null || expiresAt.isAfter(DateTime.now())) &&
        export?.downloadUrl != null;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.user_nodeLocExportTitle)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _content(export),
                const SizedBox(height: 16),
                if (controller.busy || controller.downloading)
                  const Center(child: LoadingSpinner.standard())
                else if (export == null)
                  FilledButton(
                    onPressed: controller.invalidated
                        ? null
                        : controller.request,
                    child: Text(context.l10n.user_nodeLocExportRequest),
                  )
                else ...[
                  OutlinedButton(
                    onPressed: controller.invalidated
                        ? null
                        : controller.refresh,
                    child: Text(context.l10n.common_retry),
                  ),
                  if (isReady)
                    FilledButton(
                      onPressed: _download,
                      child: Text(context.l10n.user_nodeLocExportDownload),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
