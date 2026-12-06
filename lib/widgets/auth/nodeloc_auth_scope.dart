import 'package:flutter/widgets.dart';

import '../../services/nodeloc/nodeloc_auth_controller.dart';

class NodeLocAuthScope extends InheritedNotifier<NodeLocAuthController> {
  const NodeLocAuthScope({
    super.key,
    required NodeLocAuthController controller,
    required super.child,
  }) : super(notifier: controller);

  static NodeLocAuthController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NodeLocAuthScope>()?.notifier;
}
