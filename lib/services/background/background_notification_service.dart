/// NodeLoc 通知尚未迁移，统一保留停用入口。
///
/// 升级后旧账号的生命周期回调可能仍调用 enable/disable；这些调用不得启动
/// Discourse 前台保活或 iOS MessageBus 后台轮询。
class BackgroundNotificationService {
  static final BackgroundNotificationService _instance =
      BackgroundNotificationService._internal();
  factory BackgroundNotificationService() => _instance;
  BackgroundNotificationService._internal();

  bool get isEnabled => false;

  Future<void> initialize() async {}

  Future<void> enable(int userId) async {}

  Future<void> disable() async {}
}
