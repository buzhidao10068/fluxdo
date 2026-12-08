import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_me_profile.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_me_controller.dart';
import '../services/nodeloc/nodeloc_me_service.dart';
import '../utils/dialog_utils.dart';

class NodeLocMePage extends StatefulWidget {
  const NodeLocMePage({super.key, required this.auth});
  final NodeLocAuthController auth;

  @override
  State<NodeLocMePage> createState() => _NodeLocMePageState();
}

class _NodeLocMePageState extends State<NodeLocMePage> {
  final _inputs = {
    for (final field in NodeLocProfileField.values)
      field: TextEditingController(),
  };
  NodeLocApiTransport? _transport;
  NodeLocMeController? _controller;
  NodeLocMeProfile? _displayedProfile;
  bool _allowPop = false;
  bool _confirming = false;
  bool _saved = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final transport = widget.auth.createTransport(
      widget.auth.session,
      Localizations.localeOf(context).toLanguageTag(),
    );
    _transport = transport;
    final controller = NodeLocMeController(
      service: NodeLocMeService(transport),
      session: widget.auth.session,
    );
    _controller = controller;
    controller.addListener(_changed);
    unawaited(controller.load());
  }

  void _changed() {
    final controller = _controller!;
    if (controller.invalidated ||
        !identical(_displayedProfile, controller.profile)) {
      _displayedProfile = controller.profile;
      for (final field in NodeLocProfileField.values) {
        _inputs[field]!.text = controller.invalidated
            ? ''
            : controller.value(field);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _save({bool readback = false}) async {
    final controller = _controller!;
    setState(() => _saved = false);
    final success = await (readback
        ? controller.retryReadback()
        : controller.save());
    if (mounted) setState(() => _saved = success);
  }

  Future<void> _back() async {
    final controller = _controller!;
    if (_confirming || controller.busy) return;
    if (controller.dirty && !controller.readbackPending) {
      _confirming = true;
      final discard = await showAppDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.l10n.forumPrefs_leaveTitle),
          content: Text(context.l10n.forumPrefs_leaveBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(context.l10n.common_cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(context.l10n.common_confirm),
            ),
          ],
        ),
      );
      _confirming = false;
      if (!mounted || discard != true) return;
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  String _label(NodeLocProfileField field) => switch (field) {
    NodeLocProfileField.name => context.l10n.forumPrefs_name,
    NodeLocProfileField.bio => context.l10n.forumPrefs_bio,
    NodeLocProfileField.website => context.l10n.forumPrefs_website,
    NodeLocProfileField.location => context.l10n.forumPrefs_location,
  };

  String? _fieldError(NodeLocProfileField field) {
    final error = _controller!.fieldErrors[field];
    return switch (error) {
      NodeLocProfileValidation.tooLong =>
        field == NodeLocProfileField.website
            ? context.l10n.user_nodeLocWebsiteTooLong
            : context.l10n.user_nodeLocFieldTooLong(field.limit),
      NodeLocProfileValidation.invalidUrl =>
        context.l10n.user_nodeLocInvalidWebsite,
      String message => message,
      _ => null,
    };
  }

  String _message(Object error) {
    if (error is NodeLocProfileReadbackMismatchException) {
      return context.l10n.user_nodeLocReadbackMismatch;
    }
    if (error is NodeLocProfileMissingFieldException) {
      return context.l10n.user_nodeLocMissingFields;
    }
    if (error is NodeLocApiException) {
      if (error.statusCode == 401) return context.l10n.auth_loginExpiredRelogin;
      if (error.statusCode == 403) return context.l10n.forumPrefs_readOnly;
      if (error.statusCode == 429) return context.l10n.auth_nodeLocRateLimited;
    }
    return _controller!.profile == null || _controller!.readbackPending
        ? context.l10n.user_nodeLocLoadFailed
        : context.l10n.forumPrefs_saveFailed;
  }

  @override
  void dispose() {
    _controller?.removeListener(_changed);
    _controller?.dispose();
    _transport?.close(force: true);
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    final editable = !controller.busy && !controller.readbackPending;
    return PopScope<void>(
      canPop:
          _allowPop ||
          (!controller.busy &&
              (!controller.dirty || controller.readbackPending)),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(title: Text(context.l10n.profile_editProfile)),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (controller.invalidated)
                    Text(context.l10n.auth_loginExpiredRelogin)
                  else ...[
                    if (controller.profile != null) ...[
                      for (final field in NodeLocProfileField.values) ...[
                        TextField(
                          key: ValueKey(field),
                          controller: _inputs[field],
                          enabled: editable,
                          minLines: field == NodeLocProfileField.bio ? 4 : 1,
                          maxLines: field == NodeLocProfileField.bio ? 8 : 1,
                          keyboardType: field == NodeLocProfileField.website
                              ? TextInputType.url
                              : (field == NodeLocProfileField.bio
                                    ? TextInputType.multiline
                                    : TextInputType.text),
                          decoration: InputDecoration(
                            labelText: _label(field),
                            helperText: controller.profile!.value(field) == null
                                ? context.l10n.user_nodeLocFieldUnavailable
                                : null,
                            helperMaxLines: 3,
                            errorText: _fieldError(field),
                            errorMaxLines: 5,
                          ),
                          onChanged: (value) {
                            _saved = false;
                            controller.setValue(field, value);
                          },
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (!controller.readbackPending)
                        FilledButton(
                          onPressed:
                              editable &&
                                  controller.dirty &&
                                  controller.canRetry
                              ? () => _save()
                              : null,
                          child: Text(context.l10n.common_save),
                        ),
                    ],
                    if (controller.busy)
                      const Center(child: LoadingSpinner.standard()),
                    if (controller.readbackPending) ...[
                      Text(
                        controller.writeUncertain
                            ? context.l10n.user_nodeLocWriteUncertain
                            : context.l10n.user_nodeLocReadbackPending,
                      ),
                      TextButton(
                        onPressed: !controller.busy && controller.canRetry
                            ? () => _save(readback: true)
                            : null,
                        child: Text(context.l10n.common_retry),
                      ),
                    ],
                    if (controller.error case final error?) ...[
                      Text(
                        _message(error),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      if (controller.profile == null)
                        TextButton(
                          onPressed: !controller.busy && controller.canRetry
                              ? controller.load
                              : null,
                          child: Text(context.l10n.common_retry),
                        ),
                    ],
                    if (_saved) Text(context.l10n.forumPrefs_saved),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
