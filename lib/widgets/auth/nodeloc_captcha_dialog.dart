import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

Future<String?> showNodelocCaptchaDialog(
  BuildContext context, {
  required String siteKey,
  required String scriptUrl,
}) {
  final scriptUri = Uri.tryParse(scriptUrl);
  if (scriptUri == null ||
      scriptUri.scheme != 'https' ||
      scriptUri.host != 'js.hcaptcha.com') {
    throw const FormatException('Invalid captcha script URL');
  }
  final scriptParameters = Map<String, String>.from(scriptUri.queryParameters)
    ..remove('onload');
  final safeScriptUri = scriptUri.replace(queryParameters: scriptParameters);
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _NodelocCaptchaDialog(
      siteKey: siteKey,
      scriptUrl: safeScriptUri.toString(),
    ),
  );
}

class _NodelocCaptchaDialog extends StatefulWidget {
  const _NodelocCaptchaDialog({required this.siteKey, required this.scriptUrl});

  final String siteKey;
  final String scriptUrl;

  @override
  State<_NodelocCaptchaDialog> createState() => _NodelocCaptchaDialogState();
}

class _NodelocCaptchaDialogState extends State<_NodelocCaptchaDialog> {
  InAppWebViewController? _controller;
  String? _errorMessage;

  String get _html {
    final key = htmlEscape.convert(widget.siteKey);
    final script = htmlEscape.convert(widget.scriptUrl);
    return '''
<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font-family:system-ui,sans-serif;display:flex;min-height:80vh;align-items:center;justify-content:center;margin:0}#status{color:#666}</style>
</head><body><div><div id="captcha"></div><p id="status">正在加载人机验证…</p></div>
<script>
function notify(name,value){try{window.flutter_inappwebview.callHandler(name,value)}catch(e){}}
function passed(token){notify('captcha_pass',token);document.getElementById('status').textContent='验证完成';}
function failed(error){notify('captcha_error',String(error||'unknown'));}
function expired(){document.getElementById('status').textContent='验证已过期，请重新完成验证';}
function renderCaptcha(){
  if(!window.hcaptcha){failed('api_unavailable');return;}
  window.hcaptcha.render('captcha',{sitekey:'$key',callback:passed,'error-callback':failed,'expired-callback':expired});
}
var captchaScript=document.createElement('script');
captchaScript.src='$script';captchaScript.async=true;captchaScript.defer=true;
captchaScript.onload=renderCaptcha;captchaScript.onerror=function(){failed('script_load_failed')};
document.head.appendChild(captchaScript);
</script></body></html>''';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('完成安全验证'),
    content: SizedBox(
      width: 340,
      height: 280,
      child: Column(
        children: [
          Expanded(
            child: InAppWebView(
              initialData: InAppWebViewInitialData(data: _html),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                transparentBackground: true,
              ),
              onWebViewCreated: (controller) {
                _controller = controller;
                controller.addJavaScriptHandler(
                  handlerName: 'captcha_pass',
                  callback: (args) {
                    final token = args.isEmpty ? null : args.first?.toString();
                    if (token != null && token.isNotEmpty && mounted) {
                      Navigator.of(context).pop(token);
                    }
                    return null;
                  },
                );
                controller.addJavaScriptHandler(
                  handlerName: 'captcha_error',
                  callback: (_) {
                    if (mounted) {
                      setState(() => _errorMessage = '验证加载失败，请检查网络后重试');
                    }
                    return null;
                  },
                );
              },
            ),
          ),
          if (_errorMessage != null)
            Text(
              _errorMessage!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
    ],
  );

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }
}
