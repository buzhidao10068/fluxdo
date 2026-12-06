import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/nodeloc_display_title.dart';
import '../../utils/color_utils.dart';

/// 头衔特效静态回退，保留服务端颜色和背景，不引入持续动画。
class NodeLocUserTitle extends StatelessWidget {
  const NodeLocUserTitle({
    super.key,
    required this.title,
    this.tierDisplayed = false,
  });

  final NodeLocDisplayTitle title;
  final bool tierDisplayed;

  @override
  Widget build(BuildContext context) {
    if (!title.visible(tierDisplayed: tierDisplayed)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final background = ColorUtils.parseHex(title.style?.background);
    final fill = background == null
        ? null
        : ColorUtils.themed(background, theme);
    final foreground = ColorUtils.parseHex(title.style?.color);
    final brightness = fill == null
        ? theme.brightness
        : ThemeData.estimateBrightnessForColor(fill);
    final color = foreground == null
        ? (fill == null
              ? theme.colorScheme.onSurfaceVariant
              : brightness == Brightness.dark
              ? Colors.white
              : Colors.black)
        : ColorUtils.readableOn(
            ColorUtils.themed(foreground, theme),
            brightness,
          );
    return Container(
      padding: fill == null
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: fill == null
          ? null
          : BoxDecoration(
              color: fill,
              borderRadius: context.shapes.borderRadius(4),
            ),
      child: Text(
        title.text!,
        style: theme.textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}
