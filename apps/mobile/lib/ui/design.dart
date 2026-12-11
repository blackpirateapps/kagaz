import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/models.dart';

class Palette {
  Palette(BuildContext context)
    : canvas = resolve(context, _canvas),
      surface = resolve(context, _surface),
      tab = resolve(context, _tab),
      input = resolve(context, _input),
      blue = resolve(context, _blue),
      blueTint = resolve(context, _blueTint),
      label = resolve(context, CupertinoColors.label),
      secondary = resolve(context, _secondary),
      separator = resolve(context, _separator),
      chevron = resolve(context, CupertinoColors.systemGrey),
      danger = resolve(context, _danger),
      dark = CupertinoTheme.brightnessOf(context) == Brightness.dark;

  static Color resolve(BuildContext context, Color color) =>
      CupertinoDynamicColor.resolve(color, context);
  static const _canvas = CupertinoDynamicColor.withBrightnessAndContrast(
    color: Color(0xffefeff7),
    darkColor: Color(0xff121217),
    highContrastColor: Color(0xffededf5),
    darkHighContrastColor: Color(0xff08080b),
  );
  static const _surface = CupertinoDynamicColor.withBrightness(
    color: Color(0xfffdfdff),
    darkColor: Color(0xff202027),
  );
  static const _tab = CupertinoDynamicColor.withBrightness(
    color: Color(0xfff3f3fa),
    darkColor: Color(0xff1a1a22),
  );
  static const _input = CupertinoDynamicColor.withBrightness(
    color: Color(0xffe3e3ed),
    darkColor: Color(0xff2b2b35),
  );
  static const _secondary = CupertinoDynamicColor.withBrightnessAndContrast(
    color: Color(0xff575862),
    darkColor: Color(0xffb1b2bf),
    highContrastColor: Color(0xff3c3d46),
    darkHighContrastColor: Color(0xffdedee8),
  );
  static const _separator = CupertinoDynamicColor.withBrightnessAndContrast(
    color: Color(0xffdadbe4),
    darkColor: Color(0xff41414d),
    highContrastColor: Color(0xffacadb8),
    darkHighContrastColor: Color(0xff686978),
  );
  static const _blue = CupertinoDynamicColor.withBrightnessAndContrast(
    color: Color(0xff0061ec),
    darkColor: Color(0xff75afff),
    highContrastColor: Color(0xff004aad),
    darkHighContrastColor: Color(0xffa9cfff),
  );
  static const _blueTint = CupertinoDynamicColor.withBrightness(
    color: Color(0xffdbe6fe),
    darkColor: Color(0xff223554),
  );
  static const _danger = CupertinoDynamicColor.withBrightnessAndContrast(
    color: Color(0xffc62224),
    darkColor: Color(0xffff6b64),
    highContrastColor: Color(0xffa51316),
    darkHighContrastColor: Color(0xffffa09b),
  );
  static const theme = CupertinoThemeData(primaryColor: _blue);
  final Color canvas,
      surface,
      tab,
      input,
      blue,
      blueTint,
      label,
      secondary,
      separator,
      chevron,
      danger;
  final bool dark;
}

const pagePadding = EdgeInsets.symmetric(horizontal: 16);

class Group extends StatelessWidget {
  const Group({super.key, required this.children, this.indent = 16});
  final List<Widget> children;
  final double indent;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Container(
                margin: EdgeInsets.only(left: indent, right: 12),
                height: 1 / MediaQuery.devicePixelRatioOf(context),
                color: p.separator,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action});
  final String title;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: Palette(context).secondary,
            ),
          ),
        ),
      ),
      if (action != null) action!,
    ],
  );
}

enum TileTone { blue, violet, orange, green, red }

class IconTile extends StatelessWidget {
  const IconTile(this.icon, this.tone, {super.key, this.size = 48});
  final IconData icon;
  final TileTone tone;
  final double size;
  @override
  Widget build(BuildContext context) {
    final dark = Palette(context).dark;
    final colors = switch (tone) {
      TileTone.blue => (0xffd5e7fe, 0xff0065ee, 0xff253e62, 0xff86b9ff),
      TileTone.violet => (0xffeadefc, 0xff692ee6, 0xff3b2b59, 0xffc6a8ff),
      TileTone.orange => (0xffffe8d0, 0xffb95300, 0xff51351e, 0xffffb673),
      TileTone.green => (0xffc9f3e3, 0xff008553, 0xff1a4336, 0xff68dfae),
      TileTone.red => (0xfffbe6ec, 0xffcc2149, 0xff512839, 0xffff99af),
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color(dark ? colors.$3 : colors.$1),
        borderRadius: BorderRadius.circular(size * .26),
      ),
      child: Icon(
        icon,
        size: size * .56,
        color: Color(dark ? colors.$4 : colors.$2),
      ),
    );
  }
}

class VaultRow extends StatelessWidget {
  const VaultRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.onTap,
    this.trailing,
    this.padding = 10,
    this.titleSize = 17,
  });
  final String title;
  final String? subtitle;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final double padding, titleSize;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final content = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 13)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: titleSize,
                  color: p.label,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.35,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(fontSize: 14, color: p.secondary),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null || onTap != null) ...[
          const SizedBox(width: 8),
          trailing ??
              Icon(CupertinoIcons.chevron_right, size: 16, color: p.chevron),
        ],
      ],
    );
    final inset = EdgeInsets.symmetric(horizontal: 14, vertical: padding);
    if (onTap == null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(padding: inset, child: content),
      );
    }
    return CupertinoButton(
      padding: inset,
      minimumSize: const Size.fromHeight(44),
      alignment: Alignment.centerLeft,
      onPressed: onTap,
      child: content,
    );
  }
}

class Notice extends StatelessWidget {
  const Notice(
    this.title,
    this.body, {
    super.key,
    this.icon = CupertinoIcons.info_circle,
  });
  final String title, body;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(
        children: [
          Icon(icon, size: 31, color: p.chevron),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: p.label,
              fontWeight: FontWeight.w700,
              fontSize: 19,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.secondary, fontSize: 15),
          ),
        ],
      ),
    );
  }
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key});
  final String message;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        message,
        style: TextStyle(color: Palette(context).danger, fontSize: 15),
      ),
    ),
  );
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String message,
  String action, {
  bool destructive = true,
}) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: destructive,
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              action,
              style: destructive
                  ? TextStyle(color: Palette(context).danger)
                  : null,
            ),
          ),
        ],
      ),
    ) ??
    false;

(IconData, TileTone) recordIcon(RecordStyle style, DocumentIcon icon) =>
    switch (icon) {
      DocumentIcon.automatic => _templateIcon(style),
      DocumentIcon.document => (CupertinoIcons.doc, TileTone.blue),
      DocumentIcon.idCard => (
        CupertinoIcons.person_crop_rectangle,
        TileTone.violet,
      ),
      DocumentIcon.form => (CupertinoIcons.doc_text, TileTone.orange),
      DocumentIcon.signature => (CupertinoIcons.signature, TileTone.green),
      DocumentIcon.photo => (CupertinoIcons.photo, TileTone.blue),
      DocumentIcon.certificate => (CupertinoIcons.rosette, TileTone.orange),
      DocumentIcon.briefcase => (CupertinoIcons.briefcase, TileTone.violet),
      DocumentIcon.medical => (CupertinoIcons.heart, TileTone.red),
    };

(IconData, TileTone) _templateIcon(RecordStyle style) => switch (style) {
  RecordStyle.aadhaar => (CupertinoIcons.person_crop_rectangle, TileTone.blue),
  RecordStyle.pan => (CupertinoIcons.person_crop_rectangle, TileTone.violet),
  RecordStyle.form => (CupertinoIcons.doc_text, TileTone.orange),
  RecordStyle.signature => (CupertinoIcons.signature, TileTone.green),
  RecordStyle.blank => (CupertinoIcons.doc, TileTone.blue),
};

Future<DocumentIcon?> chooseDocumentIcon(
  BuildContext context,
  RecordStyle style,
  DocumentIcon selected,
) => showCupertinoModalPopup<DocumentIcon>(
  context: context,
  builder: (context) => VaultSheet(
    title: 'Document Icon',
    heightFactor: .68,
    action: const SizedBox.shrink(),
    body: Group(
      indent: 65,
      children: [
        for (final option in DocumentIcon.values)
          Semantics(
            selected: option == selected,
            child: VaultRow(
              title: option.label,
              leading: IconTile(
                recordIcon(style, option).$1,
                recordIcon(style, option).$2,
                size: 38,
              ),
              trailing: option == selected
                  ? Icon(
                      CupertinoIcons.check_mark,
                      color: Palette(context).blue,
                    )
                  : const SizedBox.shrink(),
              padding: 6,
              onTap: () => Navigator.pop(context, option),
            ),
          ),
      ],
    ),
  ),
);

class VaultSheet extends StatelessWidget {
  const VaultSheet({
    super.key,
    required this.title,
    required this.action,
    required this.body,
    this.onCancel,
    this.heightFactor = .49,
    this.backgroundColor,
  });
  final String title;
  final Widget action, body;
  final VoidCallback? onCancel;
  final double heightFactor;
  final Color? backgroundColor;
  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final titleWidget = Semantics(
      header: true,
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: p.label,
          letterSpacing: -.4,
        ),
      ),
    );
    final cancel = CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size.square(44),
      onPressed: onCancel ?? () => Navigator.pop(context),
      child: const Text('Cancel'),
    );
    final largeText = MediaQuery.textScalerOf(context).scale(18) > 24;
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          width: double.infinity,
          height: (constraints.maxHeight - media.viewPadding.top).clamp(
            0.0,
            media.size.height * (largeText ? .72 : heightFactor),
          ),
          decoration: BoxDecoration(
            color: backgroundColor ?? p.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      width: 37,
                      height: 5,
                      decoration: BoxDecoration(
                        color: p.chevron,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    child: Column(
                      children: [
                        if (largeText) titleWidget,
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: cancel,
                              ),
                            ),
                            if (!largeText)
                              Expanded(flex: 7, child: titleWidget),
                            Expanded(
                              flex: 3,
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: action,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: body,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<T?> choices<T>(
  BuildContext context,
  String title,
  Iterable<T> options,
  String Function(T) label,
) => showCupertinoModalPopup<T>(
  context: context,
  builder: (context) => CupertinoActionSheet(
    title: Text(title),
    actions: [
      for (final option in options)
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context, option),
          child: Text(label(option)),
        ),
    ],
    cancelButton: CupertinoActionSheetAction(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
  ),
);

String fileCount(int count) => '$count ${count == 1 ? 'file' : 'files'}';

class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return Semantics(
      label: fileCount(count),
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: p.blue,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            count > 99 ? '99+' : '$count',
            textScaler: MediaQuery.textScalerOf(context)
                .clamp(maxScaleFactor: 1.3),
            style: TextStyle(
              color: p.dark ? p.canvas : CupertinoColors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class InboxEntry extends StatelessWidget {
  const InboxEntry({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.lerp(p.surface, p.blueTint, .6),
            borderRadius: BorderRadius.circular(13),
          ),
          child: VaultRow(
            title: 'Inbox',
            subtitle: count == 0
                ? 'No files to organize'
                : '${fileCount(count)} to organize',
            leading: const IconTile(
              CupertinoIcons.tray,
              TileTone.violet,
              size: 48,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (count > 0) ...[
                  ExcludeSemantics(child: CountBadge(count)),
                  const SizedBox(width: 10),
                ],
                Icon(CupertinoIcons.chevron_right, color: p.chevron, size: 16),
              ],
            ),
            onTap: onTap,
          ),
        ),
      ),
    );
  }
}

class FeatureTitle extends StatelessWidget {
  const FeatureTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: TextStyle(
        fontSize: 35,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.2,
        color: Palette(context).label,
      ),
    ),
  );
}
