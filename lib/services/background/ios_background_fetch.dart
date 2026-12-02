import 'package:workmanager/workmanager.dart';

/// 已安装的旧版 iOS 后台任务可能在升级后被系统唤醒。
///
/// NodeLoc 通知入口尚未迁移，因此完成任务但不恢复 Cookie 或发出旧站请求。
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async => true);
}
