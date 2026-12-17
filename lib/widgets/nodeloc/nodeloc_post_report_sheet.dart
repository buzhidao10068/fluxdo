import 'package:dio/dio.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/nodeloc_report.dart';
import '../../services/nodeloc/nodeloc_api_exception.dart';
import '../../services/nodeloc/nodeloc_api_transport.dart';
import '../../services/nodeloc/nodeloc_reports_service.dart';
import '../../services/nodeloc/nodeloc_session.dart';

/// 帖子举报表单。举报原因和备注要求均由 NodeLoc 服务端提供。
class NodeLocPostReportSheet extends StatefulWidget {
  const NodeLocPostReportSheet({
    super.key,
    required this.postId,
    required this.transport,
    required this.scope,
  });

  final int postId;
  final NodeLocApiTransport transport;
  final NodeLocSessionScope scope;

  @override
  State<NodeLocPostReportSheet> createState() => _NodeLocPostReportSheetState();
}

class _NodeLocPostReportSheetState extends State<NodeLocPostReportSheet> {
  late final CancelToken _cancelToken;
  late final NodeLocReportsService _service;
  final _noteController = TextEditingController();
  List<NodeLocReportReason>? _reasons;
  String? _selectedReason;
  Object? _error;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _cancelToken = CancelToken();
    _service = NodeLocReportsService(widget.transport);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadReasons(Localizations.localeOf(context).toLanguageTag());
      }
    });
  }

  @override
  void dispose() {
    _cancelToken.cancel();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadReasons(String languageTag) async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final reasons = await _service.getReasons(
        scope: widget.scope,
        cancelToken: _cancelToken,
        languageTag: languageTag,
      );
      if (!mounted) return;
      setState(() {
        _reasons = reasons;
        _loading = false;
        if (_selectedReason != null &&
            !reasons.any((reason) => reason.reason == _selectedReason)) {
          _selectedReason = null;
        }
      });
    } catch (error) {
      if (!mounted || _cancelToken.isCancelled) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  NodeLocReportReason? get _selected => switch ((_reasons, _selectedReason)) {
    (final reasons?, final String selected) =>
      reasons.cast<NodeLocReportReason?>().firstWhere(
        (reason) => reason?.reason == selected,
        orElse: () => null,
      ),
    _ => null,
  };

  Future<void> _submit() async {
    final selected = _selected;
    if (selected == null) {
      setState(() => _error = _ValidationError.reason);
      return;
    }
    final note = _noteController.text.trim();
    if (selected.requiresNote && note.isEmpty) {
      setState(() => _error = _ValidationError.note);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.report(
        postId: widget.postId,
        reason: selected.reason,
        note: note,
        scope: widget.scope,
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted || _cancelToken.isCancelled) return;
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  String _errorText(BuildContext context) {
    final error = _error;
    if (error == _ValidationError.reason) {
      return context.l10n.post_flagReasonRequired;
    }
    if (error == _ValidationError.note) {
      return context.l10n.post_flagNoteRequired;
    }
    if (error is NodeLocApiException) {
      if (error.statusCode == 401) return context.l10n.network_unauthorized;
      if (error.statusCode == 403) return context.l10n.network_forbidden;
      final fieldMessages = error.fields.values
          .expand((value) => value is List ? value : [value])
          .whereType<String>()
          .map((message) => message.trim())
          .where((message) => message.isNotEmpty)
          .toSet();
      final message = error.message?.trim();
      if (message?.isNotEmpty == true) {
        if (fieldMessages.isEmpty) return message!;
        return '$message: ${fieldMessages.join('、')}';
      }
      if (fieldMessages.isNotEmpty) {
        return '${context.l10n.post_flagFailed}: ${fieldMessages.join('、')}';
      }
    }
    return context.l10n.post_flagFailed;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: LoadingSpinner.standard());
    if (_reasons == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_errorText(context)),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy
                ? null
                : () => _loadReasons(
                    Localizations.localeOf(context).toLanguageTag(),
                  ),
            child: Text(context.l10n.common_retry),
          ),
        ],
      );
    }
    final selected = _selected;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RadioGroup<String>(
          groupValue: _selectedReason,
          onChanged: (value) {
            if (_busy) return;
            setState(() {
              _selectedReason = value;
              _error = null;
            });
          },
          child: Column(
            children: [
              for (final reason in _reasons!)
                ListTile(
                  enabled: !_busy,
                  leading: Radio<String>(value: reason.reason, enabled: !_busy),
                  title: Text(reason.label),
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          _selectedReason = reason.reason;
                          _error = null;
                        }),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _noteController,
          enabled: !_busy,
          minLines: 3,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: context.l10n.post_flagDescriptionHint,
            labelText: selected?.requiresNote == true
                ? context.l10n.post_flagDescriptionHint
                : null,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _errorText(context),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const LoadingSpinner.standard()
              : Text(context.l10n.post_submitFlag),
        ),
      ],
    );
  }
}

enum _ValidationError { reason, note }
