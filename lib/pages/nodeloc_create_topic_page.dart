import 'dart:async';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/draft.dart';
import '../models/nodeloc_node_detail.dart';
import '../models/nodeloc_create_topic.dart';
import 'nodeloc_preview_page.dart';
import '../providers/draft_store_provider.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_create_topic_service.dart';
import '../services/nodeloc/nodeloc_node_detail_controller.dart';
import '../services/nodeloc/nodeloc_nodes_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';
import '../widgets/nodeloc/nodeloc_upload_toolbar.dart';

class NodeLocCreateTopicPage extends ConsumerStatefulWidget {
  const NodeLocCreateTopicPage({
    super.key,
    required this.node,
    required this.nodeName,
    this.createTransport,
  });

  final String node;
  final String? nodeName;
  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  ConsumerState<NodeLocCreateTopicPage> createState() =>
      _NodeLocCreateTopicPageState();
}

class _NodeLocCreateTopicPageState
    extends ConsumerState<NodeLocCreateTopicPage> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _raw = TextEditingController();
  final _tag = TextEditingController();
  NodeLocSession? _ownedSession;
  NodeLocAuthController? _authController;
  NodeLocApiTransport? _transport;
  NodeLocNodeDetailController? _detailController;
  String? _language;
  NodeLocSessionScope? _draftScope;
  NodeLocSessionScope? _observedAuthScope;
  NodeLocNodeDetail? _detail;
  List<String> _tags = [];
  Object? _error;
  bool _submitting = false;
  bool _restoringDraft = false;
  bool _uploading = false;
  bool _previewing = false;

  String get _draftKey => 'nodeloc:create_topic:${widget.node}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = NodeLocAuthScope.maybeOf(context);
    if (!identical(auth, _authController)) {
      _authController?.removeListener(_onAuthChanged);
      _authController = auth;
      _observedAuthScope = auth?.session.scope;
      auth?.addListener(_onAuthChanged);
    }
    final language = Localizations.localeOf(context).toLanguageTag();
    if (language != _language) _replaceServices(language);
  }

  void _onAuthChanged() {
    final auth = _authController;
    final scope = auth?.session.scope;
    if (scope == null || identical(scope, _observedAuthScope)) return;
    _observedAuthScope = scope;
    _title.clear();
    _raw.clear();
    _tag.clear();
    _tags = [];
    _error = null;
    _draftScope = null;
    final transportSession = _transport?.session;
    if (auth != null &&
        transportSession != null &&
        identical(transportSession, auth.session)) {
      unawaited(_restoreDraft());
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant NodeLocCreateTopicPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node != widget.node ||
        oldWidget.createTransport != widget.createTransport) {
      _replaceServices(_language!);
    }
  }

  void _replaceServices(String language) {
    _closeServices();
    final transport =
        widget.createTransport?.call(language) ??
        NodeLocApiTransport(
          acceptLanguage: language,
          session: _ownedSession = NodeLocSession(NodeLocSiteConfig.production),
        );
    _transport = transport;
    _detailController = NodeLocNodeDetailController(
      NodeLocNodesService(transport),
      widget.node,
    )..addListener(_onDetailChanged);
    _language = language;
    unawaited(_detailController!.refresh());
    unawaited(_restoreDraft());
  }

  void _closeServices() {
    _uploading = false;
    _detailController?.removeListener(_onDetailChanged);
    _detailController?.dispose();
    _detailController = null;
    _transport?.close(force: true);
    _transport = null;
    _ownedSession?.dispose();
    _ownedSession = null;
    _draftScope = null;
  }

  void _onDetailChanged() {
    if (mounted) setState(() => _detail = _detailController?.detail);
  }

  void _onUploadBusyChanged(bool busy) {
    if (mounted) setState(() => _uploading = busy);
  }

  Future<void> _restoreDraft() async {
    final session = _transport?.session;
    final userId = session?.scope.userId;
    if (session == null || userId == null) return;
    final scope = session.scope;
    _draftScope = scope;
    setState(() => _restoringDraft = true);
    try {
      final draft = await ref
          .read(localDraftStoreProvider)
          .read('$userId', _draftKey);
      if (!mounted || !session.isCurrent(scope) || draft == null) return;
      _title.text = draft.data.title ?? '';
      _raw.text = draft.data.reply ?? '';
      setState(() => _tags = draft.data.tags ?? []);
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _restoringDraft = false);
      }
    }
  }

  DraftData _draftData() => DraftData(
    title: _title.text,
    reply: _raw.text,
    tags: List.unmodifiable(_tags),
    action: 'createTopic',
  );

  Future<void> _saveDraft() async {
    final scope = _draftScope;
    final session = _transport?.session;
    final data = _draftData();
    if (scope == null || session == null || !session.isCurrent(scope)) return;
    await ref
        .read(localDraftStoreProvider)
        .write(
          accountId: '${scope.userId}',
          draftKey: _draftKey,
          data: data,
          sequence: DateTime.now().millisecondsSinceEpoch,
        );
  }

  void _addTag(String tag) {
    final normalized = tag.trim();
    if (normalized.isEmpty || _tags.contains(normalized)) return;
    setState(() {
      _tags = [..._tags, normalized];
      _tag.clear();
    });
    unawaited(_saveDraft());
  }

  Future<void> _submit() async {
    if (_submitting || _uploading || !_formKey.currentState!.validate()) return;
    final detailController = _detailController;
    final session = _transport?.session;
    final detail = _detail;
    if (detailController == null || session == null || detail == null) return;
    final scope = session.scope;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      // 发布前拉取最新限制与权限，提交始终保留首次捕获的会话范围。
      await detailController.refresh();
      session.requireCurrent(scope);
      final latest = detailController.detail;
      if (latest == null) {
        throw detailController.error ?? StateError('Node detail unavailable');
      }
      final result = await NodeLocCreateTopicService(_transport!).create(
        node: widget.node,
        title: _title.text.trim(),
        raw: _raw.text,
        tags: _tags,
        detail: latest,
        scope: scope,
      );
      await ref
          .read(localDraftStoreProvider)
          .deleteIfMatches(
            accountId: '${scope.userId}',
            draftKey: _draftKey,
            data: _draftData(),
          );
      if (!mounted) return;
      Navigator.of(context).pop<NodeLocCreateTopicResult>(result);
    } on Exception catch (error) {
      if (mounted) setState(() => _error = error);
      unawaited(_saveDraft());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _preview() async {
    if (_previewing || _submitting || _uploading || _restoringDraft) return;
    final transport = _transport;
    final session = transport?.session;
    if (transport == null || session == null) return;
    final scope = session.scope;
    if (scope.userId == null) return;
    setState(() => _previewing = true);
    try {
      await Navigator.of(context).push<void>(
        InteractionPageRoute<void>(
          builder: (_) =>
              NodeLocPreviewPage(transport: transport, raw: _raw.text),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _previewing = false);
      }
    }
  }

  @override
  void dispose() {
    _authController?.removeListener(_onAuthChanged);
    _closeServices();
    _title.dispose();
    _raw.dispose();
    _tag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _detailController;
    final detail = _detail;
    final auth = NodeLocAuthScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.nodeName ?? widget.node)),
      body: SafeArea(
        child: controller == null || controller.isLoading
            ? const Center(child: LoadingSpinner.standard())
            : detail == null
            ? AppEmptyState(
                icon: const Icon(Symbols.error_outline_rounded),
                title: context.l10n.category_nodeDetailLoadFailed,
                action: FilledButton(
                  onPressed: controller.refresh,
                  child: Text(context.l10n.common_retry),
                ),
              )
            : _buildForm(context, detail, auth),
      ),
    );
  }

  Widget _buildForm(
    BuildContext context,
    NodeLocNodeDetail detail,
    dynamic auth,
  ) {
    final posting = detail.posting;
    final tagsRestricted = posting?.tagsRestricted == true;
    final options = posting?.tagOptions ?? const <String>[];
    final denied = detail.permissions.createTopic == false;
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (denied) Text(context.l10n.nodeLoc_createTopicDenied),
          if (_restoringDraft) const LinearProgressIndicator(),
          TextFormField(
            controller: _title,
            enabled:
                !denied && !_submitting && !_previewing && !_restoringDraft,
            decoration: InputDecoration(
              labelText: context.l10n.createTopic_title,
              hintText: context.l10n.createTopic_titleHint,
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? context.l10n.createTopic_enterTitle
                : null,
            onChanged: (_) => unawaited(_saveDraft()),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _raw,
            enabled:
                !denied && !_submitting && !_previewing && !_restoringDraft,
            minLines: 8,
            maxLines: 16,
            decoration: InputDecoration(
              labelText: context.l10n.createTopic_contentHint,
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? context.l10n.createTopic_noContent
                : null,
            onChanged: (_) => unawaited(_saveDraft()),
          ),
          NodeLocUploadToolbar(
            key: ObjectKey(_transport),
            transport: _transport!,
            controller: _raw,
            enabled:
                !denied && !_submitting && !_previewing && !_restoringDraft,
            onBusyChanged: _onUploadBusyChanged,
            onInserted: () => unawaited(_saveDraft()),
          ),
          const SizedBox(height: 16),
          if (posting?.minTags case final minimum? when minimum > 0)
            Text(context.l10n.nodeLoc_createTopicMinTags(minimum)),
          if (tagsRestricted && options.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final option in options)
                  FilterChip(
                    label: Text(option),
                    selected: _tags.contains(option),
                    onSelected: denied || _submitting || _restoringDraft
                        ? null
                        : (selected) {
                            setState(
                              () => selected
                                  ? _tags = [..._tags, option]
                                  : _tags = _tags
                                        .where((tag) => tag != option)
                                        .toList(),
                            );
                            unawaited(_saveDraft());
                          },
                  ),
              ],
            )
          else if (!tagsRestricted || posting?.tagOptions == null)
            TextField(
              controller: _tag,
              enabled: !denied && !_submitting && !_restoringDraft,
              decoration: InputDecoration(
                labelText: context.l10n.nodeLoc_createTopicTags,
                suffixIcon: IconButton(
                  tooltip: context.l10n.common_add,
                  onPressed: () => _addTag(_tag.text),
                  icon: const Icon(Symbols.add_rounded),
                ),
              ),
              onSubmitted: _addTag,
            ),
          if (_tags.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final tag in _tags)
                  InputChip(
                    label: Text(tag),
                    onDeleted: denied || _submitting || _restoringDraft
                        ? null
                        : () {
                            setState(
                              () => _tags = _tags
                                  .where((item) => item != tag)
                                  .toList(),
                            );
                            unawaited(_saveDraft());
                          },
                  ),
              ],
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_errorText(context, _error!)),
          ],
          if (auth?.session.scope.userId == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(context.l10n.nodeLoc_createTopicLoginRequired),
            ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed:
                _previewing ||
                    _submitting ||
                    _uploading ||
                    _restoringDraft ||
                    auth?.session.scope.userId == null
                ? null
                : _preview,
            icon: _previewing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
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
                denied ||
                    _submitting ||
                    _uploading ||
                    _restoringDraft ||
                    auth?.session.scope.userId == null
                ? null
                : _submit,
            icon: _submitting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Symbols.send_rounded),
            label: Text(
              _submitting
                  ? context.l10n.common_loading
                  : context.l10n.common_publish,
            ),
          ),
        ],
      ),
    );
  }

  String _errorText(BuildContext context, Object error) => switch (error) {
    NodeLocCreateTopicDeniedException() =>
      context.l10n.nodeLoc_createTopicDenied,
    NodeLocCreateTopicTagsException(minimum: final count) when count > 0 =>
      context.l10n.nodeLoc_createTopicMinTags(count),
    NodeLocCreateTopicTagsException() =>
      context.l10n.nodeLoc_createTopicInvalidTags,
    NodeLocApiException(message: final message, fields: final fields)
        when message == null && fields.isNotEmpty =>
      fields.entries.map((field) => '${field.key}: ${field.value}').join('\n'),
    NodeLocApiException(message: final message) =>
      message ?? context.l10n.error_createTopicFailed,
    _ => context.l10n.error_createTopicFailed,
  };
}
