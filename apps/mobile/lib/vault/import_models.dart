import 'models.dart';

typedef InboxPage = ({List<InboxFile> files, int count, String? next});

class InboxFile {
  const InboxFile(this.attachment, this.importedAt);
  final Attachment attachment;
  final DateTime importedAt;
  String get id => attachment.id;
}

class WatchedFolder {
  const WatchedFolder(
    this.id,
    this.name,
    this.paused,
    this.permissionLost, [
    this.excluded = 0,
  ]);
  final String id, name;
  final bool paused, permissionLost;
  final int excluded;
}

class AutoImportStatus {
  const AutoImportStatus({
    this.enabled = false,
    this.credentialReady = false,
    this.manualSyncPending = false,
    this.wifi = true,
    this.recursive = true,
    this.existing = false,
    this.notifications = false,
    this.minutes = 15,
    this.pending = 0,
    this.failed = 0,
    this.activity = 'never',
    this.failureReason,
    this.lastScan,
    this.folders = const [],
    this.types = const {'pdf', 'jpeg', 'png'},
    this.lastUpload,
    this.scanSucceeded = false,
  });

  factory AutoImportStatus.fromMap(Map<Object?, Object?> map) =>
      AutoImportStatus(
        enabled: map['enabled'] == true,
        credentialReady: map['credentialReady'] == true,
        manualSyncPending: map['manualSyncPending'] == true,
        wifi: map['wifi'] != false,
        recursive: map['recursive'] != false,
        existing: map['existing'] == true,
        notifications: map['notifications'] == true,
        minutes: map['minutes'] as int? ?? 15,
        pending: map['pending'] as int? ?? 0,
        failed: map['failed'] as int? ?? 0,
        activity: map['activity'] as String? ?? 'never',
        failureReason: map['failureReason'] as String?,
        lastScan: _time(map['lastScan']),
        lastUpload: _time(map['lastUpload']),
        scanSucceeded: map['scanSucceeded'] == true,
        types:
            (map['types'] as List?)?.cast<String>().toSet() ??
            const {'pdf', 'jpeg', 'png'},
        folders: [
          for (final folder in (map['folders'] as List? ?? []).cast<Map>())
            WatchedFolder(
              folder['id'] as String,
              folder['name'] as String,
              folder['paused'] == true,
              folder['permissionLost'] == true,
              folder['excluded'] as int? ?? 0,
            ),
        ],
      );

  static DateTime? _time(Object? value) =>
      value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;

  final bool enabled,
      credentialReady,
      manualSyncPending,
      wifi,
      recursive,
      existing,
      notifications,
      scanSucceeded;
  final int minutes, pending, failed;
  final String activity;
  final String? failureReason;
  final DateTime? lastScan, lastUpload;
  final List<WatchedFolder> folders;
  final Set<String> types;
}
