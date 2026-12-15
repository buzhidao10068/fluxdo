import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';

import '../l10n/s.dart';
import '../models/nodeloc_auth.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_auth_controller.dart';
import '../services/nodeloc/nodeloc_auth_service.dart';
import '../services/nodeloc/nodeloc_app_login.dart';
import '../services/storage/secret_store.dart';
import '../utils/dialog_utils.dart';
import '../widgets/auth/nodeloc_captcha_page.dart';
import '../widgets/auth/nodeloc_app_login_page.dart';
import 'nodeloc_me_page.dart';
import 'nodeloc_account_page.dart';
import 'nodeloc_account_export_page.dart';
import 'nodeloc_bookmarks_page.dart';
import 'nodeloc_history_page.dart';
import 'nodeloc_invites_page.dart';

class NodeLocAuthPage extends StatefulWidget {
  const NodeLocAuthPage({
    super.key,
    required this.auth,
    this.solveCaptcha,
    this.openLoginWindow,
  });
  final NodeLocAuthController auth;
  final Future<String?> Function(NodeLocCaptchaConfig)? solveCaptcha;
  final Future<Uri?> Function(NodeLocAppLoginAttempt)? openLoginWindow;

  @override
  State<NodeLocAuthPage> createState() => _NodeLocAuthPageState();
}

class _NodeLocAuthPageState extends State<NodeLocAuthPage> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _submitting = false;
  bool _needsCode = false;
  bool _forceCaptcha = false;
  int _failures = 0;
  Object? _error;
  Timer? _retryTimer;
  String get _language => Localizations.localeOf(context).toLanguageTag();

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_scheduleRetry);
    _scheduleRetry();
  }

  Future<void> _submit() async {
    if (_submitting || widget.auth.busy) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final transport = widget.auth.createTransport(
      widget.auth.session,
      _language,
    );
    try {
      final config = await NodeLocAuthService(transport).captcha();
      if (!mounted) return;
      String? captcha;
      if (_forceCaptcha || config.requiredForLogin(_failures)) {
        if (config.provider != 'hcaptcha' ||
            config.siteKey?.isNotEmpty != true) {
          throw const FormatException('不支持的验证码配置');
        }
        captcha =
            await (widget.solveCaptcha?.call(config) ??
                Navigator.of(context).push<String>(
                  InteractionPageRoute(
                    builder: (_) => NodeLocCaptchaPage(
                      config: config,
                      site: widget.auth.session.site,
                    ),
                  ),
                ));
        if (!mounted || captcha == null) return;
      }
      await widget.auth.login(
        language: _language,
        login: _login.text.trim(),
        password: _password.text,
        code: _code.text.trim(),
        captcha: captcha,
      );
      if (!mounted) return;
      if (widget.auth.user != null) {
        _password.clear();
        _code.clear();
        _needsCode = false;
        _forceCaptcha = false;
        _failures = 0;
      } else {
        _failures++;
        final failure = widget.auth.error;
        if (failure is NodeLocApiException) {
          _needsCode =
              _needsCode ||
              failure.code == 'second_factor_required' ||
              failure.code == 'second_factor_invalid';
          _forceCaptcha =
              failure.code == 'captcha_required' ||
              failure.code == 'captcha_invalid';
        }
      }
      _error = widget.auth.error;
      _scheduleRetry();
    } catch (failure) {
      _error = failure;
      widget.auth.recordFailure(failure);
      _scheduleRetry();
    } finally {
      transport.close(force: true);
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final retryAt = widget.auth.retryAt;
    if (retryAt == null) return;
    final wait = retryAt.difference(DateTime.now());
    if (wait.isNegative) return;
    _retryTimer = Timer(wait, () {
      if (mounted) setState(() {});
    });
  }

  Future<void> _webLogin() async {
    if (_submitting || widget.auth.busy) return;
    setState(() => _error = null);
    await widget.auth.loginWithEmbeddedBrowser(
      language: _language,
      openWindow: (attempt) async {
        final result =
            await (widget.openLoginWindow?.call(attempt) ??
                Navigator.of(context).push<Uri>(
                  InteractionPageRoute(
                    builder: (_) => NodeLocAppLoginPage(attempt: attempt),
                  ),
                ));
        return mounted ? result : null;
      },
    );
    if (!mounted) return;
    if (widget.auth.user != null) {
      _password.clear();
      _code.clear();
      _needsCode = false;
      _forceCaptcha = false;
      _failures = 0;
    }
    setState(() => _error = widget.auth.error);
    _scheduleRetry();
  }

  Future<void> _discardRecovery() async {
    final auth = widget.auth;
    final scope = auth.session.scope;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.auth_nodeLocResetCredential),
        content: Text(context.l10n.auth_nodeLocResetCredentialConfirm),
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
    if (!mounted || confirmed != true || !auth.session.isCurrent(scope)) return;
    setState(() => _error = null);
    await auth.discardRecoveryCredential();
  }

  String _message(Object error) {
    final l10n = context.l10n;
    if (error is SecretStoreException) return l10n.auth_nodeLocStorageError;
    if (error is NodeLocAppLoginException) {
      return l10n.auth_nodeLocWebLoginFailed;
    }
    if (error is NodeLocApiException) {
      if (error.statusCode == 429) return l10n.auth_nodeLocRateLimited;
      return switch (error.code) {
        'second_factor_required' => l10n.login_secondFactorRequired,
        'second_factor_invalid' => l10n.login_secondFactorFailed,
        'invalid_credentials' => l10n.login_invalidCredentials,
        'invalid_code' => l10n.auth_nodeLocWebLoginFailed,
        'unauthorized' => l10n.auth_loginExpiredRelogin,
        'captcha_required' ||
        'captcha_invalid' => l10n.auth_nodeLocCaptchaRetry,
        'captcha_unavailable' => l10n.auth_nodeLocCaptchaUnavailable,
        'email_not_verified' => l10n.auth_nodeLocEmailUnverified,
        'pending_approval' => l10n.login_notApproved,
        'registration_rejected' => l10n.auth_nodeLocRejected,
        'suspended' => l10n.auth_nodeLocSuspended,
        _ => l10n.auth_nodeLocRequestFailed,
      };
    }
    if (error is NodeLocTransportException) return l10n.login_networkError;
    return l10n.auth_nodeLocRequestFailed;
  }

  @override
  void dispose() {
    widget.auth.removeListener(_scheduleRetry);
    _retryTimer?.cancel();
    _login.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.auth,
    builder: (context, _) {
      final auth = widget.auth;
      final busy = _submitting || auth.busy;
      final error = _error ?? auth.error;
      final canRetry =
          auth.retryAt == null || !DateTime.now().isBefore(auth.retryAt!);
      return Scaffold(
        backgroundColor: PageBackgroundScope.contentColor(
          context,
          Theme.of(context).scaffoldBackgroundColor,
        ),
        appBar: AppBar(title: Text(context.l10n.auth_nodeLocAccount)),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (auth.user case final user?) ...[
                    Text(
                      user.username,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) => NodeLocMePage(auth: auth),
                                ),
                              ),
                        child: Text(context.l10n.profile_editProfile),
                      ),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) => NodeLocBookmarksPage(
                                    createTransport: (language) =>
                                        auth.createTransport(
                                          auth.session,
                                          language,
                                        ),
                                  ),
                                ),
                              ),
                        child: Text(context.l10n.bookmark_nodeLocTitle),
                      ),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) => NodeLocHistoryPage(
                                    createTransport: (language) =>
                                        auth.createTransport(
                                          auth.session,
                                          language,
                                        ),
                                  ),
                                ),
                              ),
                        child: Text(context.l10n.browsingHistory_title),
                      ),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) =>
                                      NodeLocAccountPage(auth: auth),
                                ),
                              ),
                        child: Text(context.l10n.user_accountSettings),
                      ),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) =>
                                      NodeLocInvitesPage(auth: auth),
                                ),
                              ),
                        child: Text(context.l10n.invite_nodeLocTitle),
                      ),
                    if (auth.session.scope.userId == user.id)
                      OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.of(context).push<void>(
                                InteractionPageRoute(
                                  builder: (_) =>
                                      NodeLocAccountExportPage(auth: auth),
                                ),
                              ),
                        child: Text(context.l10n.user_nodeLocExportTitle),
                      ),
                    FilledButton(
                      onPressed: busy || !canRetry
                          ? null
                          : () async {
                              setState(() => _error = null);
                              await auth.logout(_language);
                              _scheduleRetry();
                            },
                      child: Text(context.l10n.common_logout),
                    ),
                  ] else if (auth.recoveryPending) ...[
                    Text(
                      auth.hasInvalidCredential
                          ? context.l10n.auth_nodeLocInvalidCredential
                          : context.l10n.auth_nodeLocRestorePending,
                    ),
                    TextButton(
                      onPressed: busy ? null : _discardRecovery,
                      child: Text(context.l10n.auth_nodeLocResetCredential),
                    ),
                    TextButton(
                      onPressed: busy || !canRetry
                          ? null
                          : () async {
                              setState(() => _error = null);
                              await auth.restore(_language);
                              _scheduleRetry();
                            },
                      child: Text(context.l10n.common_retry),
                    ),
                  ] else ...[
                    TextField(
                      controller: _login,
                      enabled: !busy,
                      autofillHints: const [AutofillHints.username],
                      decoration: InputDecoration(
                        labelText: context.l10n.login_identifier,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _password,
                      enabled: !busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: context.l10n.login_password,
                      ),
                    ),
                    if (_needsCode) ...[
                      const SizedBox(height: 16),
                      TextField(
                        controller: _code,
                        enabled: !busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: context.l10n.auth_nodeLocSecondFactor,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ListenableBuilder(
                      listenable: Listenable.merge([_login, _password]),
                      builder: (context, _) => FilledButton(
                        onPressed:
                            busy ||
                                !canRetry ||
                                _login.text.trim().isEmpty ||
                                _password.text.isEmpty
                            ? null
                            : _submit,
                        child: Text(context.l10n.common_login),
                      ),
                    ),
                    Text(context.l10n.auth_nodeLocSessionLifetime),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: busy || !canRetry ? null : _webLogin,
                      child: Text(context.l10n.auth_nodeLocWebLogin),
                    ),
                    Text(context.l10n.auth_nodeLocWebLoginNotice),
                  ],
                  if (busy) const Center(child: LoadingSpinner.standard()),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        _message(error),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
