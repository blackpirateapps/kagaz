import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import '../vault/import_models.dart';
import '../vault/models.dart';
import 'anchored_menu.dart';
import 'attachment_thumbnail.dart';
import 'design.dart';
import 'documents.dart';
import 'screen_history.dart';

VaultScreen _organizeScreen(List<String> ids, bool create) => VaultScreen((
  driver,
) {
  final files = driver.inbox.where((file) => ids.contains(file.id)).toList();
  if (files.isEmpty) return null;
  return create
      ? DocumentForm(driver: driver, imports: files)
      : _ImportDocumentPicker(driver, files);
});

class InboxScreen extends StatefulWidget {
  const InboxScreen({
    super.key,
    required this.driver,
    required this.openSettings,
    this.backToVault,
    this.active = false,
  });

  final VaultDriver driver;
  final VoidCallback openSettings;
  final VoidCallback? backToVault;
  final bool active;

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen>
    with TickerProviderStateMixin {
  final _selected = <String>{};
  final _scroll = ScrollController();
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final _content = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  late final _entranceOffset = _entrance
      .drive(CurveTween(curve: Curves.easeOutCubic))
      .drive(Tween(begin: const Offset(0, 0.018), end: Offset.zero));
  late final _contentOpacity = _content
      .drive(CurveTween(curve: Curves.easeOut))
      .drive(Tween(begin: 0.72, end: 1.0));
  bool _reduceMotion = false;
  bool _revealedFiles = false;
  Timer? _statusTimer;
  bool _selecting = false, _busy = false;
  String? _error;
  VaultDocument? _destination;
  int _organizedCount = 0;
  VaultDriver get driver => widget.driver;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadAhead);
    driver.addListener(_revealFiles);
    _watchStatus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.reduceMotionOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    _reduceMotion = reduceMotion || disableAnimations;
    if (_reduceMotion) {
      _entrance.value = 1;
      _content.value = 1;
    }
    _revealFiles();
  }

  @override
  void didUpdateWidget(covariant InboxScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.driver != driver) {
      oldWidget.driver.removeListener(_revealFiles);
      driver.addListener(_revealFiles);
    }
    if (oldWidget.active != widget.active) {
      _watchStatus();
      _revealedFiles = false;
      if (widget.active && !_reduceMotion) {
        _entrance.forward(from: 0);
      } else {
        _entrance.value = 1;
        _content.value = 1;
      }
    }
    _revealFiles();
  }

  void _revealFiles() {
    if (!widget.active || _revealedFiles || driver.inbox.isEmpty) return;
    // A visit may start with cached files or wait for the first response.
    _revealedFiles = true;
    if (!_reduceMotion) _content.forward(from: 0);
  }

  void _loadAhead() {
    if (!mounted ||
        !widget.active ||
        !_scroll.hasClients ||
        driver.inboxLoading ||
        !driver.hasMoreImports ||
        driver.inboxError != null) {
      return;
    }
    final position = _scroll.position;
    if (position.hasContentDimensions && position.extentAfter < 800) {
      unawaited(driver.refreshInbox(more: true));
    }
  }

  void _watchStatus() {
    _statusTimer?.cancel();
    if (!widget.active || !driver.supportsAutoImport) return;
    _statusTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _refreshStatus(),
    );
  }

  Future<void> _refreshStatus() async {
    try {
      await driver.refreshAutoImport();
    } on VaultException {
      // The Inbox remains readable if the device status is temporarily unavailable.
    }
  }

  @override
  void dispose() {
    driver.removeListener(_revealFiles);
    _entrance.dispose();
    _content.dispose();
    _statusTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(InboxFile file) => setState(() {
    _selecting = true;
    _error = null;
    if (!_selected.remove(file.id)) {
      if (_selected.length == 25) {
        _error = 'Select up to 25 files at a time.';
      } else {
        _selected.add(file.id);
      }
    }
  });

  void _cancelSelection() => setState(() {
    _selecting = false;
    _selected.clear();
    _error = null;
  });

  Future<void> _deleteSelected() async {
    if (_busy || !_selecting) return;
    final files = driver.inbox
        .where((file) => _selected.contains(file.id))
        .toList();
    if (files.isEmpty) return;
    setState(() => _busy = true);
    var deleted = 0;
    try {
      final confirmed = await confirm(
        context,
        'Delete ${fileCount(files.length)}?',
        'This permanently removes the selected copies from the Inbox.',
        'Delete',
      );
      if (!confirmed || !mounted) return;
      setState(() => _error = null);
      for (final file in files) {
        if (!mounted || driver.stage != VaultStage.open) return;
        await driver.deleteInbox(file);
        deleted++;
        if (mounted) setState(() => _selected.remove(file.id));
      }
      if (mounted) _cancelSelection();
    } on VaultException catch (error) {
      if (mounted) {
        setState(() {
          _error = deleted == 0
              ? error.message
              : '${fileCount(deleted)} deleted. ${error.message}';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runMenuAction(String action) async {
    if (action == 'Select All') {
      setState(() {
        final ids = driver.inbox.map((file) => file.id).toSet();
        _selected
          ..clear()
          ..addAll(ids.take(25));
      });
    } else if (action == 'Clear Selection') {
      setState(_selected.clear);
    } else if (action == 'Refresh Inbox') {
      await driver.refreshInbox();
    } else {
      widget.openSettings();
    }
  }

  Future<void> _preview(InboxFile file, [PreviewLocation? restored]) async {
    final location = restored ?? PreviewLocation();
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final staged = await driver.previewInbox(file);
      bool? organize;
      try {
        if (!mounted || driver.stage != VaultStage.open) return;
        organize = await Navigator.of(context).push<bool>(
          CupertinoPageRoute(
            settings: resumeWith(this, (file.id, location), (s, args) {
              final current = s.driver.inbox
                  .where((item) => item.id == args.$1)
                  .firstOrNull;
              if (current != null) s._preview(current, args.$2);
            }),
            builder: (_) => AttachmentPreview.inbox(
              driver,
              file,
              staged,
              location: location,
            ),
          ),
        );
      } finally {
        await driver.discardPreview(staged);
      }
      if (organize == true && mounted) {
        final latest = driver.inbox
            .where((item) => item.id == file.id)
            .firstOrNull;
        if (latest != null) {
          setState(() {
            _selecting = true;
            _selected
              ..clear()
              ..add(latest.id);
          });
          await _organize();
        }
      }
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _organize() async {
    if (!_selecting) {
      setState(() => _selecting = true);
      return;
    }
    final files = driver.inbox
        .where((file) => _selected.contains(file.id))
        .toList();
    if (files.isEmpty) return;
    final ids = files.map((file) => file.id).toList();
    final create = await showVaultPopup<bool>(
      context: context,
      semanticsDismissible: true,
      settings: resumeWith(this, ids, (s, ids) {
        s.setState(() {
          s._selecting = true;
          s._selected.addAll(ids);
        });
        s._organize();
      }),
      builder: (context) => _OrganizeSheet(files.length),
    );
    if (!mounted || create == null) return;
    final String? id;
    var organizedCount = files.length;
    if (create) {
      id = await Navigator.of(context).push<String>(
        CupertinoPageRoute(
          settings: _organizeScreen(ids, true),
          builder: (_) => DocumentForm(driver: driver, imports: files),
        ),
      );
      organizedCount = files
          .where(
            (file) => !driver.inbox.any((remaining) => file.id == remaining.id),
          )
          .length;
    } else {
      id = await Navigator.of(context).push<String>(
        CupertinoPageRoute(
          settings: _organizeScreen(ids, false),
          builder: (_) => _ImportDocumentPicker(driver, files),
        ),
      );
    }
    if (!mounted || id == null) return;
    _cancelSelection();
    setState(() {
      _organizedCount = organizedCount;
      _destination = driver.documents.where((doc) => doc.id == id).firstOrNull;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: driver,
    builder: (context, _) {
      final p = Palette(context);
      final files = driver.inbox;
      final count = files.where((file) => _selected.contains(file.id)).length;
      final status = driver.autoImport;
      final configured = driver.supportsAutoImport && status.folders.isNotEmpty;
      final active =
          status.enabled &&
          status.folders.any(
            (folder) => !folder.paused && !folder.permissionLost,
          );
      final groups = <DateTime, List<InboxFile>>{};
      for (final file in files) {
        final local = file.importedAt.toLocal();
        (groups[DateTime(local.year, local.month, local.day)] ??= []).add(file);
      }
      final entries = <Object>[
        for (final entry in groups.entries) ...[
          entry.key,
          for (final (index, file) in entry.value.indexed)
            (
              file: file,
              first: index == 0,
              last: index == entry.value.length - 1,
            ),
        ],
      ];
      if (widget.active && driver.hasMoreImports && !driver.inboxLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _loadAhead());
      }
      final content = ColoredBox(
        color: p.canvas,
        child: SafeArea(
          bottom: false,
          child: ReadableWidth(
            maxWidth: 840,
            child: Column(
              children: [
                Expanded(
                  child: CustomScrollView(
                    key: const Key('inbox-scroll'),
                    controller: _scroll,
                    slivers: [
                      CupertinoSliverRefreshControl(
                        onRefresh: () async {
                          await driver.refreshInbox();
                          await _refreshStatus();
                        },
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        sliver: SliverList.list(
                          children: [
                            Row(
                              children: [
                                if (!_selecting && widget.backToVault != null)
                                  CupertinoButton(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size.square(48),
                                    onPressed: widget.backToVault,
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.chevron_left,
                                          size: 18,
                                        ),
                                        Text('Vault'),
                                      ],
                                    ),
                                  ),
                                Expanded(
                                  child: _selecting
                                      ? Semantics(
                                          container: true,
                                          excludeSemantics: true,
                                          label: '$count selected',
                                          liveRegion: true,
                                          child: Text(
                                            '$count selected',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        )
                                      : const SizedBox(),
                                ),
                                if (!_selecting)
                                  CupertinoButton(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size.square(48),
                                    onPressed: files.isEmpty
                                        ? null
                                        : () =>
                                              setState(() => _selecting = true),
                                    child: const Icon(
                                      CupertinoIcons.checkmark_square,
                                      semanticLabel: 'Select files',
                                    ),
                                  ),
                                OverflowMenuButton<String>(
                                  key: const Key('inbox-actions'),
                                  label: 'Inbox actions',
                                  groups: [
                                    [
                                      if (_selecting && driver.inbox.isNotEmpty)
                                        AnchoredMenuAction(
                                          value: 'Select All',
                                          label: driver.inbox.length > 25
                                              ? 'Select first 25 files'
                                              : 'Select All',
                                          icon: CupertinoIcons.checkmark_square,
                                        ),
                                      if (_selecting && _selected.isNotEmpty)
                                        const AnchoredMenuAction(
                                          value: 'Clear Selection',
                                          label: 'Clear Selection',
                                          icon: CupertinoIcons.xmark_square,
                                        ),
                                    ],
                                    const [
                                      AnchoredMenuAction(
                                        value: 'Refresh Inbox',
                                        label: 'Refresh Inbox',
                                        icon: CupertinoIcons.arrow_clockwise,
                                      ),
                                      AnchoredMenuAction(
                                        value: 'Manage Auto Import',
                                        label: 'Manage Auto Import',
                                        icon: CupertinoIcons.gear,
                                      ),
                                    ],
                                  ],
                                  onSelected: _runMenuAction,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const FeatureTitle('Inbox'),
                            const SizedBox(height: 4),
                            Text(
                              driver.inboxCount == 0
                                  ? 'No files to organize'
                                  : '${fileCount(driver.inboxCount)} · Encrypted & uploaded',
                              style: TextStyle(
                                fontSize: 15,
                                color: p.secondary,
                              ),
                            ),
                            if (status.pending > 0)
                              Text(
                                '${fileCount(status.pending)} waiting to upload',
                                style: TextStyle(color: p.secondary),
                              ),
                            const SizedBox(height: 20),
                            _InfoCard(
                              text: active
                                  ? 'Files are uploaded automatically from watched folders.'
                                  : !driver.supportsAutoImport
                                  ? 'Files imported on Android appear here.'
                                  : configured
                                  ? 'Automatic uploads are paused or waiting for folder access.'
                                  : 'Choose folders to upload new files automatically.',
                              action: driver.supportsAutoImport && !configured
                                  ? 'Add Folder'
                                  : 'Manage Auto Import',
                              onTap: widget.openSettings,
                            ),
                            if (_destination case final destination?) ...[
                              const SizedBox(height: 12),
                              Semantics(
                                liveRegion: true,
                                child: Group(
                                  children: [
                                    VaultRow(
                                      title:
                                          '${fileCount(_organizedCount)} added to ${destination.title}',
                                      subtitle: 'Open document',
                                      leading: const IconTile(
                                        CupertinoIcons.check_mark,
                                        TileTone.green,
                                        size: 38,
                                      ),
                                      onTap: () => Navigator.of(context).push(
                                        documentRoute(driver, destination.id),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (((_selecting ? null : _error) ??
                                    driver.inboxError)
                                case final message?) ...[
                              const SizedBox(height: 12),
                              ErrorText(message),
                              if (driver.inboxError != null)
                                CupertinoButton(
                                  onPressed: driver.retryInbox,
                                  child: const Text('Retry'),
                                ),
                            ],
                            if (driver.inboxLoading && files.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: CupertinoActivityIndicator(),
                              )
                            else if (files.isEmpty && driver.inboxError == null)
                              const Padding(
                                padding: EdgeInsets.only(top: 26),
                                child: Notice(
                                  'You’re all caught up',
                                  'New files from watched folders will appear here.',
                                  icon: CupertinoIcons.tray,
                                ),
                              ),
                          ],
                        ),
                      ),
                      SliverFadeTransition(
                        opacity: _contentOpacity,
                        sliver: SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverList.builder(
                            itemCount: entries.length,
                            itemBuilder: (context, index) {
                              final entry = entries[index];
                              if (entry is DateTime) {
                                return Padding(
                                  padding: EdgeInsets.only(
                                    top: index == 0 ? 2 : 18,
                                    bottom: 7,
                                  ),
                                  child: SectionTitle(_day(context, entry)),
                                );
                              }
                              final (
                                :file,
                                :first,
                                :last,
                              ) = entry
                                  as ({InboxFile file, bool first, bool last});
                              return DecoratedBox(
                                key: ValueKey(file.id),
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  borderRadius: BorderRadius.vertical(
                                    top: first
                                        ? const Radius.circular(14)
                                        : Radius.zero,
                                    bottom: last
                                        ? const Radius.circular(14)
                                        : Radius.zero,
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    _InboxRow(
                                      file: file,
                                      thumbnail: AttachmentThumbnail(
                                        driver: driver,
                                        file: file.attachment,
                                        active: widget.active,
                                        fallback: fileIcon(
                                          file.attachment.kind,
                                        ),
                                      ),
                                      selecting: _selecting,
                                      selected: _selected.contains(file.id),
                                      onTap: _busy
                                          ? null
                                          : () => _selecting
                                                ? _toggle(file)
                                                : _preview(file),
                                      onLongPress: _busy
                                          ? null
                                          : () => _toggle(file),
                                    ),
                                    if (!last)
                                      Container(
                                        margin: const EdgeInsets.only(
                                          left: 14,
                                          right: 12,
                                        ),
                                        height:
                                            1 /
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ),
                                        color: p.separator,
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: driver.hasMoreImports && driver.inboxLoading
                              ? const Center(
                                  child: CupertinoActivityIndicator(),
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
                if (files.isNotEmpty || _selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: SizedBox(
                      width: double.infinity,
                      child: CupertinoButton.filled(
                        foregroundColor: p.dark
                            ? p.canvas
                            : CupertinoColors.white,
                        borderRadius: BorderRadius.circular(17),
                        minimumSize: const Size.fromHeight(50),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        onPressed: _busy || (_selecting && count == 0)
                            ? null
                            : _organize,
                        child: const Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Icon(CupertinoIcons.tray, size: 21),
                            Text('Organize'),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_selecting)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Column(
                      children: [
                        if (_error case final message?) ErrorText(message),
                        Row(
                          children: [
                            Expanded(
                              child: _SelectionButton(
                                label: 'Cancel',
                                icon: CupertinoIcons.xmark,
                                foreground: p.label,
                                onPressed: _busy ? null : _cancelSelection,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _SelectionButton(
                                label: 'Delete',
                                icon: CupertinoIcons.trash,
                                foreground: p.danger,
                                onPressed: _busy || count == 0
                                    ? null
                                    : _deleteSelected,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      return ClipRect(
        child: SlideTransition(position: _entranceOffset, child: content),
      );
    },
  );

  String _day(BuildContext context, DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (date == today) return 'Today';
    if (date == DateTime(now.year, now.month, now.day - 1)) return 'Yesterday';
    return CupertinoLocalizations.of(context).datePickerMediumDate(date);
  }
}

class _SelectionButton extends StatelessWidget {
  const _SelectionButton({
    required this.label,
    required this.icon,
    required this.foreground,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color foreground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    color: Palette(context).surface,
    foregroundColor: foreground,
    borderRadius: BorderRadius.circular(17),
    minimumSize: const Size.fromHeight(48),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    onPressed: onPressed,
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [Icon(icon, size: 19), Text(label)],
    ),
  );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.text,
    required this.action,
    required this.onTap,
  });
  final String text, action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoButton(
      onPressed: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      color: Color.lerp(p.canvas, p.blueTint, .68),
      borderRadius: BorderRadius.circular(15),
      minimumSize: const Size.fromHeight(48),
      child: Row(
        children: [
          Icon(CupertinoIcons.cloud_upload, color: p.blue, size: 27),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(fontSize: 14, color: p.label)),
                const SizedBox(height: 5),
                Text(
                  action,
                  style: TextStyle(
                    color: p.blue,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(CupertinoIcons.chevron_right, color: p.chevron, size: 15),
        ],
      ),
    );
  }
}

class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.file,
    required this.thumbnail,
    required this.selecting,
    required this.selected,
    this.onTap,
    this.onLongPress,
  });
  final InboxFile file;
  final Widget thumbnail;
  final bool selecting, selected;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final green = p.dark ? const Color(0xffb2e7c3) : const Color(0xff176536);
    return Semantics(
      selected: selecting ? selected : null,
      onLongPress: onLongPress,
      child: GestureDetector(
        onLongPress: onLongPress,
        excludeFromSemantics: true,
        child: CupertinoButton(
          minimumSize: const Size.fromHeight(48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          onPressed: onTap,
          color: selected ? Color.lerp(p.surface, p.blueTint, .45) : null,
          borderRadius: BorderRadius.circular(14),
          child: Row(
            children: [
              thumbnail,
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.attachment.label,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.label,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      file.attachment.subtitle,
                      style: TextStyle(fontSize: 14, color: p.secondary),
                    ),
                    const SizedBox(height: 4),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.dark
                            ? const Color(0xff214531)
                            : const Color(0xffdcf3e2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 4,
                          children: [
                            Icon(CupertinoIcons.lock, size: 12, color: green),
                            Text(
                              'Encrypted',
                              style: TextStyle(
                                fontSize: 11,
                                color: green,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selecting
                    ? selected
                          ? CupertinoIcons.checkmark_square_fill
                          : CupertinoIcons.square
                    : CupertinoIcons.chevron_right,
                size: selecting ? 23 : 16,
                color: selected ? p.blue : p.chevron,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrganizeSheet extends StatelessWidget {
  const _OrganizeSheet(this.count);
  final int count;
  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .78,
      ),
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        color: p.surface,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.chevron,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(
                  'Organize ${fileCount(count)}',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    color: p.label,
                  ),
                ),
              ),
              const SizedBox(height: 13),
              for (final (create, title, subtitle, icon) in [
                (
                  true,
                  'Create new document',
                  'Use the selected files as attachments',
                  CupertinoIcons.doc_on_clipboard,
                ),
                (
                  false,
                  'Attach to existing document',
                  'Add the files to a document',
                  CupertinoIcons.paperclip,
                ),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: p.separator),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: VaultRow(
                      title: title,
                      subtitle: subtitle,
                      leading: IconTile(icon, TileTone.blue, size: 40),
                      onTap: () => Navigator.pop(context, create),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportDocumentPicker extends StatefulWidget {
  const _ImportDocumentPicker(this.driver, this.files);
  final VaultDriver driver;
  final List<InboxFile> files;
  @override
  State<_ImportDocumentPicker> createState() => _ImportDocumentPickerState();
}

class _ImportDocumentPickerState extends State<_ImportDocumentPicker> {
  String _query = '';
  String? _error;
  bool _busy = false;

  Future<void> _attach(VaultDocument document) async {
    if (!await confirm(
          context,
          'Attach ${fileCount(widget.files.length)}?',
          'Add the selected files to ${document.title}.',
          'Attach',
          destructive: false,
        ) ||
        !mounted)
      return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final updated = await widget.driver.organizeInbox(widget.files, document);
      if (mounted) Navigator.pop(context, updated.id);
    } on VaultException catch (error) {
      if (error.code == 'revision_conflict') {
        try {
          await widget.driver.refresh();
        } on VaultException {
          // Keep the original error in the picker.
        }
      }
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.driver,
    builder: (context, _) {
      final p = Palette(context);
      final docs = widget.driver.documents.where(
        (doc) =>
            doc.title.toLowerCase().contains(_query) ||
            doc.category.label.toLowerCase().contains(_query),
      );
      return CupertinoPageScaffold(
        backgroundColor: p.canvas,
        navigationBar: CupertinoNavigationBar(
          backgroundColor: p.canvas,
          middle: const Text('Choose Document'),
        ),
        child: SafeArea(
          child: ReadableWidth(
            child: ListView(
              padding: const EdgeInsets.all(16),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                CupertinoSearchTextField(
                  placeholder: 'Search documents',
                  onChanged: (text) =>
                      setState(() => _query = text.trim().toLowerCase()),
                ),
                const SizedBox(height: 14),
                if (_error case final message?) ErrorText(message),
                if (_busy) const CupertinoActivityIndicator(),
                if (docs.isEmpty)
                  const Notice(
                    'No matching documents',
                    'Search again or create a new document from the Inbox.',
                    icon: CupertinoIcons.doc,
                  )
                else
                  Group(
                    children: [
                      for (final doc in docs)
                        VaultRow(
                          title: doc.title,
                          subtitle:
                              '${doc.category.label} · ${doc.attachments.length} attachments',
                          leading: IconTile(
                            recordIcon(doc.style, doc.icon).$1,
                            recordIcon(doc.style, doc.icon).$2,
                          ),
                          onTap: _busy ? null : () => _attach(doc),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
