import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import '../vault/import_models.dart';
import '../vault/models.dart';
import 'anchored_menu.dart';
import 'design.dart';
import 'screen_history.dart';

class AutoImportScreen extends StatefulWidget {
  const AutoImportScreen({
    super.key,
    required this.driver,
    required this.back,
    required this.active,
  });
  final VaultDriver driver;
  final VoidCallback back;
  final bool active;

  @override
  State<AutoImportScreen> createState() => _AutoImportScreenState();
}

class _AutoImportScreenState extends State<AutoImportScreen> {
  VaultDriver get driver => widget.driver;
  bool _busy = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(covariant AutoImportScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _watch();
  }

  void _watch() {
    _poll?.cancel();
    if (widget.active && driver.supportsAutoImport) {
      unawaited(_refresh());
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    }
  }

  Future<void> _refresh() async {
    try {
      await driver.refreshAutoImport();
    } on VaultException catch (error) {
      if (mounted && _error != error.message)
        setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _run(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await driver.autoImportAction(command, args);
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(bool enabled) async {
    if (enabled &&
        !await confirm(
          context,
          'Enable automatic uploads?',
          'Kagaz will read files in the folders you select and encrypt and upload new files, including while the app is closed. Originals stay on this device. You can pause uploads or remove a folder at any time.',
          'Enable',
          destructive: false,
        ))
      return;
    if (mounted) await _set('enabled', enabled);
  }

  Future<void> _set(String key, Object value) =>
      _run('configure', {'key': key, 'value': value});

  Future<void> _pick([WatchedFolder? folder]) async {
    final include = folder == null
        ? await choices(
            context,
            'Files to import from this folder',
            driver.autoImport.existing ? [true, false] : [false, true],
            (value) =>
                value ? 'Import existing files too' : 'Import new files only',
          )
        : false;
    if (mounted && include != null) {
      await _run('folder', {
        'existing': include,
        if (folder != null) 'id': folder.id,
      });
    }
  }

  Future<void> _runFolderAction(WatchedFolder folder, String action) async {
    if (_busy) return;
    switch (action) {
      case 'View folder settings':
        await showCupertinoDialog<void>(
          context: context,
          builder: (context) => CupertinoAlertDialog(
            title: Text(folder.name),
            content: Text(
              folder.permissionLost
                  ? 'Folder access required'
                  : folder.paused
                  ? 'Monitoring paused'
                  : driver.autoImport.recursive
                  ? 'Monitoring this folder and its subfolders'
                  : 'Monitoring this folder',
            ),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      case 'Pause monitoring' || 'Resume monitoring':
        await _run('pause', {'id': folder.id, 'value': !folder.paused});
      case 'Reconnect folder':
        await _pick(folder);
      case 'Import previously excluded files':
        await _importExisting([folder]);
      case 'Reimport previously uploaded files':
        if (await confirm(
              context,
              'Reimport files?',
              'Kagaz will upload a new copy of files previously imported from this folder that are still present.',
              'Reimport',
              destructive: false,
            ) &&
            mounted) {
          await _run('reimport', {'id': folder.id});
        }
      case 'Remove folder':
        if (await confirm(
              context,
              'Remove watched folder?',
              'Kagaz will stop monitoring this folder. Original files and completed imports stay where they are.',
              'Remove',
            ) &&
            mounted) {
          await _run('remove', {'id': folder.id});
        }
    }
  }

  Future<void> _importExisting(List<WatchedFolder> folders) async {
    final folder = folders.length == 1
        ? folders.single
        : await choices(
            context,
            'Choose a folder',
            folders,
            (folder) => folder.name,
          );
    if (!mounted || folder == null) return;
    if (await confirm(
          context,
          'Import existing files?',
          'Kagaz will upload eligible files that were skipped when you added ${folder.name}.',
          'Import and Sync',
          destructive: false,
        ) &&
        mounted) {
      await _run('importExisting', {'id': folder.id});
    }
  }

  Future<void> _interval() async {
    final minutes = await choices(context, 'Requested scan interval', [
      15,
      30,
      60,
    ], _intervalText);
    if (minutes != null && mounted) await _set('minutes', minutes);
  }

  String _intervalText(int minutes) =>
      minutes == 60 ? 'Every hour' : 'Every $minutes minutes';

  Future<void> _types() async {
    final status = driver.autoImport;
    final picked = await choices(
      context,
      'Include file type',
      ['pdf', 'jpeg', 'png'],
      (type) =>
          '${status.types.contains(type) ? 'Exclude' : 'Include'} ${type.toUpperCase()}',
    );
    if (!mounted || picked == null) return;
    final types = {...status.types};
    if (!types.remove(picked)) types.add(picked);
    if (types.isEmpty) {
      setState(() => _error = 'Keep at least one file type enabled.');
    } else {
      await _set('types', types.toList());
    }
  }

  Future<void> _notifications(bool value) async {
    if (value &&
        !await confirm(
          context,
          'Import notifications?',
          'Kagaz can tell you how many files were imported. Notifications contain only the count.',
          'Continue',
          destructive: false,
        ))
      return;
    if (mounted) await _run('notifications', {'value': value});
  }

  Future<void> _devices() async {
    await Navigator.of(context).push<void>(
      CupertinoPageRoute(
        settings: VaultScreen(_ImportDevices.new),
        builder: (_) => _ImportDevices(driver),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: driver,
    builder: (context, _) {
      final p = Palette(context);
      final status = driver.autoImport;
      final compact =
          MediaQuery.sizeOf(context).width >= 360 &&
          MediaQuery.textScalerOf(context).scale(16) <= 20;
      final supported = driver.supportsAutoImport;
      final running =
          status.manualSyncPending ||
          ['queued', 'scanning', 'uploading'].contains(status.activity);
      final canSync = status.folders.any(
        (folder) => !folder.paused && !folder.permissionLost,
      );
      final skippedFolders = status.folders
          .where(
            (folder) =>
                !folder.paused && !folder.permissionLost && folder.excluded > 0,
          )
          .toList();
      return ColoredBox(
        color: p.canvas,
        child: SafeArea(
          bottom: false,
          child: ReadableWidth(
            child: ListView(
              key: const Key('auto-import-scroll'),
              padding: const EdgeInsets.fromLTRB(16, 5, 16, 20),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size.square(48),
                    onPressed: widget.back,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(CupertinoIcons.chevron_left, size: 19),
                        Text('Settings'),
                      ],
                    ),
                  ),
                ),
                const FeatureTitle('Auto Import'),
                const SizedBox(height: 18),
                if (_error case final message?) ...[
                  ErrorText(message),
                  const SizedBox(height: 8),
                ],
                if (_busy) const CupertinoActivityIndicator(),
                if (!supported)
                  const Group(
                    children: [
                      Notice(
                        'Folder monitoring is available on Android',
                        'You can view and organize imports from another device in the Inbox.',
                        icon: CupertinoIcons.cloud_upload,
                      ),
                    ],
                  )
                else ...[
                  Group(
                    children: [
                      _switch(
                        'Automatic uploads',
                        CupertinoIcons.cloud_upload,
                        status.enabled,
                        _toggle,
                        subtitle: 'Watch selected folders and upload new files automatically.',
                        tile: true,
                      ),
                    ],
                  ),
                  const SizedBox(height: 15),
                  const SectionTitle('Watched folders'),
                  const SizedBox(height: 7),
                  Group(
                    indent: 60,
                    children: [
                      for (final folder in status.folders)
                        VaultRow(
                          title: folder.name,
                          subtitle: folder.permissionLost
                              ? 'Folder access required'
                              : folder.paused
                              ? 'Paused'
                              : 'Android folder',
                          leading: const IconTile(
                            CupertinoIcons.folder,
                            TileTone.blue,
                            size: 39,
                          ),
                          trailing: folder.permissionLost
                              ? CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size.square(48),
                                  onPressed: _busy ? null : () => _pick(folder),
                                  child: const Icon(
                                    CupertinoIcons.arrow_clockwise,
                                    semanticLabel: 'Reconnect folder',
                                  ),
                                )
                              : OverflowMenuButton<String>(
                                  label: 'Folder actions',
                                  enabled: !_busy,
                                  groups: [
                                    [
                                      const AnchoredMenuAction(
                                        value: 'View folder settings',
                                        label: 'View folder settings',
                                        icon: CupertinoIcons.gear,
                                      ),
                                      AnchoredMenuAction(
                                        value: folder.paused
                                            ? 'Resume monitoring'
                                            : 'Pause monitoring',
                                        label: folder.paused
                                            ? 'Resume monitoring'
                                            : 'Pause monitoring',
                                        icon: folder.paused
                                            ? CupertinoIcons.play
                                            : CupertinoIcons.pause,
                                      ),
                                      const AnchoredMenuAction(
                                        value: 'Reconnect folder',
                                        label: 'Reconnect folder',
                                        icon: CupertinoIcons.link,
                                      ),
                                    ],
                                    [
                                      if (!folder.paused)
                                        const AnchoredMenuAction(
                                          value: 'Import previously excluded files',
                                          label: 'Import previously excluded files',
                                          icon: CupertinoIcons.cloud_upload,
                                        ),
                                      const AnchoredMenuAction(
                                        value: 'Reimport previously uploaded files',
                                        label: 'Reimport previously uploaded files',
                                        icon: CupertinoIcons.arrow_clockwise,
                                      ),
                                    ],
                                    const [
                                      AnchoredMenuAction(
                                        value: 'Remove folder',
                                        label: 'Remove folder',
                                        icon: CupertinoIcons.trash,
                                        destructive: true,
                                      ),
                                    ],
                                  ],
                                  onSelected: (action) =>
                                      _runFolderAction(folder, action),
                                ),
                        ),
                      if (status.folders.isEmpty)
                        const VaultRow(
                          title: 'No watched folders',
                          subtitle: 'Choose a local folder to start.',
                        ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: _tintedButton(
                          context,
                          'Add Folder',
                          CupertinoIcons.add,
                          _busy ? null : _pick,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Group(
                    indent: 60,
                    children: [
                      _switch(
                        'Upload over Wi-Fi only',
                        CupertinoIcons.wifi,
                        status.wifi,
                        (value) => _set('wifi', value),
                      ),
                      _switch(
                        'Include subfolders',
                        CupertinoIcons.folder,
                        status.recursive,
                        (value) => _set('recursive', value),
                      ),
                      _switch(
                        'Import existing files',
                        CupertinoIcons.doc_on_doc,
                        status.existing,
                        (value) => _set('existing', value),
                      ),
                      VaultRow(
                        title: 'Scan interval',
                        padding: 7,
                        subtitle: _intervalText(status.minutes),
                        leading: Icon(
                          CupertinoIcons.clock,
                          size: 23,
                          color: p.secondary,
                        ),
                        onTap: _busy ? null : _interval,
                      ),
                      VaultRow(
                        title: 'Last scan',
                        padding: 8,
                        subtitle: compact ? null : _lastScan(context, status),
                        trailing: compact
                            ? ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth:
                                      MediaQuery.sizeOf(context).width * .48,
                                ),
                                child: Text(
                                  _lastScan(context, status),
                                  style: TextStyle(
                                    color: p.secondary,
                                    fontSize: 13,
                                  ),
                                  textAlign: TextAlign.end,
                                ),
                              )
                            : null,
                        leading: Icon(
                          status.scanSucceeded
                              ? CupertinoIcons.check_mark_circled
                              : CupertinoIcons.clock,
                          size: 22,
                          color: status.scanSucceeded
                              ? p.dark
                                    ? const Color(0xffb2e7c3)
                                    : const Color(0xff176536)
                              : p.secondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _tintedButton(
                    context,
                    running ? 'Syncing…' : 'Sync Now',
                    CupertinoIcons.arrow_2_circlepath,
                    !canSync || running || _busy ? null : () => _run('sync'),
                  ),
                  const SizedBox(height: 11),
                  Text(
                    _activityText(status),
                    style: TextStyle(fontSize: 13, color: p.secondary),
                  ),
                  if (!running && skippedFolders.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Files already in these folders were skipped when the folders were added.',
                      style: TextStyle(fontSize: 13, color: p.secondary),
                    ),
                    CupertinoButton(
                      onPressed: _busy
                          ? null
                          : () => _importExisting(skippedFolders),
                      child: const Text('Import skipped files'),
                    ),
                  ],
                  if (status.activity == 'auth')
                    CupertinoButton(
                      onPressed: _busy ? null : () => _run('connect'),
                      child: const Text('Reconnect uploads'),
                    ),
                  if (status.lastUpload case final time?)
                    Text(
                      'Last upload · ${_time(context, time)}',
                      style: TextStyle(fontSize: 13, color: p.secondary),
                    ),
                  const SizedBox(height: 9),
                  Text(
                    'Android can delay scans to save battery. The existing-files preference applies when you add a folder.',
                    style: TextStyle(fontSize: 13, color: p.secondary),
                  ),
                  const SizedBox(height: 18),
                  const SectionTitle('Upload options'),
                  const SizedBox(height: 7),
                  Group(
                    children: [
                      VaultRow(
                        title: 'File types',
                        subtitle: status.types
                            .map((type) => type.toUpperCase())
                            .join(', '),
                        leading: Icon(CupertinoIcons.doc, color: p.blue),
                        onTap: _busy ? null : _types,
                      ),
                      VaultRow(
                        title: 'Upload queue',
                        subtitle:
                            '${status.pending} pending · ${status.failed} failed',
                        leading: Icon(CupertinoIcons.tray, color: p.blue),
                      ),
                      if (status.failed > 0)
                        VaultRow(
                          title: 'Retry failed uploads',
                          subtitle: switch (status.failureReason) {
                            'quota' => 'The vault storage limit was reached.',
                            'file_size' =>
                              'Files must be between 1 byte and 25 MiB.',
                            'unknown_size' =>
                              'Use a folder that reports file sizes.',
                            'incomplete' =>
                              'Check that the source file has finished saving.',
                            _ => 'Check that the source files are readable and local storage is available.',
                          },
                          onTap: _busy ? null : () => _run('retry'),
                        ),
                      _switch(
                        'Import notifications',
                        CupertinoIcons.bell,
                        status.notifications,
                        _notifications,
                      ),
                      VaultRow(
                        title: 'Manage import devices',
                        leading: Icon(
                          CupertinoIcons.device_phone_portrait,
                          color: p.blue,
                        ),
                        onTap: _busy ? null : _devices,
                      ),
                      VaultRow(
                        title: 'Import diagnostics',
                        subtitle:
                            'Queue, recent errors, and screenshot controls',
                        leading: Icon(
                          CupertinoIcons.info_circle,
                          color: p.blue,
                        ),
                        onTap: _busy
                            ? null
                            : () => _run('diagnostics', {'dark': p.dark}),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _switch(
    String title,
    IconData icon,
    bool value,
    ValueChanged<bool> action, {
    String? subtitle,
    bool tile = false,
  }) => Builder(
    builder: (context) => VaultRow(
      title: title,
      titleSize: 16,
      padding: tile ? 8 : 5,
      subtitle: subtitle,
      leading: tile
          ? IconTile(icon, TileTone.blue, size: 39)
          : Icon(icon, size: 23, color: Palette(context).blue),
      trailing: Semantics(
        label: title,
        child: CupertinoSwitch(
          value: value,
          activeTrackColor: Palette(context).blue,
          onChanged: _busy ? null : action,
        ),
      ),
    ),
  );

  String _activityText(AutoImportStatus status) => switch (status.activity) {
    'scanning' => 'Scanning watched folders…',
    'uploading' => 'Encrypting and uploading files…',
    'permission' =>
      'Folder access required. Reconnect the affected folder to continue.',
    'auth' => 'Reconnect this device to the vault service to upload files.',
    'wifi' => 'Waiting for an unmetered Wi-Fi connection.',
    'network' => 'Waiting for a network connection.',
    'pending' => '${fileCount(status.pending)} waiting to upload.',
    'failed' => 'Some files could not be uploaded.',
    'scan_failed' => 'The scan could not finish. Try syncing again.',
    'upload_unavailable' =>
      'Upload encryption could not start. Queued files are still waiting.',
    'queued' => 'Sync requested. Waiting for Android to start.',
    'paused' =>
      status.folders.isEmpty
          ? 'Add a folder to sync files.'
          : status.folders.every((folder) => folder.paused)
          ? 'Resume a watched folder to sync files.'
          : 'Automatic uploads are paused. You can still sync manually.',
    _ =>
      status.enabled && status.folders.isEmpty
          ? 'Add a folder to begin scanning.'
          : 'Uploads are up to date.',
  };

  String _lastScan(BuildContext context, AutoImportStatus status) =>
      status.lastScan == null
      ? 'Never scanned'
      : _time(context, status.lastScan!);

  String _time(BuildContext context, DateTime time) {
    final local = time.toLocal();
    final localization = CupertinoLocalizations.of(context);
    final now = DateTime.now();
    final date =
        local.year == now.year &&
            local.month == now.month &&
            local.day == now.day
        ? 'Today'
        : localization.datePickerMediumDate(local);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final hour = use24 ? local.hour : (local.hour + 11) % 12 + 1;
    final hourText = localization.datePickerHour(hour);
    final minutes = localization.datePickerMinute(local.minute);
    final period = local.hour < 12
        ? localization.anteMeridiemAbbreviation
        : localization.postMeridiemAbbreviation;
    return '$date, $hourText:$minutes${use24 ? '' : ' $period'}';
  }
}

Widget _tintedButton(
  BuildContext context,
  String title,
  IconData icon,
  VoidCallback? action,
) {
  final p = Palette(context);
  return SizedBox(
    width: double.infinity,
    child: CupertinoButton(
      onPressed: action,
      color: p.blueTint,
      disabledColor: p.input,
      borderRadius: BorderRadius.circular(15),
      minimumSize: const Size.fromHeight(48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 7,
        children: [
          Icon(icon, color: action == null ? p.secondary : p.blue, size: 22),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: action == null ? p.secondary : p.blue,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ImportDevices extends StatefulWidget {
  const _ImportDevices(this.driver);
  final VaultDriver driver;
  @override
  State<_ImportDevices> createState() => _ImportDevicesState();
}

class _ImportDevicesState extends State<_ImportDevices> {
  late Future<List<({String id, DateTime expires})>> _devices = widget.driver
      .importDevices();
  String? _error;
  bool _busy = false;

  Future<void> _run(Future<void> Function() operation) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
      if (mounted) setState(() => _devices = widget.driver.importDevices());
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: Palette(context).canvas,
    navigationBar: const CupertinoNavigationBar(middle: Text('Import Devices')),
    child: SafeArea(
      child: FutureBuilder(
        future: _devices,
        builder: (context, snapshot) => ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_error case final message?) ErrorText(message),
              if (_busy || snapshot.connectionState == ConnectionState.waiting)
                const CupertinoActivityIndicator(),
              if (snapshot.hasError)
                const ErrorText('Import devices are temporarily unavailable.'),
              Group(
                children: [
                  for (final item in snapshot.data ?? const [])
                    VaultRow(
                      title: 'Device ${item.id.substring(0, 6)}',
                      subtitle:
                          'Expires ${CupertinoLocalizations.of(context).datePickerMediumDate(item.expires)}',
                      onTap: _busy
                          ? null
                          : () async {
                              if (await confirm(
                                    context,
                                    'Revoke device?',
                                    'This device must reconnect before it can upload imports.',
                                    'Revoke',
                                  ) &&
                                  mounted) {
                                await _run(
                                  () =>
                                      widget.driver.revokeImportDevice(item.id),
                                );
                              }
                            },
                    ),
                  if (snapshot.data?.isEmpty == true)
                    const VaultRow(title: 'No enrolled devices'),
                ],
              ),
              const SizedBox(height: 14),
              CupertinoButton(
                onPressed: _busy
                    ? null
                    : () async {
                        if (await confirm(
                              context,
                              'Rotate import key?',
                              'This device will use a new import key. Other devices will need to reconnect. Older imports stay readable.',
                              'Rotate',
                              destructive: false,
                            ) &&
                            mounted) {
                          await _run(
                            () => widget.driver.autoImportAction('rotate'),
                          );
                        }
                      },
                child: const Text('Rotate Import Key'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
