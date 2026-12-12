import 'package:app_icons/app_icons.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import '../../l10n/s.dart';
import '../../services/nodeloc/nodeloc_api_exception.dart';
import '../../services/nodeloc/nodeloc_api_transport.dart';
import '../../services/nodeloc/nodeloc_upload_service.dart';
import '../markdown_editor/uploads/markdown_insertion_anchor.dart';

/// 发主题与回复共用上传流程，正文变化由插入锚点跟踪。
class NodeLocUploadToolbar extends StatefulWidget {
  const NodeLocUploadToolbar({
    super.key,
    required this.transport,
    required this.controller,
    required this.onBusyChanged,
    this.onInserted,
    this.enabled = true,
    this.pickFile,
  });

  final NodeLocApiTransport transport;
  final TextEditingController controller;
  final ValueChanged<bool> onBusyChanged;
  final VoidCallback? onInserted;
  final bool enabled;
  final Future<PlatformFile?> Function(bool attachment)? pickFile;

  @override
  State<NodeLocUploadToolbar> createState() => _NodeLocUploadToolbarState();
}

class _NodeLocUploadToolbarState extends State<NodeLocUploadToolbar> {
  late final _anchors = MarkdownInsertionAnchors(widget.controller);
  CancelToken? _active;
  Object? _error;
  double? _progress;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    widget.transport.session?.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _active?.cancel();
    _active = null;
    widget.onBusyChanged(false);
    setState(() {
      _error = null;
      _cancelled = false;
      _progress = null;
    });
  }

  @override
  void dispose() {
    widget.transport.session?.removeListener(_onSessionChanged);
    _active?.cancel();
    _anchors.dispose();
    super.dispose();
  }

  Future<void> _upload(bool attachment) async {
    final session = widget.transport.session;
    final scope = session?.scope;
    if (_active != null ||
        !widget.enabled ||
        session == null ||
        scope?.userId == null) {
      return;
    }
    final uploadScope = scope!;
    final token = CancelToken();
    final anchor = _anchors.capture();
    bool current() =>
        mounted &&
        identical(_active, token) &&
        !token.isCancelled &&
        session.isCurrent(uploadScope);
    setState(() {
      _active = token;
      _error = null;
      _cancelled = false;
      _progress = null;
    });
    widget.onBusyChanged(true);
    try {
      final file =
          await (widget.pickFile?.call(attachment) ??
              FilePicker.pickFile(
                type: attachment ? FileType.any : FileType.image,
              ));
      if (!current() || file == null) return;
      final size = await file.length();
      if (!current()) return;
      if (size == null || size <= 0) throw const FormatException('文件无法读取');
      if (size > NodeLocUploadService.maxFileBytes) {
        throw NodeLocUploadTooLargeException(size);
      }
      // 使用各平台的字节流，避免依赖本地路径或一次性读取大文件。
      final mime = lookupMimeType(file.name);
      final result = await NodeLocUploadService(widget.transport).upload(
        file: MultipartFile.fromStream(
          file.readAsByteStream,
          size,
          filename: file.name,
          contentType: mime == null ? null : DioMediaType.parse(mime),
        ),
        attachment: attachment,
        scope: uploadScope,
        cancelToken: token,
        onSendProgress: (sent, total) {
          if (current()) {
            setState(
              () =>
                  _progress = total > 0 ? (sent / total).clamp(0.0, 1.0) : null,
            );
          }
        },
      );
      if (!current()) return;
      _anchors.insertBlock(anchor, result.markdown);
      widget.onInserted?.call();
    } on Exception catch (error) {
      if (current()) setState(() => _error = error);
    } finally {
      _anchors.release(anchor);
      if (mounted && identical(_active, token)) {
        setState(() => _active = null);
        widget.onBusyChanged(false);
      }
    }
  }

  void _cancel() {
    _active?.cancel();
    setState(() {
      _active = null;
      _cancelled = true;
    });
    widget.onBusyChanged(false);
  }

  String _errorText(BuildContext context, Object error) => switch (error) {
    NodeLocUploadTooLargeException() => context.l10n.nodeLoc_uploadTooLarge,
    NodeLocApiException() => [
      switch (error.statusCode) {
        401 => context.l10n.network_unauthorized,
        403 => context.l10n.network_forbidden,
        _ => context.l10n.nodeLoc_uploadFailed,
      },
      ?error.message,
      ?error.code,
      for (final field in error.fields.entries) '${field.key}: ${field.value}',
      if (error.retryAfter case final wait? when wait > Duration.zero)
        context.l10n.nodeLoc_replyRateLimited(
          (wait.inMilliseconds / 1000).ceil(),
        ),
    ].join('\n'),
    _ => context.l10n.nodeLoc_uploadFailed,
  };

  @override
  Widget build(BuildContext context) {
    final busy = _active != null;
    final enabled =
        widget.enabled &&
        !busy &&
        widget.transport.session?.scope.userId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: enabled ? () => _upload(false) : null,
              icon: const Icon(Symbols.image_rounded),
              label: Text(context.l10n.nodeLoc_uploadImage),
            ),
            TextButton.icon(
              onPressed: enabled ? () => _upload(true) : null,
              icon: const Icon(Symbols.attach_file_rounded),
              label: Text(context.l10n.nodeLoc_uploadAttachment),
            ),
            if (busy)
              TextButton(
                onPressed: _cancel,
                child: Text(context.l10n.common_cancel),
              ),
          ],
        ),
        if (busy) ...[
          M3eLinearProgress(value: _progress),
          Text(context.l10n.editorUploads_uploading),
        ],
        if (_error case final error?) Text(_errorText(context, error)),
        if (_cancelled) Text(context.l10n.nodeLoc_uploadCancelled),
      ],
    );
  }
}
