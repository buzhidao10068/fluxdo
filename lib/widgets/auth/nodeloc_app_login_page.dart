import 'dart:async';
import 'dart:io';

import 'package:common_ui/common_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../services/nodeloc/nodeloc_app_login.dart';
import '../../services/windows_webview_environment_service.dart';

/// 网页只负责授权，不读取 Cookie，也不向网页注入社区 Bearer。
class NodeLocAppLoginPage extends StatefulWidget {
  const NodeLocAppLoginPage({super.key, required this.attempt});
  final NodeLocAppLoginAttempt attempt;

  @override
  State<NodeLocAppLoginPage> createState() => _NodeLocAppLoginPageState();
}

class _NodeLocAppLoginPageState extends State<NodeLocAppLoginPage> {
  bool _ready = false;
  bool _failed = false;
  bool _finished = false;
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    // 插件日志默认包含导航 URL（可能含 code）；关闭后不恢复，涵盖退场事件。
    PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
    final remaining = widget.attempt.expiresAt.difference(DateTime.now());
    _expiry = Timer(remaining.isNegative ? Duration.zero : remaining, _fail);
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      if (Platform.isWindows) {
        final service = WindowsWebViewEnvironmentService.instance;
        await service.initialize();
        if (service.environment == null) throw StateError('WebView2 不可用');
      }
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    if (!mounted || _finished) return;
    widget.attempt.cancel();
    _expiry?.cancel();
    setState(() => _failed = true);
  }

  bool _receive(Uri? uri) {
    if (uri?.scheme != 'nodeloc') return false;
    if (!_finished && !_failed && mounted) {
      _finished = true;
      _expiry?.cancel();
      // 精确回调与 state 校验由 attempt 统一执行，错误也只消费一次。
      Navigator.of(context).pop(uri);
    }
    return true;
  }

  @override
  void dispose() {
    _expiry?.cancel();
    if (!_finished) widget.attempt.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Uri>(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop && !_finished) {
        _finished = true;
        widget.attempt.cancel();
        _expiry?.cancel();
      }
    },
    child: Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(title: Text(context.l10n.auth_nodeLocWebLogin)),
      body: SafeArea(
        child: _failed
            ? Center(child: Text(context.l10n.auth_nodeLocWebLoginFailed))
            : !_ready
            ? const Center(child: LoadingSpinner.standard())
            : InAppWebView(
                webViewEnvironment: Platform.isWindows
                    ? WindowsWebViewEnvironmentService.instance.environment
                    : null,
                initialUrlRequest: URLRequest(
                  url: WebUri(widget.attempt.authorizationUri.toString()),
                ),
                initialSettings: InAppWebViewSettings(
                  incognito: true,
                  sharedCookiesEnabled: false,
                  thirdPartyCookiesEnabled: true,
                  useShouldOverrideUrlLoading: true,
                  javaScriptCanOpenWindowsAutomatically: false,
                  supportMultipleWindows: true,
                  isInspectable: false,
                ),
                shouldOverrideUrlLoading: (_, action) async {
                  final uri = Uri.tryParse(action.request.url.toString());
                  if (action.isForMainFrame && _receive(uri)) {
                    return NavigationActionPolicy.CANCEL;
                  }
                  if (_finished || _failed) {
                    return NavigationActionPolicy.CANCEL;
                  }
                  return uri != null &&
                          ((uri.scheme == 'https' && uri.userInfo.isEmpty) ||
                              uri.toString() == 'about:blank')
                      ? NavigationActionPolicy.ALLOW
                      : NavigationActionPolicy.CANCEL;
                },
                // WebView2 的自定义协议不一定经过普通 HTTP 导航回调。
                onLaunchingExternalUriScheme: (_, request) async {
                  final origin = Uri.tryParse(
                    request.initiatingOrigin?.toString() ?? '',
                  );
                  if (origin != null &&
                      origin.scheme == 'https' &&
                      origin.hasAuthority &&
                      origin.host.isNotEmpty &&
                      origin.origin == widget.attempt.authorizationUri.origin) {
                    _receive(Uri.tryParse(request.uri.toString()));
                  }
                  return LaunchingExternalUriSchemeResponse(cancel: true);
                },
                // 不把新窗口交给系统，避免授权离开持有 verifier 的窗口。
                onCreateWindow: (_, _) async {
                  _fail();
                  return false;
                },
                onReceivedError: (_, request, _) {
                  if (request.isForMainFrame == true) _fail();
                },
                onReceivedHttpError: (_, request, _) {
                  if (request.isForMainFrame == true) _fail();
                },
              ),
      ),
    ),
  );
}
