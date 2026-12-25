import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart' show MatrixUtils;

import 'design.dart';

class AnchoredMenuAction<T extends Object> {
  const AnchoredMenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool enabled;
}

/// Opens a menu beside the widget represented by [anchorContext].
Future<T?> showAnchoredMenu<T extends Object>(
  BuildContext anchorContext, {
  required String label,
  required List<List<AnchoredMenuAction<T>>> groups,
}) async {
  final sections = groups.where((group) => group.isNotEmpty).toList();
  if (sections.isEmpty) return null;

  final navigator = Navigator.of(anchorContext, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final box = anchorContext.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final anchor = MatrixUtils.transformRect(
    box.getTransformTo(overlay),
    Offset.zero & box.size,
  );
  final palette = Palette(anchorContext);
  final media = MediaQuery.of(anchorContext);
  final direction = Directionality.of(anchorContext);

  return showGeneralDialog<T>(
    context: anchorContext,
    barrierDismissible: true,
    barrierLabel: CupertinoLocalizations.of(
      anchorContext,
    ).modalBarrierDismissLabel,
    barrierColor: const Color(0x00000000),
    requestFocus: true,
    transitionDuration: media.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 150),
    transitionBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, _, _) {
      final insets = MediaQuery.of(context);
      return CustomSingleChildLayout(
        delegate: _MenuLayout(
          anchor,
          direction,
          EdgeInsets.fromLTRB(
            math.max(insets.padding.left, insets.viewInsets.left) + 8,
            math.max(insets.padding.top, insets.viewInsets.top) + 8,
            math.max(insets.padding.right, insets.viewInsets.right) + 8,
            math.max(insets.padding.bottom, insets.viewInsets.bottom) + 8,
          ),
        ),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          label: label,
          explicitChildNodes: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 24,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: media.highContrast
                      ? palette.surface
                      : palette.surface.withValues(alpha: .98),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: palette.separator),
                ),
                child: FocusTraversalGroup(
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.all(5),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, group) in sections.indexed) ...[
                          if (index > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: SizedBox(
                                height: 1,
                                child: ColoredBox(color: palette.separator),
                              ),
                            ),
                          for (final action in group)
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: const Size.fromHeight(48),
                              onPressed: action.enabled
                                  ? () => Navigator.pop(context, action.value)
                                  : null,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      action.label,
                                      style: TextStyle(
                                        fontSize: 16,
                                        color: !action.enabled
                                            ? palette.secondary
                                            : action.destructive
                                            ? palette.danger
                                            : palette.label,
                                      ),
                                    ),
                                  ),
                                  if (action.icon case final icon?) ...[
                                    const SizedBox(width: 12),
                                    Icon(
                                      icon,
                                      size: 19,
                                      color: !action.enabled
                                          ? palette.secondary
                                          : action.destructive
                                          ? palette.danger
                                          : palette.label,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class OverflowMenuButton<T extends Object> extends StatelessWidget {
  const OverflowMenuButton({
    super.key,
    required this.label,
    required this.groups,
    required this.onSelected,
    this.enabled = true,
    this.icon = CupertinoIcons.ellipsis,
    this.compact = false,
  });

  final String label;
  final List<List<AnchoredMenuAction<T>>> groups;
  final ValueChanged<T> onSelected;
  final bool enabled;
  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final onPressed = enabled && groups.any((group) => group.isNotEmpty)
        ? () async {
            final result = await showAnchoredMenu(
              context,
              label: label,
              groups: groups,
            );
            if (context.mounted && result != null) onSelected(result);
          }
        : null;
    if (compact) return DesktopToolbarButton(label, icon, onPressed);
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size.square(48),
      onPressed: onPressed,
      child: Icon(icon, semanticLabel: label),
    );
  }
}

class _MenuLayout extends SingleChildLayoutDelegate {
  const _MenuLayout(this.anchor, this.direction, this.insets);

  final Rect anchor;
  final TextDirection direction;
  final EdgeInsets insets;
  static const _gap = 4.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final bottom = math.max(insets.top, size.height - insets.bottom);
    final above = anchor.top.clamp(insets.top, bottom) - insets.top - _gap;
    final below = bottom - anchor.bottom.clamp(insets.top, bottom) - _gap;
    return BoxConstraints(
      maxWidth: (size.width - insets.horizontal).clamp(0.0, 272.0),
      maxHeight: math.max(0.0, math.max(above, below)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = math.max(
      insets.left,
      size.width - insets.right - childSize.width,
    );
    final bottom = math.max(
      insets.top,
      size.height - insets.bottom - childSize.height,
    );
    final x = direction == TextDirection.ltr
        ? anchor.right - childSize.width
        : anchor.left;
    final below = anchor.bottom + _gap;
    final y = below <= bottom ? below : anchor.top - _gap - childSize.height;
    return Offset(x.clamp(insets.left, right), y.clamp(insets.top, bottom));
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      direction != oldDelegate.direction ||
      insets != oldDelegate.insets;
}
