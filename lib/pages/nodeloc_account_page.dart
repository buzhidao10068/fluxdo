import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_account_settings.dart';
import '../services/nodeloc/nodeloc_account_controller.dart';
import '../services/nodeloc/nodeloc_account_service.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../utils/dialog_utils.dart';
import '../utils/time_utils.dart';

class NodeLocAccountPage extends StatefulWidget {
  const NodeLocAccountPage({super.key, required this.auth});
  final NodeLocAuthController auth;

  @override
  State<NodeLocAccountPage> createState() => _NodeLocAccountPageState();
}

class _NodeLocAccountPageState extends State<NodeLocAccountPage>
    with WidgetsBindingObserver {
  NodeLocApiTransport? _transport;
  NodeLocAccountController? _controller;
  NodeLocAccountController get controller => _controller!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    WidgetsBinding.instance.addObserver(this);
    final transport = widget.auth.createTransport(
      widget.auth.session,
      Localizations.localeOf(context).toLanguageTag(),
    );
    _transport = transport;
    _controller = NodeLocAccountController(NodeLocAccountService(transport));
    unawaited(controller.load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      controller.clearSecrets(background: true);
    }
  }

  Future<List<String>?> _input(
    String title,
    List<String> labels, {
    List<String>? values,
    bool secret = false,
    String? help,
  }) => showAppDialog<List<String>>(
    context: context,
    builder: (_) => _AccountInputDialog(
      controller: controller,
      title: title,
      labels: labels,
      values: values,
      secret: secret,
      help: help,
    ),
  );

  Future<({NodeLocVerificationMethod method, String value})?> _verify() async {
    final result = await _input(
      context.l10n.user_accountReauth,
      [context.l10n.forumPrefs_password, context.l10n.user_accountCode],
      secret: true,
      help: context.l10n.user_accountReauthHelp,
    );
    if (!mounted || controller.invalidated || result == null) return null;
    return result.first.isNotEmpty
        ? (method: NodeLocVerificationMethod.password, value: result.first)
        : (method: NodeLocVerificationMethod.code, value: result.last.trim());
  }

  Future<bool> _confirm(String title, String body) async {
    final result = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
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
    return mounted && !controller.invalidated && result == true;
  }

  Future<void> _editStatus() async {
    final status = controller.data!.status;
    final result = await _input(
      context.l10n.forumPrefs_status,
      [
        context.l10n.forumPrefs_statusEmoji,
        context.l10n.forumPrefs_statusDescription,
      ],
      values: [status.emoji, status.text],
    );
    if (!mounted || result == null) return;
    await controller.setStatus(
      NodeLocActivityStatus(
        emoji: result[0],
        text: result[1],
        pause: status.pause,
        expiresAt: status.expiresAt,
      ),
      _verify,
    );
  }

  Future<void> _securityAction(
    Future<bool> Function(String, NodeLocRequestVerification) operation,
    String title, {
    bool allowBackupCode = true,
  }) async {
    final result = await _input(
      title,
      [
        allowBackupCode
            ? context.l10n.user_accountCode
            : context.l10n.forumPrefs_verificationCode,
      ],
      secret: true,
      help: allowBackupCode ? context.l10n.user_accountCodeHelp : null,
    );
    if (!mounted || result == null) return;
    await operation(result.single.trim(), _verify);
  }

  String _messagePolicyLabel(NodeLocMessagePolicy policy) => switch (policy) {
    NodeLocMessagePolicy.everyone => context.l10n.user_accountMessagesEveryone,
    NodeLocMessagePolicy.following =>
      context.l10n.user_accountMessagesFollowing,
    NodeLocMessagePolicy.nobody => context.l10n.user_accountMessagesNobody,
  };

  Future<void> _editMessagePolicy() async {
    final selected = await showAppDialog<NodeLocMessagePolicy>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.forumPrefs_allowMessages),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final policy in NodeLocMessagePolicy.values)
              ListTile(
                title: Text(_messagePolicyLabel(policy)),
                selected: controller.data?.settings.messagePolicy == policy,
                onTap: () => Navigator.of(dialogContext).pop(policy),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null) return;
    await controller.setMessagePolicy(selected, _verify);
  }

  String _booleanLabel(NodeLocBooleanPreference field) => switch (field) {
    NodeLocBooleanPreference.allowFollow =>
      context.l10n.user_accountAllowFollow,
    NodeLocBooleanPreference.searchIndex =>
      context.l10n.user_accountSearchIndex,
    NodeLocBooleanPreference.showUpvotes =>
      context.l10n.user_accountShowUpvotes,
    NodeLocBooleanPreference.showJoinedNodes =>
      context.l10n.user_accountShowNodes,
    NodeLocBooleanPreference.showOnline => context.l10n.user_accountShowOnline,
    NodeLocBooleanPreference.showLevel => context.l10n.user_accountShowLevel,
    NodeLocBooleanPreference.showAdult => context.l10n.user_accountShowAdult,
    NodeLocBooleanPreference.showSignatures =>
      context.l10n.user_accountShowSignatures,
    NodeLocBooleanPreference.nodeTint => context.l10n.user_accountNodeTint,
    NodeLocBooleanPreference.historyPaused =>
      context.l10n.user_accountHistoryPaused,
  };

  String _notificationLabel(String event) => switch (event) {
    'bookmark' => context.l10n.user_accountNotifyBookmark,
    'energy' => context.l10n.user_accountNotifyEnergy,
    'follow' => context.l10n.user_accountNotifyFollow,
    'followed_topic' => context.l10n.user_accountNotifyFollowedTopic,
    'level' => context.l10n.user_accountNotifyLevel,
    'mention' => context.l10n.user_accountNotifyMention,
    'message' => context.l10n.user_accountNotifyMessage,
    'mod' => context.l10n.user_accountNotifyMod,
    'node_announce' => context.l10n.user_accountNotifyAnnouncement,
    'node_hot_topic' => context.l10n.user_accountNotifyHotTopic,
    'node_topic' => context.l10n.user_accountNotifyNodeTopic,
    'reply' => context.l10n.user_accountNotifyReply,
    'reply_comment' => context.l10n.user_accountNotifyComment,
    'repost' => context.l10n.user_accountNotifyRepost,
    'safe' => context.l10n.user_accountNotifySafe,
    'trade' => context.l10n.user_accountNotifyTrade,
    'vote' => context.l10n.user_accountNotifyVote,
    'watching' => context.l10n.user_accountNotifyWatching,
    _ => event,
  };

  String _channelLabel(NodeLocNotificationChannel channel) => switch (channel) {
    NodeLocNotificationChannel.site => context.l10n.user_accountChannelSite,
    NodeLocNotificationChannel.mail => context.l10n.forumPrefs_emails,
    NodeLocNotificationChannel.tg => context.l10n.user_accountChannelTelegram,
  };

  String _error(NodeLocAccountFailure failure) => switch (failure) {
    NodeLocAccountFailure.forbidden => context.l10n.forumPrefs_readOnly,
    NodeLocAccountFailure.validation => context.l10n.user_accountInvalid,
    NodeLocAccountFailure.rateLimited => context.l10n.auth_nodeLocRateLimited,
    NodeLocAccountFailure.uncertain => context.l10n.user_nodeLocWriteUncertain,
    NodeLocAccountFailure.secretLost =>
      context.l10n.user_accountSecurityRecovery,
    NodeLocAccountFailure.reauth => context.l10n.user_accountReauthFailed,
    NodeLocAccountFailure.request => context.l10n.auth_nodeLocRequestFailed,
  };

  Widget _detail(String label, String value) => ListTile(
    title: Text(label),
    subtitle: SelectableText(
      value.isEmpty ? context.l10n.user_accountNotSet : value,
    ),
  );
  String _yesNo(bool value) =>
      value ? context.l10n.user_accountYes : context.l10n.user_accountNo;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    _transport?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final data = controller.data;
      final writable = controller.canWrite;
      final securityWritable = writable && !controller.securityRecoveryRequired;
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(title: Text(context.l10n.user_accountSettings)),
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
                    if (controller.busy)
                      const Center(child: LoadingSpinner.standard()),
                    if (controller.failure case final failure?)
                      Text(_error(failure)),
                    if (controller.readbackPending)
                      Text(context.l10n.user_accountReadback),
                    TextButton(
                      onPressed: controller.canRequest ? controller.load : null,
                      child: Text(context.l10n.common_refresh),
                    ),
                    if (data != null) ...[
                      ExpansionTile(
                        title: Text(context.l10n.user_accountDetails),
                        children: [
                          _detail(
                            context.l10n.user_accountCreated,
                            TimeUtils.formatDetailTime(data.account.createdAt),
                          ),
                          _detail(
                            context.l10n.user_accountHasPassword,
                            _yesNo(data.account.hasPassword),
                          ),
                          _detail(
                            context.l10n.user_accountPasswordChanged,
                            TimeUtils.formatDetailTime(
                              data.account.passwordChangedAt,
                            ),
                          ),
                          _detail(
                            context.l10n.forumPrefs_pendingEmail,
                            data.account.pendingEmail,
                          ),
                          _detail(
                            context.l10n.user_accountPhone,
                            data.account.phone,
                          ),
                          _detail(
                            context.l10n.forumPrefs_avatar,
                            data.avatar.avatarUrl ?? '',
                          ),
                          _detail(
                            context.l10n.user_accountCover,
                            data.avatar.coverUrl ??
                                data.account.avatar.coverUrl ??
                                '',
                          ),
                        ],
                      ),
                      ExpansionTile(
                        title: Text(context.l10n.user_accountPrivacy),
                        children: [
                          if (data.settings.messagePolicy case final policy?)
                            ListTile(
                              key: const ValueKey('message_policy'),
                              title: Text(
                                context.l10n.forumPrefs_allowMessages,
                              ),
                              subtitle: Text(_messagePolicyLabel(policy)),
                              onTap: writable ? _editMessagePolicy : null,
                            ),
                          for (final entry in data.settings.booleans.entries)
                            M3eSwitchListTile(
                              key: ValueKey(entry.key),
                              title: Text(_booleanLabel(entry.key)),
                              value: entry.value,
                              onChanged: writable
                                  ? (value) => controller.setBoolean(
                                      entry.key,
                                      value,
                                      _verify,
                                    )
                                  : null,
                            ),
                        ],
                      ),
                      ExpansionTile(
                        title: Text(context.l10n.user_accountNotifications),
                        children: [
                          for (final entry
                              in data.settings.notifications.defaults.entries)
                            ExpansionTile(
                              title: Text(_notificationLabel(entry.key)),
                              children: [
                                for (final preference
                                    in data.settings.notifications.entries
                                        .where(
                                          (item) => item.event == entry.key,
                                        ))
                                  M3eSwitchListTile(
                                    key: ValueKey(preference.key),
                                    title: Text(
                                      _channelLabel(preference.channel),
                                    ),
                                    value: data.settings.notifications.value(
                                      preference,
                                    ),
                                    onChanged: writable
                                        ? (value) => controller.setNotification(
                                            preference,
                                            value,
                                            _verify,
                                          )
                                        : null,
                                  ),
                              ],
                            ),
                          _detail(
                            context.l10n.user_accountQuiet,
                            _yesNo(data.settings.delivery.quiet),
                          ),
                          _detail(
                            context.l10n.user_accountQuietHours,
                            '${data.settings.delivery.quietFrom} – ${data.settings.delivery.quietTo} (${data.settings.delivery.timezone})',
                          ),
                          _detail(
                            context.l10n.user_accountSkipSeen,
                            _yesNo(data.settings.delivery.skipSeen),
                          ),
                        ],
                      ),
                      ExpansionTile(
                        title: Text(context.l10n.forumPrefs_status),
                        children: [
                          _detail(
                            context.l10n.forumPrefs_statusDescription,
                            '${data.status.emoji} ${data.status.text}'.trim(),
                          ),
                          _detail(
                            context.l10n.forumPrefs_statusExpiry,
                            TimeUtils.formatDetailTime(data.status.expiresAt),
                          ),
                          M3eSwitchListTile(
                            title: Text(context.l10n.user_accountStatusPause),
                            value: data.status.pause,
                            onChanged: writable
                                ? (value) => controller.setStatus(
                                    NodeLocActivityStatus(
                                      emoji: data.status.emoji,
                                      text: data.status.text,
                                      pause: value,
                                      expiresAt: data.status.expiresAt,
                                    ),
                                    _verify,
                                  )
                                : null,
                          ),
                          TextButton(
                            onPressed: writable ? _editStatus : null,
                            child: Text(context.l10n.common_edit),
                          ),
                          TextButton(
                            onPressed: writable
                                ? () async {
                                    if (await _confirm(
                                      context.l10n.user_accountClearStatus,
                                      context
                                          .l10n
                                          .user_accountClearStatusConfirm,
                                    )) {
                                      await controller.clearStatus(_verify);
                                    }
                                  }
                                : null,
                            child: Text(context.l10n.user_accountClearStatus),
                          ),
                        ],
                      ),
                      ExpansionTile(
                        title: Text(context.l10n.forumPrefs_sessions),
                        children: [
                          for (final session in data.sessions)
                            ListTile(
                              title: Text(session.userAgent),
                              subtitle: Text(
                                '${session.ip}\n${TimeUtils.formatDetailTime(session.lastSeenAt)}',
                              ),
                              trailing: session.current
                                  ? Text(context.l10n.forumPrefs_currentSession)
                                  : TextButton(
                                      onPressed: writable
                                          ? () async {
                                              if (await _confirm(
                                                context.l10n.user_accountRevoke,
                                                context
                                                    .l10n
                                                    .user_accountRevokeConfirm,
                                              )) {
                                                await controller.revoke(
                                                  session,
                                                  _verify,
                                                );
                                              }
                                            }
                                          : null,
                                      child: Text(
                                        context.l10n.user_accountRevoke,
                                      ),
                                    ),
                            ),
                          TextButton(
                            onPressed:
                                writable && data.sessions.any((s) => !s.current)
                                ? () async {
                                    if (await _confirm(
                                      context.l10n.user_accountRevokeOthers,
                                      context
                                          .l10n
                                          .user_accountRevokeOthersConfirm,
                                    )) {
                                      await controller.revokeOthers(_verify);
                                    }
                                  }
                                : null,
                            child: Text(context.l10n.user_accountRevokeOthers),
                          ),
                        ],
                      ),
                      ExpansionTile(
                        title: Text(context.l10n.forumPrefs_twoFactor),
                        children: [
                          _detail(
                            context.l10n.user_accountTwoFactorEnabled,
                            _yesNo(data.twoFactor.enabled),
                          ),
                          _detail(
                            context.l10n.user_accountBackupCount,
                            '${data.twoFactor.backupCodesLeft}',
                          ),
                          if (controller.securityRecoveryRequired)
                            Text(context.l10n.user_accountSecurityRecovery),
                          if (controller.hasPendingEnrollment) ...[
                            Text(context.l10n.user_accountEnrollmentHelp),
                            if (controller.enrollment case final enrollment?)
                              SelectableText(enrollment.secret),
                            TextButton(
                              onPressed: securityWritable
                                  ? () => _securityAction(
                                      controller.enableTwoFactor,
                                      context.l10n.user_accountEnable,
                                      allowBackupCode: false,
                                    )
                                  : null,
                              child: Text(context.l10n.user_accountEnable),
                            ),
                          ] else if (!data.twoFactor.enabled)
                            TextButton(
                              onPressed: securityWritable
                                  ? () => controller.startTwoFactor(_verify)
                                  : null,
                              child: Text(context.l10n.user_accountSetup),
                            ),
                          if (controller.backupCodes.isNotEmpty) ...[
                            Text(context.l10n.user_accountBackupHelp),
                            SelectableText(controller.backupCodes.join('\n')),
                            TextButton(
                              onPressed: () => controller.clearSecrets(),
                              child: Text(context.l10n.user_accountCodesSaved),
                            ),
                          ],
                          if (data.twoFactor.enabled) ...[
                            TextButton(
                              onPressed:
                                  securityWritable &&
                                      controller.backupCodes.isEmpty
                                  ? () async {
                                      if (await _confirm(
                                        context.l10n.user_accountRegenerate,
                                        context
                                            .l10n
                                            .user_accountRegenerateConfirm,
                                      )) {
                                        if (!context.mounted) return;
                                        await _securityAction(
                                          controller.regenerateCodes,
                                          context.l10n.user_accountRegenerate,
                                        );
                                      }
                                    }
                                  : null,
                              child: Text(context.l10n.user_accountRegenerate),
                            ),
                            TextButton(
                              onPressed: securityWritable
                                  ? () async {
                                      if (await _confirm(
                                        context.l10n.user_accountDisable,
                                        context.l10n.user_accountDisableConfirm,
                                      )) {
                                        if (!context.mounted) return;
                                        await _securityAction(
                                          controller.disableTwoFactor,
                                          context.l10n.user_accountDisable,
                                        );
                                      }
                                    }
                                  : null,
                              child: Text(context.l10n.user_accountDisable),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 对话框拥有输入器；页面失效或应用退入后台时关闭并清空敏感输入。
class _AccountInputDialog extends StatefulWidget {
  const _AccountInputDialog({
    required this.controller,
    required this.title,
    required this.labels,
    this.values,
    this.secret = false,
    this.help,
  });
  final NodeLocAccountController controller;
  final String title;
  final List<String> labels;
  final List<String>? values;
  final bool secret;
  final String? help;
  @override
  State<_AccountInputDialog> createState() => _AccountInputDialogState();
}

class _AccountInputDialogState extends State<_AccountInputDialog>
    with WidgetsBindingObserver {
  late final List<TextEditingController> inputs;
  bool closing = false;
  @override
  void initState() {
    super.initState();
    inputs = List.generate(
      widget.labels.length,
      (index) => TextEditingController(text: widget.values?[index] ?? ''),
    );
    widget.controller.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
  }

  void _changed() {
    if (widget.controller.invalidated) _cancel();
  }

  void _cancel() {
    for (final input in inputs) {
      input.clear();
    }
    if (!mounted || closing) return;
    closing = true;
    Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.secret && state != AppLifecycleState.resumed) _cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_changed);
    for (final input in inputs) {
      input.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.help case final help?) Text(help),
          for (var index = 0; index < inputs.length; index++)
            TextField(
              controller: inputs[index],
              obscureText: widget.secret,
              autocorrect: !widget.secret,
              enableSuggestions: !widget.secret,
              decoration: InputDecoration(labelText: widget.labels[index]),
              onChanged: (_) => setState(() {}),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _cancel, child: Text(context.l10n.common_cancel)),
      TextButton(
        onPressed:
            !widget.secret ||
                inputs.where((input) => input.text.trim().isNotEmpty).length ==
                    1
            ? () {
                if (widget.controller.invalidated || closing) return;
                closing = true;
                final values = inputs.map((input) => input.text).toList();
                for (final input in inputs) {
                  input.clear();
                }
                Navigator.of(context).pop(values);
              }
            : null,
        child: Text(context.l10n.common_confirm),
      ),
    ],
  );
}
