import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'models.dart';

enum VaultStage { starting, signedOut, setup, locked, open }

enum Appearance { system, light, dark }

typedef AccountPasswordPrompt = Future<String?> Function();

class SelectedAttachment {
  const SelectedAttachment(this.name, this.kind, this.size, this.open);
  final String name;
  final FileKind kind;
  final int size;
  final Stream<List<int>> Function() open;
  String get subtitle => '${kind.label} · ${formatBytes(size)}';
}

class PasskeyInfo {
  const PasskeyInfo(this.id, this.createdAt);
  final String id;
  final DateTime createdAt;
}

abstract class VaultDriver extends ChangeNotifier {
  VaultStage get stage;
  List<VaultDocument> get documents;
  bool get loading;
  String? get syncError;
  Appearance get appearance;
  bool get biometricEnabled;
  bool get biometricsAvailable;

  Future<void> start();
  Future<void> setAppearance(Appearance value);
  Future<void> signIn({String? invite});
  Future<void> signInWithPassword(String username, String password, {String? invite});
  Future<String> prepareSetup(String password);
  Future<void> finishSetup();
  Future<void> unlock(String password);
  Future<void> unlockBiometric();
  Future<void> setBiometric(bool enabled);
  Future<void> replacePassword(
    String newPassword, {
    String? oldPassword,
    String? recovery,
    AccountPasswordPrompt? requestAccountPassword,
  });
  Future<void> addPasskey({AccountPasswordPrompt? requestAccountPassword});
  Future<List<PasskeyInfo>> passkeys();
  Future<void> removePasskey(String id);
  Future<void> signOut();
  void lock();
  void background() => lock();
  void foreground() {}
  Future<void> refresh();
  Future<void> save(VaultDocument document);
  Future<void> deleteDocument(String id);
  Future<SelectedAttachment?> pickFile();
  Future<void> attach(
    String documentId,
    SelectedAttachment selection,
    String label,
    TransferControl control,
    ValueChanged<TransferPhase> onPhase,
  );
  Future<void> rename(String documentId, Attachment attachment, String label);
  Future<void> remove(String documentId, String attachmentId);
  Future<File> preview(String documentId, Attachment attachment);
  Future<void> discardPreview(File file);
  Future<void> export(File file, Attachment attachment, {Rect? origin});
}
