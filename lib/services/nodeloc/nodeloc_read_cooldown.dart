import 'dart:async';

import 'package:flutter/foundation.dart';

/// 由站点共享会话持有；页面重建不重置等待，不同账号互不阻塞。
final class NodeLocReadCooldown extends ChangeNotifier {
  final _timers = <int, Timer>{};

  bool isLimited(int? userId) => _timers[userId]?.isActive ?? false;

  void start(int userId, Duration duration) {
    // 等待期间所有写入入口均被拦截，不缩短已有等待。
    if (isLimited(userId)) return;
    _timers[userId] = Timer(duration, () {
      _timers.remove(userId);
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}
