import 'dart:async';
import 'dart:convert';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/draft.dart';
import '../models/nodeloc_node_detail.dart';
import '../models/nodeloc_create_topic.dart';
import '../models/nodeloc_draft.dart';
import 'nodeloc_preview_page.dart';
import '../providers/draft_store_provider.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_create_topic_service.dart';
import '../services/nodeloc/nodeloc_node_detail_controller.dart';
import '../services/nodeloc/nodeloc_nodes_service.dart';
import '../services/nodeloc/nodeloc_drafts_service.dart';
import '../services/nodeloc/nodeloc_session.dart';
import '../services/nodeloc/nodeloc_site_config.dart';
import '../widgets/auth/nodeloc_auth_scope.dart';
import '../widgets/nodeloc/nodeloc_upload_toolbar.dart';
import '../utils/client_id_generator.dart';
import '../utils/dialog_utils.dart';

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
  Timer? _cloudSaveTimer;
  String? _cloudKey;
  int _cloudRevision = 0;
  Map<String, dynamic> _cloudData = {};
  bool _cloudBusy = false;
  bool _cloudConflict = false;
  bool _cloudSynced = false;
  bool _cloudSyncFailed = false;
  int _draftGeneration = 0;
  List<NodeLocDraft> _cloudDrafts = const [];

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
    _cloudSaveTimer?.cancel();
    _draftGeneration++;
    _cloudBusy = false;
    _cloudSynced = false;
    _cloudSyncFailed = false;
    _restoringDraft = false;
    _cloudKey = null;
    _cloudRevision = 0;
    _cloudData = {};
    _cloudConflict = false;
    _cloudDrafts = const [];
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
    _cloudSaveTimer?.cancel();
    _draftGeneration++;
    _cloudBusy = false;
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
      final remoteStore = ref.read(nodeLocLocalDraftStoreProvider);
      final local = await remoteStore.read(scope.cacheNamespace, _draftKey);
      if (!mounted || !session.isCurrent(scope)) return;
      if (local != null) {
        _cloudKey = local.key;
        _cloudRevision = local.revision;
        _cloudData = local.data;
        _restoreEditableData(local.data);
      }
      final legacyDraft = await ref
          .read(localDraftStoreProvider)
          .read('$userId', _draftKey);
      if (!mounted || !session.isCurrent(scope)) return;
      if (local == null && legacyDraft != null) {
        _title.text = legacyDraft.data.title ?? '';
        _raw.text = legacyDraft.data.reply ?? '';
        setState(() => _tags = legacyDraft.data.tags ?? []);
      }
      await _refreshCloudDrafts(scope);
      if (_cloudKey != null) {
        try {
          final cloud = await NodeLocDraftsService(_transport!)
              .get(_cloudKey!, scope: scope);
          if (!mounted || !session.isCurrent(scope)) return;
          _cloudConflict = cloud.conflict != null;
          if (local == null) {
            _cloudRevision = cloud.revision;
            _cloudData = cloud.data;
            _restoreEditableData(cloud.data);
            await remoteStore.write(
              account: scope.cacheNamespace,
              draftKey: _draftKey,
              cloudKey: cloud.key,
              data: cloud.data,
              revision: cloud.revision,
            );
          }
        } on NodeLocApiException catch (error) {
          if (error.statusCode != 404) rethrow;
        }
      }
    } on Exception catch (error) {
      if (mounted && session.isCurrent(scope)) setState(() => _error = error);
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _restoringDraft = false);
      }
    }
  }

  void _restoreEditableData(Map<String, dynamic> data) {
    _title.text = data['title'] as String? ?? '';
    _raw.text = data['raw'] as String? ?? '';
    final rawTags = data['tags'];
    _tags = rawTags is String
        ? rawTags.split(',').where((tag) => tag.isNotEmpty).toList()
        : rawTags is List
        ? rawTags.whereType<String>().toList()
        : <String>[];
    if (mounted) setState(() {});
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
    final generation = _draftGeneration;
    _cloudSynced = false;
    _cloudSyncFailed = false;
    _cloudSaveTimer?.cancel();
    _cloudKey ??= 'new_topic:${ClientIdGenerator.generate()}';
    // 完整快照在每次编辑时写入，本地恢复不依赖云同步定时器。
    await ref
        .read(nodeLocLocalDraftStoreProvider)
        .write(
          account: scope.cacheNamespace,
          draftKey: _draftKey,
          cloudKey: _cloudKey!,
          data: _currentCloudData(),
          revision: _cloudRevision,
        );
    if (!mounted ||
        !session.isCurrent(scope) ||
        generation != _draftGeneration) {
      return;
    }
    await ref
        .read(localDraftStoreProvider)
        .write(
          accountId: '${scope.userId}',
          draftKey: _draftKey,
          data: data,
          sequence: DateTime.now().millisecondsSinceEpoch,
        );
    if (mounted && session.isCurrent(scope) && generation == _draftGeneration) {
      _cloudSaveTimer?.cancel();
      _cloudSaveTimer = Timer(const Duration(milliseconds: 700), () {
        unawaited(_saveCloudDraft(scope));
      });
    }
  }

  Map<String, dynamic> _currentCloudData() => {
    ..._cloudData,
    'title': _title.text,
    'raw': _raw.text,
    'tags': _tags.join(','),
    'node': widget.node,
    'node_name': widget.nodeName ?? '',
    'device': _deviceName,
  };

  String get _deviceName => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => 'mobile',
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => 'pc',
    _ => 'pc',
  };

  Future<void> _saveCloudDraft(NodeLocSessionScope scope) async {
    final session = _transport?.session;
    final transport = _transport;
    if (session == null ||
        transport == null ||
        !session.isCurrent(scope) ||
        _cloudBusy ||
        _cloudConflict ||
        _submitting) {
      return;
    }
    final generation = _draftGeneration;
    bool isCurrent() =>
        mounted &&
        session.isCurrent(scope) &&
        generation == _draftGeneration &&
        identical(transport, _transport);
    final data = _currentCloudData();
    final key = _cloudKey ?? 'new_topic:${ClientIdGenerator.generate()}';
    _cloudKey ??= key;
    setState(() => _cloudBusy = true);
    var saved = false;
    try {
      final receipt = await NodeLocDraftsService(transport).save(
        key,
        data,
        device: _deviceName,
        revision: _cloudRevision,
        scope: scope,
      );
      if (!isCurrent()) return;
      _cloudKey = key;
      _cloudRevision = receipt.revision;
      _cloudData = data;
      saved = true;
      _cloudSyncFailed = false;
      _cloudSynced = jsonEncode(_currentCloudData()) == jsonEncode(data);
      _error = null;
      await ref
          .read(nodeLocLocalDraftStoreProvider)
          .write(
            account: scope.cacheNamespace,
            draftKey: _draftKey,
            cloudKey: key,
            data: _currentCloudData(),
            revision: receipt.revision,
          );
      if (isCurrent()) await _refreshCloudDrafts(scope);
    } on NodeLocApiException catch (error) {
      if (!isCurrent()) return;
      _cloudSyncFailed = true;
      if (error.statusCode == 409 && error.code == 'draft_conflict') {
        setState(() => _cloudConflict = true);
      }
      setState(() => _error = error);
    } on Exception catch (error) {
      if (isCurrent()) setState(() => _error = error);
    } finally {
      if (isCurrent()) {
        setState(() => _cloudBusy = false);
        if (saved &&
            !_cloudConflict &&
            jsonEncode(_currentCloudData()) != jsonEncode(_cloudData)) {
          _cloudSaveTimer?.cancel();
          _cloudSaveTimer = Timer(const Duration(milliseconds: 100), () {
            unawaited(_saveCloudDraft(scope));
          });
        }
      }
    }
  }

  Future<void> _refreshCloudDrafts(NodeLocSessionScope scope) async {
    final transport = _transport;
    if (transport == null) return;
    try {
      final result = await NodeLocDraftsService(transport).list(scope: scope);
      if (!mounted || !transport.session!.isCurrent(scope)) return;
      setState(
        () => _cloudDrafts = result.drafts
            .where(
              (draft) =>
                  draft.key.startsWith('new_topic:') &&
                  (draft.data['node'] == widget.node ||
                      draft.data['node'] == '' ||
                      draft.data['node'] == null),
            )
            .toList(),
      );
    } on Exception {
      // 列表不可用时仍可使用本地恢复快照与编辑器。
    }
  }

  Future<void> _resolveCloudConflict(NodeLocDraftConflictChoice choice) async {
    final scope = _draftScope;
    final transport = _transport;
    final key = _cloudKey;
    if (scope == null || transport == null || key == null || _cloudBusy) return;
    final session = transport.session!;
    _cloudSaveTimer?.cancel();
    setState(() {
      _cloudBusy = true;
      _restoringDraft = true;
    });
    try {
      final receipt = await NodeLocDraftsService(transport)
          .resolveConflict(key, choice, scope: scope);
      if (!mounted || !session.isCurrent(scope)) return;
      _cloudRevision = receipt.revision;
      final remote = await NodeLocDraftsService(transport)
          .get(key, scope: scope);
      if (!mounted || !session.isCurrent(scope)) return;
      _cloudData = remote.data;
      _cloudRevision = remote.revision;
      _cloudConflict = remote.conflict != null;
      _cloudSynced = true;
      _cloudSyncFailed = false;
      _restoreEditableData(remote.data);
      await ref
          .read(nodeLocLocalDraftStoreProvider)
          .write(
            account: scope.cacheNamespace,
            draftKey: _draftKey,
            cloudKey: key,
            data: _cloudData,
            revision: _cloudRevision,
          );
      if (mounted && session.isCurrent(scope)) setState(() => _error = null);
    } on Exception catch (error) {
      if (mounted && session.isCurrent(scope)) setState(() => _error = error);
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() {
          _cloudBusy = false;
          _restoringDraft = false;
        });
      }
    }
  }

  Future<void> _selectCloudDraft(NodeLocDraft draft) async {
    final scope = _draftScope;
    final transport = _transport;
    if (scope == null || transport == null || _cloudBusy || _restoringDraft) {
      return;
    }
    final session = transport.session!;
    final shouldReplace =
        _title.text.isEmpty && _raw.text.isEmpty && _tags.isEmpty;
    if (!shouldReplace) {
      final accepted = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.l10n.nodeLoc_draftRestoreTitle),
          content: Text(context.l10n.nodeLoc_draftRestoreBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(context.l10n.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(context.l10n.common_confirm),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted || !session.isCurrent(scope)) return;
    }
    _cloudSaveTimer?.cancel();
    _draftGeneration++;
    setState(() => _restoringDraft = true);
    try {
      final latest = await NodeLocDraftsService(transport)
          .get(draft.key, scope: scope);
      if (!mounted || !session.isCurrent(scope)) return;
      final node = latest.data['node'];
      if (node != null && node != '' && node != widget.node) {
        throw const FormatException('草稿所属节点已变化，请重新打开对应节点');
      }
      _cloudSynced = true;
      _cloudKey = latest.key;
      _cloudRevision = latest.revision;
      _cloudData = latest.data;
      _cloudConflict = latest.conflict != null;
      _restoreEditableData(latest.data);
      await ref
          .read(nodeLocLocalDraftStoreProvider)
          .write(
            account: scope.cacheNamespace,
            draftKey: _draftKey,
            cloudKey: latest.key,
            data: latest.data,
            revision: latest.revision,
          );
      if (mounted && session.isCurrent(scope)) setState(() => _error = null);
    } on Exception catch (error) {
      if (mounted && session.isCurrent(scope)) setState(() => _error = error);
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _restoringDraft = false);
      }
    }
  }

  Future<void> _deleteCloudDraft() async {
    final scope = _draftScope;
    final transport = _transport;
    final key = _cloudKey;
    if (scope == null ||
        transport == null ||
        key == null ||
        _cloudBusy ||
        _restoringDraft ||
        _submitting) {
      return;
    }
    _cloudSaveTimer?.cancel();
    _draftGeneration++;
    setState(() => _cloudBusy = true);
    try {
      await NodeLocDraftsService(transport).delete(key, scope: scope);
      if (!mounted || !transport.session!.isCurrent(scope)) return;
      _cloudKey = null;
      _cloudRevision = 0;
      _cloudConflict = false;
      _cloudSynced = false;
      _cloudSyncFailed = false;
      await ref
          .read(nodeLocLocalDraftStoreProvider)
          .write(
            account: scope.cacheNamespace,
            draftKey: _draftKey,
            cloudKey: null,
            data: _currentCloudData(),
            revision: 0,
          );
      if (!mounted || !transport.session!.isCurrent(scope)) return;
      setState(
        () => _cloudDrafts = _cloudDrafts
            .where((draft) => draft.key != key)
            .toList(),
      );
    } on Exception catch (error) {
      if (mounted && transport.session!.isCurrent(scope)) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && transport.session!.isCurrent(scope)) {
        setState(() => _cloudBusy = false);
      }
    }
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
    if (_submitting ||
        _uploading ||
        _cloudBusy ||
        _restoringDraft ||
        !_formKey.currentState!.validate()) {
      return;
    }
    _cloudSaveTimer?.cancel();
    _draftGeneration++;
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
      if (!mounted || !session.isCurrent(scope)) return;
      final cloudKey = _cloudKey;
      if (cloudKey != null) {
        try {
          await NodeLocDraftsService(_transport!)
              .delete(cloudKey, scope: scope);
        } on Exception {
          // 发布已成功，云端清理失败不应伪装成发布失败。
        }
      }
      await ref
          .read(nodeLocLocalDraftStoreProvider)
          .delete(scope.cacheNamespace, _draftKey);
      await ref
          .read(localDraftStoreProvider)
          .deleteIfMatches(
            accountId: '${scope.userId}',
            draftKey: _draftKey,
            data: _draftData(),
          );
      if (!mounted || !session.isCurrent(scope)) return;
      Navigator.of(context).pop<NodeLocCreateTopicResult>(result);
    } on Exception catch (error) {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _error = error);
        unawaited(_saveDraft());
      }
    } finally {
      if (mounted && session.isCurrent(scope)) {
        setState(() => _submitting = false);
      }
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
    _cloudSaveTimer?.cancel();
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
          if (_cloudDrafts.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final draft in _cloudDrafts)
                  ActionChip(
                    label: Text(
                      (draft.data['title'] as String?)?.isNotEmpty == true
                          ? draft.data['title'] as String
                          : draft.key,
                    ),
                    onPressed: _cloudBusy || _restoringDraft
                        ? null
                        : () => _selectCloudDraft(draft),
                  ),
              ],
            ),
          ],
          if (_cloudKey != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _cloudBusy
                        ? context.l10n.common_loading
                        : _cloudSynced
                        ? context.l10n.nodeLoc_draftSaved
                        : _cloudSyncFailed
                        ? context.l10n.nodeLoc_draftSyncFailed
                        : context.l10n.nodeLoc_draftPending,
                  ),
                ),
                IconButton(
                  tooltip: context.l10n.nodeLoc_draftDelete,
                  onPressed: _cloudBusy || _restoringDraft || _submitting
                      ? null
                      : _deleteCloudDraft,
                  icon: const Icon(Symbols.delete_outline_rounded),
                ),
              ],
            ),
          if (_cloudConflict) ...[
            Text(context.l10n.nodeLoc_draftConflictBody),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _cloudBusy
                      ? null
                      : () => _resolveCloudConflict(
                          NodeLocDraftConflictChoice.held,
                        ),
                  child: Text(context.l10n.nodeLoc_draftUseHeld),
                ),
                FilledButton(
                  onPressed: _cloudBusy
                      ? null
                      : () => _resolveCloudConflict(
                          NodeLocDraftConflictChoice.current,
                        ),
                  child: Text(context.l10n.nodeLoc_draftUseCurrent),
                ),
              ],
            ),
          ],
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
                    _cloudBusy ||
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
    NodeLocApiException(statusCode: 409, code: 'draft_conflict') =>
      context.l10n.nodeLoc_draftConflictBody,
    NodeLocApiException(message: final message) =>
      message ?? context.l10n.error_createTopicFailed,
    _ => context.l10n.error_createTopicFailed,
  };
}
