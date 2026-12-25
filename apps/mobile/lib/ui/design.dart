import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
      sidebar = resolve(context, _sidebar),
      listBackground = resolve(context, _listBackground),
      documentBackground = resolve(context, _documentBackground),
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
  static const _sidebar = CupertinoDynamicColor.withBrightness(
    color: Color(0xffeceef1),
    darkColor: Color(0xff22252a),
  );
  static const _listBackground = CupertinoDynamicColor.withBrightness(
    color: Color(0xfff7f8fa),
    darkColor: Color(0xff1a1c20),
  );
  static const _documentBackground = CupertinoDynamicColor.withBrightness(
    color: Color(0xffffffff),
    darkColor: Color(0xff16181b),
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
      sidebar,
      listBackground,
      documentBackground,
      danger;
  final bool dark;
}

const pagePadding = EdgeInsets.symmetric(horizontal: 16);
const wideWindowWidth = 760.0;

class DesktopToolbarButton extends StatelessWidget {
  const DesktopToolbarButton(
    this.label,
    this.icon,
    this.onPressed, {
    super.key,
    this.active = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return RawTooltip(
      semanticsTooltip: null,
      hoverDelay: const Duration(milliseconds: 500),
      triggerMode: TooltipTriggerMode.manual,
      ignorePointer: true,
      tooltipBuilder: (context, animation) => FadeTransition(
        opacity: animation,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.sidebar,
            border: Border.all(color: p.separator),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Text(label, style: TextStyle(fontSize: 12, color: p.label)),
          ),
        ),
      ),
      child: CupertinoButton(
        minimumSize: const Size.square(36),
        borderRadius: BorderRadius.circular(9),
        padding: EdgeInsets.zero,
        color: active ? p.blueTint : null,
        onPressed: onPressed,
        foregroundColor: active ? p.blue : p.secondary,
        child: Icon(icon, size: 18, semanticLabel: label),
      ),
    );
  }
}

class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, this.maxWidth = 720, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class AdaptiveColumns extends StatelessWidget {
  const AdaptiveColumns({super.key, required this.first, required this.second});

  final Widget first, second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final minimum = MediaQuery.textScalerOf(context).scale(16) > 22
          ? 930
          : 720;
      if (constraints.maxWidth < minimum) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 16), second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 24),
          Expanded(child: second),
        ],
      );
    },
  );
}

Future<T?> showVaultPopup<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool semanticsDismissible = false,
  RouteSettings? settings,
}) {
  Widget adaptiveSheet(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideWindowWidth;
    return Padding(
      padding: wide
          ? MediaQuery.paddingOf(context) + const EdgeInsets.all(20)
          : EdgeInsets.zero,
      child: Align(
        alignment: wide ? Alignment.center : Alignment.bottomCenter,
        heightFactor: wide ? null : 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 560 : double.infinity),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(wide ? 22 : 0),
            child: Builder(builder: builder),
          ),
        ),
      ),
    );
  }

  if (MediaQuery.sizeOf(context).width < wideWindowWidth) {
    return showCupertinoModalPopup<T>(
      context: context,
      routeSettings: settings,
      builder: adaptiveSheet,
      barrierDismissible: barrierDismissible,
      semanticsDismissible: semanticsDismissible,
    );
  }
  return showCupertinoDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    routeSettings: settings,
    builder: adaptiveSheet,
  );
}

class Group extends StatelessWidget {
  const Group({
    super.key,
    required this.children,
    this.indent = 16,
    this.color,
  });
  final List<Widget> children;
  final double indent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? p.surface,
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
    this.selected,
    this.compact = false,
  });
  final String title;
  final String? subtitle;
  final Widget? leading, trailing;
  final VoidCallback? onTap;
  final bool? selected;
  final bool compact;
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
                  fontWeight: compact ? FontWeight.w600 : FontWeight.w700,
                  letterSpacing: compact ? -.12 : -.35,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: compact ? 12 : 14,
                    color: p.secondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null || (onTap != null && !compact)) ...[
          const SizedBox(width: 8),
          trailing ??
              Icon(CupertinoIcons.chevron_right, size: 16, color: p.chevron),
        ],
      ],
    );
    final inset = EdgeInsets.symmetric(
      horizontal: compact ? 10 : 14,
      vertical: padding,
    );
    if (onTap == null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(padding: inset, child: content),
      );
    }
    return Semantics(
      selected: selected,
      child: CupertinoButton(
        padding: inset,
        borderRadius: BorderRadius.circular(10),
        color: selected == true ? p.blueTint : null,
        minimumSize: const Size.fromHeight(44),
        alignment: AlignmentDirectional.centerStart,
        onPressed: onTap,
        child: content,
      ),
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
      DocumentIcon.archive => (LucideIcons.archive, TileTone.blue),
      DocumentIcon.award => (LucideIcons.award, TileTone.blue),
      DocumentIcon.badgeCheck => (LucideIcons.badgeCheck, TileTone.blue),
      DocumentIcon.banknote => (LucideIcons.banknote, TileTone.blue),
      DocumentIcon.scan => (LucideIcons.scan, TileTone.blue),
      DocumentIcon.bookOpen => (LucideIcons.bookOpen, TileTone.blue),
      DocumentIcon.bookmark => (LucideIcons.bookmark, TileTone.blue),
      DocumentIcon.building2 => (LucideIcons.building2, TileTone.blue),
      DocumentIcon.calendarDays => (LucideIcons.calendarDays, TileTone.blue),
      DocumentIcon.camera => (LucideIcons.camera, TileTone.blue),
      DocumentIcon.car => (LucideIcons.car, TileTone.blue),
      DocumentIcon.checkSquare => (LucideIcons.checkSquare, TileTone.blue),
      DocumentIcon.clipboardList => (LucideIcons.clipboardList, TileTone.blue),
      DocumentIcon.clock => (LucideIcons.clock, TileTone.blue),
      DocumentIcon.cloud => (LucideIcons.cloud, TileTone.blue),
      DocumentIcon.code => (LucideIcons.code, TileTone.blue),
      DocumentIcon.coins => (LucideIcons.coins, TileTone.blue),
      DocumentIcon.contact => (LucideIcons.contact, TileTone.blue),
      DocumentIcon.creditCard => (LucideIcons.creditCard, TileTone.blue),
      DocumentIcon.database => (LucideIcons.database, TileTone.blue),
      DocumentIcon.dollarSign => (LucideIcons.dollarSign, TileTone.blue),
      DocumentIcon.fileCheck => (LucideIcons.fileCheck, TileTone.blue),
      DocumentIcon.fileKey => (LucideIcons.fileKey, TileTone.blue),
      DocumentIcon.fileLock => (LucideIcons.fileLock, TileTone.blue),
      DocumentIcon.fileSpreadsheet => (
        LucideIcons.fileSpreadsheet,
        TileTone.blue,
      ),
      DocumentIcon.files => (LucideIcons.files, TileTone.blue),
      DocumentIcon.fingerprint => (LucideIcons.fingerprint, TileTone.blue),
      DocumentIcon.flag => (LucideIcons.flag, TileTone.blue),
      DocumentIcon.folder => (LucideIcons.folder, TileTone.blue),
      DocumentIcon.gift => (LucideIcons.gift, TileTone.blue),
      DocumentIcon.globe => (LucideIcons.globe, TileTone.blue),
      DocumentIcon.graduationCap => (LucideIcons.graduationCap, TileTone.blue),
      DocumentIcon.hammer => (LucideIcons.hammer, TileTone.blue),
      DocumentIcon.headphones => (LucideIcons.headphones, TileTone.blue),
      DocumentIcon.home => (LucideIcons.home, TileTone.blue),
      DocumentIcon.key => (LucideIcons.key, TileTone.blue),
      DocumentIcon.landmark => (LucideIcons.landmark, TileTone.blue),
      DocumentIcon.laptop => (LucideIcons.laptop, TileTone.blue),
      DocumentIcon.library => (LucideIcons.library, TileTone.blue),
      DocumentIcon.lock => (LucideIcons.lock, TileTone.blue),
      DocumentIcon.mail => (LucideIcons.mail, TileTone.blue),
      DocumentIcon.map => (LucideIcons.map, TileTone.blue),
      DocumentIcon.mapPin => (LucideIcons.mapPin, TileTone.blue),
      DocumentIcon.mic => (LucideIcons.mic, TileTone.blue),
      DocumentIcon.music => (LucideIcons.music, TileTone.blue),
      DocumentIcon.package => (LucideIcons.package, TileTone.blue),
      DocumentIcon.paperclip => (LucideIcons.paperclip, TileTone.blue),
      DocumentIcon.penTool => (LucideIcons.penTool, TileTone.blue),
      DocumentIcon.phone => (LucideIcons.phone, TileTone.blue),
      DocumentIcon.pill => (LucideIcons.pill, TileTone.blue),
      DocumentIcon.plane => (LucideIcons.plane, TileTone.blue),
      DocumentIcon.printer => (LucideIcons.printer, TileTone.blue),
      DocumentIcon.qrCode => (LucideIcons.qrCode, TileTone.blue),
      DocumentIcon.receipt => (LucideIcons.receipt, TileTone.blue),
      DocumentIcon.scale => (LucideIcons.scale, TileTone.blue),
      DocumentIcon.shieldCheck => (LucideIcons.shieldCheck, TileTone.blue),
      DocumentIcon.shoppingBag => (LucideIcons.shoppingBag, TileTone.blue),
      DocumentIcon.smartphone => (LucideIcons.smartphone, TileTone.blue),
      DocumentIcon.stamp => (LucideIcons.stamp, TileTone.blue),
      DocumentIcon.star => (LucideIcons.star, TileTone.blue),
      DocumentIcon.stethoscope => (LucideIcons.stethoscope, TileTone.blue),
      DocumentIcon.sun => (LucideIcons.sun, TileTone.blue),
      DocumentIcon.ticket => (LucideIcons.ticket, TileTone.blue),
      DocumentIcon.train => (LucideIcons.train, TileTone.blue),
      DocumentIcon.truck => (LucideIcons.truck, TileTone.blue),
      DocumentIcon.umbrella => (LucideIcons.umbrella, TileTone.blue),
      DocumentIcon.upload => (LucideIcons.upload, TileTone.blue),
      DocumentIcon.user => (LucideIcons.user, TileTone.blue),
      DocumentIcon.users => (LucideIcons.users, TileTone.blue),
      DocumentIcon.wallet => (LucideIcons.wallet, TileTone.blue),
      DocumentIcon.wrench => (LucideIcons.wrench, TileTone.blue),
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
) => showVaultPopup<DocumentIcon>(
  context: context,
  builder: (_) => _DocumentIconPicker(style, selected),
);

class _DocumentIconPicker extends StatefulWidget {
  const _DocumentIconPicker(this.style, this.selected);

  final RecordStyle style;
  final DocumentIcon selected;

  @override
  State<_DocumentIconPicker> createState() => _DocumentIconPickerState();
}

class _DocumentIconPickerState extends State<_DocumentIconPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final options = DocumentIcon.values.where(
      (icon) =>
          icon != DocumentIcon.automatic &&
          icon.label.toLowerCase().contains(_query),
    );
    final (defaultIcon, defaultTone) = recordIcon(
      widget.style,
      DocumentIcon.automatic,
    );
    return VaultSheet(
      title: 'Document Icon',
      heightFactor: .76,
      action: const SizedBox.shrink(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Group(
            children: [
              Semantics(
                selected: widget.selected == DocumentIcon.automatic,
                child: VaultRow(
                  title: DocumentIcon.automatic.label,
                  leading: IconTile(defaultIcon, defaultTone, size: 38),
                  trailing: widget.selected == DocumentIcon.automatic
                      ? Icon(CupertinoIcons.check_mark, color: p.blue)
                      : const SizedBox.shrink(),
                  onTap: () => Navigator.pop(context, DocumentIcon.automatic),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          CupertinoSearchTextField(
            placeholder: 'Search icons',
            onChanged: (text) =>
                setState(() => _query = text.trim().toLowerCase()),
          ),
          const SizedBox(height: 12),
          if (options.isEmpty)
            const Notice(
              'No matching icons',
              'Try a different search.',
              icon: CupertinoIcons.search,
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 6.0;
                final scaled = MediaQuery.textScalerOf(context).scale(15);
                final columns =
                    (constraints.maxWidth / (scaled > 21 ? 128 : 84))
                        .floor()
                        .clamp(1, 6);
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final option in options)
                      SizedBox(
                        width: width,
                        child: Semantics(
                          selected: option == widget.selected,
                          child: CupertinoButton(
                            padding: const EdgeInsets.all(6),
                            color: option == widget.selected
                                ? p.blueTint
                                : p.input,
                            borderRadius: BorderRadius.circular(10),
                            onPressed: () => Navigator.pop(context, option),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  recordIcon(widget.style, option).$1,
                                  color: p.blue,
                                  size: 23,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  option.label,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: p.label,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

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
    final wide = media.size.width >= wideWindowWidth;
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
                  if (!wide)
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
) => showVaultPopup<T>(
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

IconTile fileIcon(FileKind kind, {bool selection = false}) => IconTile(
  switch (kind) {
    FileKind.pdf => CupertinoIcons.doc_text,
    FileKind.other => CupertinoIcons.doc,
    _ => CupertinoIcons.photo,
  },
  switch (kind) {
    FileKind.pdf => selection ? TileTone.violet : TileTone.red,
    FileKind.other => TileTone.orange,
    _ => TileTone.blue,
  },
  size: 45,
);
