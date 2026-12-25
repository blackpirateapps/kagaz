import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'import_models.dart';

enum VaultStage { starting, signedOut, setup, locked, open }

enum Appearance { system, light, dark }

typedef AccountPasswordPrompt = Future<String?> Function();

const appPinLength = 12;

bool validAppPin(String pin) =>
    RegExp(r'^[0-9]{6,12}$').stringMatch(pin) == pin;

class SelectedAttachment {
  const SelectedAttachment(
    this.name,
    this.kind,
    this.size,
    this.open, {
    this.dimensions,
    this.release,
    String? mime,
  }) : _mime = mime;
  final String name;
  final FileKind kind;
  final int size;
  final Stream<List<int>> Function() open;
  final Future<void> Function()? release;
  final ImageDimensions? dimensions;
  final String? _mime;
  String get mime => _mime ?? kind.mime;
  String get subtitle => attachmentSubtitle(kind, size, dimensions);

  static Future<SelectedAttachment> inspect(
    String name,
    FileKind kind,
    int size,
    Stream<List<int>> Function() open, {
    String? mime,
    Future<void> Function()? release,
  }) async {
    if (!kind.isImage)
      return SelectedAttachment(
        name,
        kind,
        size,
        open,
        mime: mime,
        release: release,
      );

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in open()) {
      if (chunk.length > size - bytes.length) {
        throw const VaultException('The file size changed. Choose it again.');
      }
      bytes.add(chunk);
    }
    if (bytes.length != size) {
      throw const VaultException('The file size changed. Choose it again.');
    }
    final buffer = await ImmutableBuffer.fromUint8List(bytes.takeBytes());
    ImageDimensions? dimensions;
    try {
      final descriptor = await ImageDescriptor.encoded(buffer);
      try {
        dimensions = (width: descriptor.width, height: descriptor.height);
      } finally {
        descriptor.dispose();
      }
    } on Exception {
      // Keep files with unreadable image headers attachable.
    } finally {
      buffer.dispose();
    }
    return SelectedAttachment(
      name,
      kind,
      size,
      open,
      dimensions: dimensions,
      mime: mime,
      release: release,
    );
  }
}

class PasskeyInfo {
  const PasskeyInfo(this.id, this.createdAt);
  final String id;
  final DateTime createdAt;
}

class VaultPreview {
  VaultPreview(this.id, this.bytes);
  final String id;
  final Uint8List bytes;

  void clear() => bytes.fillRange(0, bytes.length, 0);
}

abstract class VaultDriver extends ChangeNotifier {
  VaultStage get stage;
  List<VaultDocument> get documents;
  bool get loading;
  String? get syncError;
  Appearance get appearance;
  bool get biometricEnabled;
  bool get biometricsAvailable;
  bool get supportsDeviceUnlock => true;
  bool get supportsPasskeys => true;
  bool get supportsShareSheet => true;
  bool get screenLockAvailable => false;
  bool get screenLockEnabled => false;
  bool get supportsAppPin => false;
  bool get appPinEnabled => false;
  bool get supportsScreenshotSetting => false;
  bool get screenshotsAllowed => false;

  Future<void> setScreenshotsAllowed(bool allowed) async =>
      throw const VaultException('The screenshot setting is unavailable.');

  Future<void> start();
  Future<void> setAppearance(Appearance value);
  Future<void> signIn({String? invite});
  Future<void> signInWithPassword(
    String username,
    String password, {
    String? invite,
  });
  Future<String> prepareSetup(String password);
  Future<void> finishSetup();
  Future<void> unlock(String password);
  Future<void> syncPassphrase() async =>
      throw const VaultException('Passphrase sync is unavailable.');
  Future<void> unlockBiometric();
  Future<void> setBiometric(bool enabled);
  Future<void> unlockScreenLock() async =>
      throw const VaultException('Device screen lock is unavailable.');
  Future<void> setScreenLock(bool enabled) async =>
      throw const VaultException('Device screen lock is unavailable.');
  Future<void> unlockAppPin(String pin) async =>
      throw const VaultException('App PIN unlock is unavailable.');
  Future<void> setAppPin(String? pin, {String? passphrase}) async =>
      throw const VaultException('App PIN unlock is unavailable.');
  Future<void> replacePassword(
    String newPassword, {
    String? oldPassword,
    String? recovery,
    AccountPasswordPrompt? requestAccountPassword,
  });
  Future<String> prepareRecoveryRotation() async =>
      throw const VaultException('Recovery key rotation is unavailable.');
  Future<void> confirmRecoveryRotation({
    AccountPasswordPrompt? requestAccountPassword,
  }) async => throw const VaultException('Recovery key rotation is unavailable.');
  void discardRecoveryRotation() {}
  Future<Uri> createInvite({
    AccountPasswordPrompt? requestAccountPassword,
  }) async => throw const VaultException('Invitations are unavailable.');
  Future<void> shareInvite(Uri link, {Rect? origin}) async =>
      throw const VaultException('Sharing is unavailable.');
  Future<void> addPasskey({AccountPasswordPrompt? requestAccountPassword});
  Future<List<PasskeyInfo>> passkeys();
  Future<void> removePasskey(String id);
  Future<void> signOut();
  void lock();
  void background() => lock();
  void foreground() {}
  void userActivity() {}
  bool get restoreScreenAfterLock => false;
  bool get restoringLists => loading || inboxLoading;
  Future<void> refresh();
  Future<void> save(VaultDocument document);
  Future<void> deleteDocument(String id);
  Future<List<SelectedAttachment>> pickFiles();
  Future<void> attach(
    String documentId,
    SelectedAttachment selection,
    String label,
    TransferControl control,
    ValueChanged<TransferPhase> onPhase,
  );
  Future<void> rename(String documentId, Attachment attachment, String label);
  Future<void> remove(String documentId, String attachmentId);
  Future<void> transferAttachment(
    VaultDocument source,
    Attachment attachment,
    VaultDocument destination, {
    required bool copy,
    String? section,
  }) async => throw const VaultException('Attachment transfer is unavailable.');
  Future<VaultPreview> preview(String documentId, Attachment attachment);
  Future<Uint8List?> thumbnail(
    Attachment attachment, {
    String? documentId,
    required bool Function() visible,
  }) async => null;
  Future<void> discardPreview(VaultPreview preview);
  Future<void> export(VaultPreview preview, Attachment attachment, {Rect? origin});
  List<InboxFile> get inbox => const [];
  int get inboxCount => 0;
  bool get inboxLoading => false;
  bool get hasMoreImports => false;
  String? get inboxError => null;
  bool get supportsAutoImport => false;
  AutoImportStatus get autoImport => const AutoImportStatus();
  Future<void> refreshInbox({bool more = false}) async {}
  Future<void> retryInbox() => refreshInbox();
  Future<void> refreshAutoImport() async {}
  Future<void> autoImportAction(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {}
  Future<List<({String id, DateTime expires})>> importDevices() async => [];
  Future<void> revokeImportDevice(String id) async {}
  Future<VaultPreview> previewInbox(InboxFile file) =>
      throw const VaultException('This import is unavailable.');
  Future<void> renameInbox(InboxFile file, String label) =>
      throw const VaultException('This import is unavailable.');
  Future<void> deleteInbox(InboxFile file) =>
      throw const VaultException('This import is unavailable.');
  Future<VaultDocument> organizeInbox(
    List<InboxFile> files,
    VaultDocument document,
  ) => throw const VaultException('These imports are unavailable.');
}
