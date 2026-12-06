import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:common_ui/common_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/nodeloc_auth.dart';
import '../../services/nodeloc/nodeloc_site_config.dart';

/// 只获取验证服务返回的响应，不接收账号密码或社区会话凭据。
class NodeLocCaptchaPage extends StatefulWidget {
  const NodeLocCaptchaPage({
    super.key,
    required this.config,
    required this.site,
  });
  final NodeLocCaptchaConfig config;
  final NodeLocSiteConfig site;

  @override
  State<NodeLocCaptchaPage> createState() => _NodeLocCaptchaPageState();
}

class _NodeLocCaptchaPageState extends State<NodeLocCaptchaPage> {
  bool _finished = false;
  bool _failed = false;
  int _attempt = 0;
  late final _document = widget.site.siteOrigin.resolve('/__fluxloc_captcha__');

  String get _html {
    // JSON 字符串再转义 HTML 标签界限，配置值不能终止 script 标签。
    final siteKey = jsonEncode(widget.config.siteKey)
        .replaceAll('<', r'\u003c');
    return '''<!doctype html><html><head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' https://hcaptcha.com https://*.hcaptcha.com; frame-src https://hcaptcha.com https://*.hcaptcha.com; style-src 'unsafe-inline' https://hcaptcha.com https://*.hcaptcha.com; connect-src https://hcaptcha.com https://*.hcaptcha.com; img-src data: https://hcaptcha.com https://*.hcaptcha.com">
</head><body><div id="captcha"></div><script>
function report(kind, value) {
  if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
    window.flutter_inappwebview.callHandler('nodelocCaptcha', kind, value);
  } else {
    window.addEventListener('flutterInAppWebViewPlatformReady', function() { report(kind, value); }, {once: true});
  }
}
function nlCaptchaLoaded() {
  hcaptcha.render('captcha', {sitekey: $siteKey,
    callback: function(token) { report('token', token); },
    'expired-callback': function() { hcaptcha.reset(); },
    'error-callback': function() { report('error', ''); }
  });
}
</script><script src="https://js.hcaptcha.com/1/api.js?render=explicit&amp;onload=nlCaptchaLoaded" async defer onerror="report('error', '')"></script></body></html>''';
  }

  bool _providerUri(Uri uri) =>
      uri.scheme == 'https' &&
      (uri.host == 'hcaptcha.com' || uri.host.endsWith('.hcaptcha.com'));

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: PageBackgroundScope.contentColor(
      context,
      Theme.of(context).scaffoldBackgroundColor,
    ),
    appBar: AppBar(title: Text(context.l10n.auth_nodeLocCaptcha)),
    body: SafeArea(
      child: _failed
          ? Center(
              child: TextButton(
                onPressed: () => setState(() {
                  _failed = false;
                  _attempt++;
                }),
                child: Text(context.l10n.common_retry),
              ),
            )
          : InAppWebView(
              key: ValueKey(_attempt),
              // Windows NavigateToString 忽略 baseUrl，改用本地拦截的同源文档。
              // 该地址只返回内存 HTML，不向社区服务器请求页面或注入网页会话。
              initialUrlRequest: Platform.isWindows
                  ? URLRequest(url: WebUri(_document.toString()))
                  : null,
              initialData: Platform.isWindows
                  ? null
                  : InAppWebViewInitialData(
                      data: _html,
                      baseUrl: WebUri(_document.toString()),
                    ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                incognito: true,
                sharedCookiesEnabled: false,
                thirdPartyCookiesEnabled: true,
                useShouldInterceptRequest: true,
                useShouldOverrideUrlLoading: true,
                javaScriptCanOpenWindowsAutomatically: false,
              ),
              shouldInterceptRequest: (_, request) async {
                final uri = Uri.tryParse(request.url.toString());
                if (uri == _document) {
                  return WebResourceResponse(
                    contentType: 'text/html',
                    contentEncoding: 'utf-8',
                    data: Uint8List.fromList(utf8.encode(_html)),
                    statusCode: 200,
                    reasonPhrase: 'OK',
                  );
                }
                if (uri != null && _providerUri(uri)) return null;
                return WebResourceResponse(
                  data: Uint8List(0),
                  statusCode: 403,
                  reasonPhrase: 'Forbidden',
                  contentType: 'text/plain',
                );
              },
              shouldOverrideUrlLoading: (_, action) async {
                final uri = Uri.tryParse(action.request.url.toString());
                return uri == _document ||
                        (!Platform.isWindows &&
                            uri.toString() == 'about:blank') ||
                        (uri != null && _providerUri(uri))
                    ? NavigationActionPolicy.ALLOW
                    : NavigationActionPolicy.CANCEL;
              },
              onWebViewCreated: (controller) {
                controller.addJavaScriptHandler(
                  handlerName: 'nodelocCaptcha',
                  callback: (args) {
                    if (!mounted || _finished || args.length < 2) return null;
                    if (args[0] == 'token' &&
                        args[1] is String &&
                        (args[1] as String).isNotEmpty) {
                      _finished = true;
                      Navigator.of(context).pop(args[1] as String);
                    } else if (args[0] == 'error') {
                      setState(() => _failed = true);
                    }
                    return null;
                  },
                );
              },
              onReceivedError: (_, request, error) {
                if (mounted && request.isForMainFrame == true) {
                  setState(() => _failed = true);
                }
              },
            ),
    ),
  );
}
