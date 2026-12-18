import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_post_management.dart';
import '../models/nodeloc_topic_detail.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_post_management_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../utils/dialog_utils.dart';
import '../utils/time_utils.dart';

/// 原文与修订独立读取，写入权限仅属于打开页面时的会话。
class NodeLocPostManagementPage extends StatefulWidget {
  const NodeLocPostManagementPage({
    super.key,
    required this.post,
    required this.canModerate,
    required this.transport,
    required this.onRejected,
    required this.trackWrite,
  });

  final NodeLocTopicPost post;
  final bool canModerate;
  final NodeLocApiTransport transport;
  final Future<void> Function(NodeLocApiException error) onRejected;
  final void Function(Future<void> write) trackWrite;

  @override
  State<NodeLocPostManagementPage> createState() =>
      _NodeLocPostManagementPageState();
}

class _NodeLocPostManagementPageState extends State<NodeLocPostManagementPage> {
  final _raw = TextEditingController();
  final _title = TextEditingController();
  final _reason = TextEditingController();
  late final NodeLocSessionScope? _scope;
  late final NodeLocPostManagementService _service;
  NodeLocPostRaw? _before;
  NodeLocPostRevisions? _history;
  bool _loading = true;
  bool _busy = false;
  bool _invalidSession = false;
  bool _denied = false;
  bool _unconfirmed = false;
  String? _error;
  Timer? _retryTimer;

  bool get _current =>
      mounted &&
      !_invalidSession &&
      (widget.transport.session?.isCurrent(_scope!) ?? true);
  bool get _signedIn => _current && _scope?.userId != null;
  bool get _canRestoreDeletedPost =>
      _signedIn &&
      widget.post.deleted &&
      switch (widget.post.deletedBy) {
        'author' => widget.post.authorId == _scope?.userId,
        'moderator' => widget.canModerate,
        _ => false,
      };
  bool get _canWrite =>
      _signedIn &&
      !_loading &&
      !_busy &&
      !_denied &&
      !_unconfirmed &&
      _retryTimer == null;

  @override
  void initState() {
    super.initState();
    _scope = widget.transport.session?.scope;
    _service = NodeLocPostManagementService(widget.transport);
    widget.transport.session?.addListener(_sessionChanged);
    unawaited(_load());
  }

  void _sessionChanged() {
    if (widget.transport.session?.isCurrent(_scope!) == true) return;
    _raw.clear();
    _title.clear();
    _reason.clear();
    _retryTimer?.cancel();
    _retryTimer = null;
    setState(() {
      _invalidSession = true;
      _before = null;
      _history = null;
      _error = null;
      _busy = false;
      _loading = false;
    });
  }

  Future<void> _load() async {
    if (!_current || _busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    // 两个读取各自处理失败，不能让修订接口故障阻止原文编辑。
    await Future.wait([if (_signedIn) _readRaw(), _readHistory()]);
    if (_current) setState(() => _loading = false);
  }

  Future<void> _readRaw() async {
    try {
      final result = await _service.raw(widget.post.id, _scope!);
      if (!_current) return;
      setState(() {
        _before = result;
        _raw.text = result.raw;
        _title.text = result.topic?['title'] as String? ?? '';
        _unconfirmed = false;
      });
    } on Exception catch (error) {
      await _handleError(
        error,
        writing: false,
        affectsWritePermission:
            !(widget.post.deleted &&
                error is NodeLocApiException &&
                error.statusCode == 403),
      );
    }
  }

  Future<void> _readHistory() async {
    try {
      final result = await _service.revisions(widget.post.id, _scope);
      if (_current) setState(() => _history = result);
    } on Exception catch (error) {
      await _handleError(error, writing: false, affectsWritePermission: false);
    }
  }

  Future<void> _handleError(
    Exception error, {
    required bool writing,
    bool affectsWritePermission = true,
  }) async {
    if (!_current || error is NodeLocStaleSessionException) return;
    if (error is NodeLocApiException) {
      if (writing && error.statusCode >= 500) {
        setState(() => _unconfirmed = true);
      }
      if (error.statusCode == 401 || error.statusCode == 403) {
        if (affectsWritePermission) {
          setState(() => _denied = true);
          await widget.onRejected(error);
          if (!_current) return;
        }
      }
      final delay = error.retryAfter;
      if (error.statusCode == 429 && delay != null && delay > Duration.zero) {
        _retryTimer?.cancel();
        _retryTimer = Timer(delay, () {
          if (_current) setState(() => _retryTimer = null);
        });
      }
      setState(
        () => _error = [
          switch (error.statusCode) {
            401 => context.l10n.network_unauthorized,
            403 => context.l10n.network_forbidden,
            429 when delay != null => context.l10n.nodeLoc_replyRateLimited(
              (delay.inMilliseconds / 1000).ceil().clamp(1, 1 << 31).toInt(),
            ),
            _ =>
              _unconfirmed
                  ? context.l10n.nodeLoc_managementUnconfirmed
                  : context.l10n.nodeLoc_managementFailed,
          },
          ?error.message,
          for (final field in error.fields.entries)
            '${field.key}: ${field.value}',
        ].join('\n'),
      );
    } else {
      setState(() {
        if (writing) _unconfirmed = true;
        _error = writing
            ? context.l10n.nodeLoc_managementUnconfirmed
            : context.l10n.nodeLoc_managementFailed;
      });
    }
  }

  Future<bool> _confirm(String message) async =>
      await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogContext.l10n.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(dialogContext.l10n.common_confirm),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _write(
    Future<void> Function() action, {
    String? confirmation,
  }) async {
    if (!_canWrite) return;
    // 确认期间同样禁止重复操作；确认后重新核对会话。
    setState(() => _busy = true);
    try {
      if (confirmation != null && !await _confirm(confirmation)) return;
      if (!_current) return;
      setState(() => _error = null);
      final request = action();
      widget.trackWrite(request);
      await request;
      if (mounted && _current) Navigator.of(context).pop(true);
    } on Exception catch (error) {
      await _handleError(error, writing: true);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final before = _before;
    if (before == null || !widget.post.canEdit || !_canWrite) return;
    if (_raw.text.trim().isEmpty) {
      setState(() => _error = context.l10n.nodeLoc_replyEmpty);
      return;
    }
    await _write(() async {
      await _service.edit(
        post: widget.post,
        before: before,
        edit: NodeLocPostEdit(
          raw: _raw.text,
          reason: _reason.text,
          title:
              widget.post.postNumber == 1 &&
                  before.topic?.containsKey('title') == true
              ? _title.text
              : null,
        ),
        scope: _scope!,
      );
    });
  }

  Future<void> _restoreDeletedPost() async {
    final scope = _scope;
    final viewerId = scope?.userId;
    if (!_canRestoreDeletedPost || scope == null || viewerId == null) return;
    await _write(
      () => _service.restorePost(
        widget.post,
        viewerId: viewerId,
        scope: scope,
        canModerate: widget.canModerate,
      ),
      confirmation: context.l10n.nodeLoc_restoreDeletedPostConfirm,
    );
  }

  @override
  void dispose() {
    widget.transport.session?.removeListener(_sessionChanged);
    _retryTimer?.cancel();
    _raw.dispose();
    _title.dispose();
    _reason.dispose();
    super.dispose();
  }

  String _value(Object? value) => value is String ? value : jsonEncode(value);

  @override
  Widget build(BuildContext context) {
    final editable = _signedIn && widget.post.canEdit && !_denied;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.nodeLoc_postManagement),
          actions: [
            TextButton(
              onPressed:
                  _loading || _busy || _invalidSession || _retryTimer != null
                  ? null
                  : _load,
              child: Text(context.l10n.common_refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_invalidSession)
                Text(context.l10n.nodeLoc_managementSessionChanged),
              if (_loading) const Center(child: CircularProgressIndicator()),
              if (_error case final error?) SelectableText(error),
              if (_before != null) ...[
                if (widget.post.postNumber == 1 &&
                    _before!.topic?.containsKey('title') == true)
                  TextField(
                    controller: _title,
                    readOnly: !editable || _busy || _loading,
                    decoration: InputDecoration(
                      labelText: context.l10n.nodeLoc_editTitle,
                    ),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: _raw,
                  readOnly: !editable || _busy || _loading,
                  minLines: 8,
                  maxLines: null,
                  decoration: InputDecoration(
                    labelText: context.l10n.nodeLoc_postRaw,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (editable) ...[
                  TextField(
                    controller: _reason,
                    readOnly: _busy || _loading,
                    decoration: InputDecoration(
                      labelText: context.l10n.nodeLoc_editReason,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton(
                      onPressed: _canWrite ? _save : null,
                      child: Text(context.l10n.common_save),
                    ),
                  ),
                ],
              ] else if (!_signedIn && !_invalidSession)
                Text(context.l10n.nodeLoc_createTopicLoginRequired),
              if (_signedIn &&
                  !widget.post.deleted &&
                  widget.post.canDelete &&
                  widget.post.postNumber != 1 &&
                  !_denied)
                TextButton(
                  onPressed: _canWrite
                      ? () => _write(
                          () => _service.deletePost(widget.post, _scope!),
                          confirmation: context.l10n.nodeLoc_deleteReplyConfirm(
                            widget.post.postNumber,
                          ),
                        )
                      : null,
                  child: Text(context.l10n.common_delete),
                ),
              if (_canRestoreDeletedPost && !_denied)
                TextButton(
                  onPressed: _canWrite ? _restoreDeletedPost : null,
                  child: Text(context.l10n.common_restore),
                ),
              const SizedBox(height: 24),
              Text(
                context.l10n.nodeLoc_postRevisions,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (_history case final history?) ...[
                if (history.revisions.isEmpty)
                  Text(context.l10n.nodeLoc_noRevisions),
                for (final revision in history.revisions)
                  ExpansionTile(
                    title: Text('#${revision.number} · ${revision.editor}'),
                    subtitle: Text(
                      [
                        ?revision.reason,
                        if (revision.createdAt != null)
                          TimeUtils.formatDetailTime(revision.createdAt!),
                      ].join('\n'),
                    ),
                    children: [
                      for (final entry in revision.changes.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                entry.key,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              Text(context.l10n.nodeLoc_revisionBefore),
                              SelectableText(_value(entry.value.before)),
                              const SizedBox(height: 8),
                              Text(context.l10n.nodeLoc_revisionAfter),
                              SelectableText(_value(entry.value.after)),
                            ],
                          ),
                        ),
                      if (_signedIn && history.canRestore && !_denied)
                        TextButton(
                          onPressed: _canWrite
                              ? () => _write(
                                  () async {
                                    await _service.restore(
                                      history,
                                      revision.number,
                                      _scope!,
                                    );
                                  },
                                  confirmation: context.l10n
                                      .nodeLoc_restoreRevisionConfirm(
                                        revision.number,
                                      ),
                                )
                              : null,
                          child: Text(context.l10n.common_restore),
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
