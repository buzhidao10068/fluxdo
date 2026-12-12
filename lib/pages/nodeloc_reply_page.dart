import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import 'nodeloc_preview_page.dart';
import '../models/nodeloc_topic_detail.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_reply_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../utils/dialog_utils.dart';
import '../widgets/nodeloc/nodeloc_upload_toolbar.dart';

class NodeLocReplyPage extends StatefulWidget {
  const NodeLocReplyPage({
    super.key,
    required this.readDetail,
    required this.transport,
    required this.onRejected,
    this.replyToPostNumber,
  });

  final NodeLocTopicDetail? Function() readDetail;
  final NodeLocApiTransport transport;
  final Future<void> Function(NodeLocApiException error) onRejected;
  final int? replyToPostNumber;

  @override
  State<NodeLocReplyPage> createState() => _NodeLocReplyPageState();
}

class _NodeLocReplyPageState extends State<NodeLocReplyPage> {
  final _raw = TextEditingController();
  NodeLocSessionScope? _scope;
  bool _submitting = false;
  bool _uploading = false;
  bool _previewing = false;
  Timer? _retryTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    final session = widget.transport.session;
    _scope = session?.scope;
    session?.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    _scope = widget.transport.session?.scope;
    _raw.clear();
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!mounted) return;
    setState(() {
      _error = null;
      _submitting = false;
      _uploading = false;
    });
  }

  void _onUploadBusyChanged(bool busy) {
    if (mounted) setState(() => _uploading = busy);
  }

  @override
  void dispose() {
    widget.transport.session?.removeListener(_onSessionChanged);
    _retryTimer?.cancel();
    _raw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || _uploading || _retryTimer != null) return;
    final raw = _raw.text;
    if (raw.trim().isEmpty) {
      setState(() => _error = context.l10n.nodeLoc_replyEmpty);
      return;
    }
    final session = widget.transport.session;
    final scope = _scope;
    if (session == null || scope == null || scope.userId == null) {
      setState(() => _error = context.l10n.nodeLoc_createTopicLoginRequired);
      return;
    }
    final detail = widget.readDetail();
    if (detail == null || !detail.permissions.canReply || detail.topic.closed) {
      setState(() => _error = context.l10n.nodeLoc_topicReplyDenied);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await NodeLocReplyService(widget.transport).create(
        detail: detail,
        raw: raw,
        replyToPostNumber: widget.replyToPostNumber,
        scope: scope,
      );
      if (!mounted || !session.isCurrent(scope)) return;
      if (result.held) {
        await showAppDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            content: Text(dialogContext.l10n.nodeLoc_replyHeld),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(dialogContext.l10n.common_confirm),
              ),
            ],
          ),
        );
        if (mounted && session.isCurrent(scope)) Navigator.of(context).pop();
      } else {
        Navigator.of(context).pop(result);
      }
    } on NodeLocApiException catch (error) {
      if (!mounted || !session.isCurrent(scope)) return;
      if (error.statusCode == 401 || error.statusCode == 403) {
        await widget.onRejected(error);
        if (!mounted || !session.isCurrent(scope)) return;
      }
      final retryAfter = error.retryAfter;
      if (retryAfter != null && retryAfter > Duration.zero) {
        _retryTimer = Timer(retryAfter, () {
          if (mounted) setState(() => _retryTimer = null);
        });
      }
      setState(() {
        _error = retryAfter != null
            ? context.l10n.nodeLoc_replyRateLimited(
                (retryAfter.inMilliseconds / 1000)
                    .ceil()
                    .clamp(1, 1 << 31)
                    .toInt(),
              )
            : [
                switch (error.statusCode) {
                  401 => context.l10n.network_unauthorized,
                  403 when error.code == 'topic_closed' =>
                    context.l10n.nodeLoc_topicClosed,
                  403 when error.code == 'trust_level_too_low' =>
                    context.l10n.nodeLoc_topicTrustLevelRequired,
                  403 when error.code == 'members_only' =>
                    context.l10n.nodeLoc_topicMembersOnly,
                  403 => context.l10n.network_forbidden,
                  _ => context.l10n.nodeLoc_replyFailed,
                },
                ?error.message,
                for (final field in error.fields.entries)
                  '${field.key}: ${field.value}',
              ].join('\n');
      });
    } on NodeLocTransportException {
      if (!mounted || !session.isCurrent(scope)) return;
      setState(() => _error = context.l10n.nodeLoc_replyTimeout);
    } on NodeLocProtocolException {
      if (!mounted || !session.isCurrent(scope)) return;
      setState(() => _error = context.l10n.nodeLoc_replyTimeout);
    } on NodeLocStaleSessionException {
      return;
    } on Exception catch (error) {
      if (!mounted || !session.isCurrent(scope)) return;
      setState(() => _error = '$error');
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _preview() async {
    if (_previewing || _submitting || _uploading || _retryTimer != null) return;
    final session = widget.transport.session;
    final scope = _scope;
    if (session == null || scope == null || scope.userId == null) return;
    setState(() => _previewing = true);
    try {
      await Navigator.of(context).push<void>(
        InteractionPageRoute<void>(
          builder: (_) =>
              NodeLocPreviewPage(transport: widget.transport, raw: _raw.text),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _previewing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final number = widget.replyToPostNumber;
    final detail = widget.readDetail();
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            number == null
                ? context.l10n.nodeLoc_replyTopic
                : context.l10n.nodeLoc_replyPost(number),
          ),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Expanded(
                  child: TextField(
                    controller: _raw,
                    readOnly: _submitting || _previewing,
                    autofocus: true,
                    expands: true,
                    minLines: null,
                    maxLines: null,
                    keyboardType: TextInputType.multiline,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      alignLabelWithHint: true,
                      labelText: context.l10n.nodeLoc_replyContent,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                NodeLocUploadToolbar(
                  key: ObjectKey(widget.transport),
                  transport: widget.transport,
                  controller: _raw,
                  enabled:
                      !_submitting &&
                      !_previewing &&
                      detail?.permissions.canReply == true &&
                      detail?.topic.closed == false,
                  onBusyChanged: _onUploadBusyChanged,
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(error),
                    ),
                  ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed:
                            _previewing ||
                                _submitting ||
                                _uploading ||
                                _retryTimer != null ||
                                widget.transport.session?.scope.userId == null
                            ? null
                            : _preview,
                        icon: _previewing
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Symbols.visibility_rounded),
                        label: Text(
                          _previewing
                              ? context.l10n.common_loading
                              : context.l10n.common_preview,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed:
                            _submitting ||
                                _uploading ||
                                _previewing ||
                                _retryTimer != null
                            ? null
                            : _submit,
                        icon: _submitting
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Symbols.send_rounded),
                        label: Text(
                          _submitting
                              ? context.l10n.common_loading
                              : context.l10n.common_send,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
