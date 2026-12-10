import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_invites.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_invites_controller.dart';
import '../services/nodeloc/nodeloc_invites_service.dart';
import '../utils/time_utils.dart';

class NodeLocInvitesPage extends StatefulWidget {
  const NodeLocInvitesPage({super.key, required this.auth});
  final NodeLocAuthController auth;

  @override
  State<NodeLocInvitesPage> createState() => _NodeLocInvitesPageState();
}

class _NodeLocInvitesPageState extends State<NodeLocInvitesPage> {
  NodeLocApiTransport? _transport;
  NodeLocInvitesController? _controller;
  final TextEditingController _codeInput = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _initialize();
  }

  void _initialize() {
    if (_controller != null) return;
    final transport = widget.auth.createTransport(
      widget.auth.session,
      Localizations.localeOf(context).toLanguageTag(),
    );
    _controller = NodeLocInvitesController(NodeLocInvitesService(transport));
    // 控制器只使用已创建的 transport；本页还负责关闭它。
    _transport = transport;
    unawaited(_controller!.refresh());
  }

  @override
  void didUpdateWidget(covariant NodeLocInvitesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.auth, widget.auth)) return;
    _release();
    _initialize();
  }

  void _release() {
    _controller?.dispose();
    _transport?.close(force: true);
    _controller = null;
    _transport = null;
  }

  @override
  void dispose() {
    _release();
    _codeInput.dispose();
    super.dispose();
  }

  String _label(NodeLocInviteCount field) => switch (field) {
    NodeLocInviteCount.invited => context.l10n.invite_nodeLocInvited,
    NodeLocInviteCount.effective => context.l10n.invite_nodeLocEffective,
    NodeLocInviteCount.pendingCount => context.l10n.invite_nodeLocPending,
    NodeLocInviteCount.monthInvited => context.l10n.invite_nodeLocMonthInvited,
    NodeLocInviteCount.monthEffective =>
      context.l10n.invite_nodeLocMonthEffective,
  };

  String _error(Object error) {
    if (error is NodeLocApiException) {
      if (error.statusCode == 401) return context.l10n.auth_loginExpiredRelogin;
      if (error.statusCode == 403) return context.l10n.invite_permissionDenied;
      if (error.statusCode == 429) return context.l10n.auth_nodeLocRateLimited;
    }
    return context.l10n.invite_nodeLocLoadFailed;
  }

  String _codeError(Object error) {
    if (error is NodeLocApiException) {
      if (error.statusCode == 401) return context.l10n.auth_loginExpiredRelogin;
      if (error.statusCode == 403) return context.l10n.invite_permissionDenied;
      if (error.statusCode == 429) return context.l10n.auth_nodeLocRateLimited;
    }
    return context.l10n.invite_nodeLocCodeSaveFailed;
  }

  Widget _section<T>(
    String title,
    NodeLocInviteRead<T> state,
    Future<void> Function() retry,
    Widget Function(T) content,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (state.busy) const Center(child: LoadingSpinner.standard()),
      if (state.value case final value?) content(value),
      if (state.error case final error?) ...[
        Text(
          _error(error),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        TextButton(
          onPressed: !state.busy && state.canRetry ? retry : null,
          child: Text(context.l10n.common_retry),
        ),
      ],
    ],
  );

  Widget _personal(NodeLocPersonalInvites value) {
    final inviteCode = value.code;
    final controller = _controller!;
    final codeInfo = value.inviteCode;
    final code = _codeInput.text.trim();
    final codeLength = code.runes.length;
    final validLength =
        (codeInfo?.minLength == null || codeLength >= codeInfo!.minLength!) &&
        (codeInfo?.maxLength == null || codeLength <= codeInfo!.maxLength!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          value.hasNoCode
              ? context.l10n.invite_nodeLocNoCode
              : inviteCode == null
              ? context.l10n.invite_nodeLocCodeOnWeb
              : context.l10n.invite_nodeLocCode(inviteCode),
        ),
        if (value.inviteCode?.custom case final custom?)
          Text(
            context.l10n.invite_nodeLocCodeType(
              custom
                  ? context.l10n.invite_nodeLocCustom
                  : context.l10n.invite_nodeLocDefault,
            ),
          ),
        if (value.inviteCode?.canChange case final canChange?)
          Text(
            context.l10n.invite_nodeLocCodeChange(
              canChange
                  ? context.l10n.invite_nodeLocCanChange
                  : context.l10n.invite_nodeLocCannotChange,
            ),
          ),
        if (codeInfo?.canChange == true) ...[
          const SizedBox(height: 12),
          InputFieldShell(
            child: TextField(
              controller: _codeInput,
              enabled: !controller.savingCode,
              onChanged: (_) => setState(() {}),
              textCapitalization: TextCapitalization.none,
              decoration: InputDecoration(
                labelText: context.l10n.invite_nodeLocCustomCode,
                helperText:
                    codeInfo?.minLength != null && codeInfo?.maxLength != null
                    ? context.l10n.invite_nodeLocCodeLength(
                        codeInfo!.minLength!,
                        codeInfo.maxLength!,
                      )
                    : null,
              ).withoutBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed:
                  controller.savingCode ||
                      !validLength ||
                      code.isEmpty ||
                      controller.invalidated
                  ? null
                  : () => controller.saveCode(code),
              child: Text(
                controller.savingCode
                    ? context.l10n.invite_nodeLocCodeSaving
                    : context.l10n.invite_nodeLocCodeSave,
              ),
            ),
          ),
          if (controller.savingCode)
            const Center(child: LoadingSpinner.standard()),
          if (controller.lastCodeAvailable == false)
            Text(
              context.l10n.invite_nodeLocCodeUnavailable,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
        if (controller.savedCode case final saved?)
          Text(context.l10n.invite_nodeLocCodeSaved(saved)),
        if (controller.codeError case final error?)
          Text(
            _codeError(error),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (codeInfo?.canChange == false && codeInfo?.blocked == 'cooldown')
          Text(
            codeInfo?.nextChangeAt != null
                ? context.l10n.invite_nodeLocCodeCooldown(
                    _formatTime(codeInfo!.nextChangeAt!),
                  )
                : context.l10n.invite_nodeLocCodeCoolingDown,
          ),
        for (final field in NodeLocInviteCount.values)
          if (value.count(field) case final count?)
            ListTile(title: Text(_label(field)), trailing: Text('$count')),
        if (value.friends.isNotEmpty) ...[
          Text(
            context.l10n.invite_nodeLocFriends,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final friend in value.friends)
            ListTile(
              title: Text(
                friend.username ?? context.l10n.invite_nodeLocUnknownUser,
              ),
              subtitle: Text(
                [
                  if (friend.stage case final stage?)
                    context.l10n.invite_nodeLocStage(stage),
                  if (friend.joinedAt case final joined?) _formatTime(joined),
                  if (friend.expiresAt case final expires?)
                    context.l10n.invite_nodeLocExpires(_formatTime(expires)),
                ].join(' · '),
              ),
            ),
        ],
        if (value.board.isNotEmpty) ...[
          Text(
            context.l10n.invite_nodeLocBoard,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final entry in value.board)
            ListTile(
              title: Text(
                (entry.name?.isNotEmpty == true
                        ? entry.name
                        : entry.username) ??
                    context.l10n.invite_nodeLocUnknownUser,
              ),
              leading: entry.rank != null
                  ? CircleAvatar(child: Text('${entry.rank}'))
                  : null,
              trailing: entry.effective != null
                  ? Text('${entry.effective}')
                  : null,
            ),
        ],
      ],
    );
  }

  String _formatTime(String value) =>
      TimeUtils.formatDetailTime(TimeUtils.parseUtcTime(value));

  Widget _inviteList(NodeLocInvites value) => value.items.isEmpty
      ? AppEmptyState(
          icon: const Icon(Icons.mail_outline),
          title: context.l10n.invite_nodeLocEmpty,
        )
      : Column(
          children: [
            for (final invite in value.items)
              ListTile(
                title: Text(
                  invite.code ?? context.l10n.invite_nodeLocUnknownCode,
                ),
                subtitle: Text(
                  [
                    if (invite.personal == true)
                      context.l10n.invite_nodeLocPersonal,
                    if (invite.personal == false)
                      context.l10n.invite_nodeLocShared,
                    if (invite.revoked == true)
                      context.l10n.invite_nodeLocRevoked,
                    if (invite.revoked == false)
                      context.l10n.invite_nodeLocNotRevoked,
                    if (invite.requiresReview == true)
                      context.l10n.invite_nodeLocRequiresReview,
                    if (invite.useCount != null && invite.hasMaxUses)
                      context.l10n.invite_nodeLocUses(
                        invite.useCount!,
                        invite.maxUses == null
                            ? context.l10n.invite_nodeLocUnlimited
                            : '${invite.maxUses}',
                      ),
                    if (invite.createdAt case final created?)
                      context.l10n.invite_nodeLocCreated(_formatTime(created)),
                    if (invite.expiresAt case final expires?)
                      context.l10n.invite_nodeLocExpiresAt(
                        _formatTime(expires),
                      ),
                    if (invite.hasExpiry && invite.expiresAt == null)
                      context.l10n.invite_nodeLocNoExpiry,
                  ].join(' · '),
                ),
              ),
          ],
        );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller!,
    builder: (context, _) {
      final controller = _controller!;
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(
          title: Text(context.l10n.invite_nodeLocTitle),
          actions: [
            IconButton(
              tooltip: context.l10n.common_refresh,
              onPressed:
                  controller.invalidated ||
                      controller.invites.busy ||
                      controller.personal.busy ||
                      (!controller.invites.canRetry &&
                          !controller.personal.canRetry)
                  ? null
                  : controller.refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: M3eRefreshIndicator(
                onRefresh: controller.refresh,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (controller.invalidated)
                      Text(context.l10n.auth_loginExpiredRelogin)
                    else ...[
                      _section(
                        context.l10n.invite_nodeLocOverview,
                        controller.personal,
                        controller.loadPersonal,
                        _personal,
                      ),
                      const SizedBox(height: 24),
                      _section(
                        context.l10n.invite_nodeLocList,
                        controller.invites,
                        controller.loadInvites,
                        _inviteList,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
