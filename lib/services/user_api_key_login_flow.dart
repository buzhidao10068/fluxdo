import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants.dart';
import 'auth_session.dart';
import 'discourse/discourse_service.dart';
import 'local_notification_service.dart' show navigatorKey;
import 'toast_service.dart';

import 'package:m3e_ui/m3e_ui.dart';

class UserApiKeyLoginFlow {
  UserApiKeyLoginFlow._();
  static final UserApiKeyLoginFlow instance = UserApiKeyLoginFlow._();

  static const _redirectUri = 'nodeloc://auth';
  static const _pendingLifetime = Duration(minutes: 15);

  ValueChanged<bool>? onFlowFinished;
  bool _handling = false;
  OverlayEntry? _loadingEntry;

  void _showLoading() {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _loadingEntry?.remove();
    _loadingEntry = OverlayEntry(
      builder: (_) => const _AuthLoadingOverlay(message: '正在完成登录…'),
    );
    overlay.insert(_loadingEntry!);
  }

  void _hideLoading() {
    _loadingEntry?.remove();
    _loadingEntry = null;
  }

  Future<bool> start() async {
    try {
      final service = DiscourseService();
      final verifier = _generateVerifier();
      await service.saveNodelocPkce(verifier);
      final base = Uri.parse(AppConstants.baseUrl);
      final startUri = base.resolve('/login');
      final authorizeUri = startUri.replace(
        queryParameters: {
          ...startUri.queryParameters,
          'app': 'android',
          'redirect_uri': _redirectUri,
          'code_challenge': _challenge(verifier),
        },
      );
      return await launchUrl(
        authorizeUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (error) {
      debugPrint('[NodelocAuth] Browser launch failed: $error');
      return false;
    }
  }

  Future<void> handleCallback(Uri uri) async {
    if (_handling) return;
    _handling = true;
    try {
      final service = DiscourseService();
      final state = await service.takeNodelocPkce();
      final verifier = state.$1;
      final startedAt = state.$2;
      if (verifier == null ||
          startedAt == null ||
          DateTime.now().difference(startedAt) > _pendingLifetime) {
        ToastService.showError('授权已过期，请重新登录');
        onFlowFinished?.call(false);
        return;
      }
      final error = uri.queryParameters['error'];
      if (error != null) {
        ToastService.showError('浏览器授权失败：$error');
        onFlowFinished?.call(false);
        return;
      }
      final code = uri.queryParameters['code'];
      if (code == null || code.isEmpty) {
        ToastService.showError('授权回调缺少登录代码');
        onFlowFinished?.call(false);
        return;
      }

      _showLoading();
      final response = await service.dio.post<Map<String, dynamic>>(
        '/api/v1/auth/app/exchange',
        data: {
          'code': code,
          'code_verifier': verifier,
          'device': await _deviceName(),
        },
        options: Options(
          extra: const {
            'skipCsrf': true,
            'skipAuthCheck': true,
            'skipCookieAuth': true,
          },
        ),
      );
      final data = response.data;
      final user = data?['user'];
      final token = data?['token']?.toString();
      if (user is! Map<String, dynamic> || token == null || token.isEmpty) {
        throw const FormatException('登录响应缺少用户或令牌');
      }
      await service.finalizeNodelocLoginSuccess(
        user,
        token: token,
        requestGeneration: AuthSession().generation,
      );
      ToastService.showSuccess('登录成功');
      onFlowFinished?.call(true);
    } on DioException catch (error) {
      final response = error.response;
      final body = response?.data;
      final message = body is Map
          ? body['message']?.toString() ?? body['error']?.toString()
          : null;
      ToastService.showError(message ?? '授权登录失败，请稍后重试');
      debugPrint('[NodelocAuth] Exchange failed: ${response?.statusCode}');
      onFlowFinished?.call(false);
    } catch (error) {
      ToastService.showError('授权登录失败，请重新尝试');
      debugPrint('[NodelocAuth] Callback failed: $error');
      onFlowFinished?.call(false);
    } finally {
      _hideLoading();
      _handling = false;
    }
  }

  String _generateVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  String _challenge(String verifier) =>
      base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', '');

  Future<String> _deviceName() async {
    try {
      final info = await DeviceInfoPlugin().deviceInfo;
      final data = info.data;
      final name = '${data['manufacturer'] ?? ''} ${data['model'] ?? ''}'
          .trim();
      if (name.isNotEmpty) return name;
    } catch (_) {}
    return 'Android';
  }
}

class _AuthLoadingOverlay extends StatelessWidget {
  const _AuthLoadingOverlay({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.45),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LoadingSpinner(),
                const SizedBox(height: 16),
                Text(message, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
