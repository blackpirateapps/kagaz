import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/painting.dart';

import 'package:sodium/sodium_sumo.dart';

import 'api.dart';
import 'crypto.dart';
import 'driver.dart';
import 'models.dart';
import 'platform.dart';
import 'repository.dart';

class MobileVault extends VaultDriver {
  MobileVault(this.api, this.device, this.crypto);
  final VaultApi api;
  final DeviceServices device;
  final VaultCrypto crypto;

  String? _account;
  VaultRepository? _repository;
  (PasswordEnvelope, String)? _pendingSetup;
  VaultStage _stage = VaultStage.starting;
  Appearance _appearance = Appearance.system;
  List<VaultDocument> _documents = [];
  String? _syncError;
  bool _loading = false,
      _biometric = false,
      _available = false,
      _background = false;
  bool _revoking = false, _resumingTransfers = false;
  VaultRepository? _resumedTransfersFor;
  int _generation = 0, _external = 0;
  Timer? _backgroundTimer, _shareTimer;

  @override
  VaultStage get stage => _stage;
  @override
  Appearance get appearance => _appearance;
  @override
  List<VaultDocument> get documents => List.unmodifiable(_documents);
  @override
  String? get syncError => _syncError;
  @override
  bool get loading => _loading;
  @override
  bool get biometricEnabled => _biometric;
  @override
  bool get biometricsAvailable => _available;

  String get _owner =>
      _account ??
      (throw const VaultException('Sign in again to open your vault.'));
  CryptoContext get _context => CryptoContext(_owner);

  VaultRepository get _open =>
      _repository ??
      (throw const VaultException(
        'Unlock your vault and try again.',
        code: 'locked',
      ));

  void _active(int generation) {
    if (_generation != generation || _background) {
      throw const VaultException(
        'The app was locked while paused. Try again.',
        code: 'locked',
      );
    }
  }

  Future<T> _platform<T>(Future<T> Function() action) async {
    final generation = _generation;
    _external++;
    try {
      final result = await action();
      // Some providers deliver the activity result before the next Flutter
      // lifecycle notification. Wait briefly for that foreground transition.
      for (var attempt = 0; _background && attempt < 10; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      _active(generation);
      return result;
    } finally {
      _external--;
      if (_background && _external == 0) lock();
    }
  }

  @override
  void foreground() {
    _background = false;
    _backgroundTimer?.cancel();
  }

  @override
  void background() {
    if (_background) return;
    _background = true;
    if (_external == 0) {
      lock();
    } else {
      // A system picker, passkey prompt, or share sheet can pause the app.
      // The lifecycle UI still covers the vault while the app is inactive.
      _backgroundTimer = Timer(const Duration(minutes: 2), lock);
    }
  }

  @override
  Future<void> start() async {
    try {
      _appearance = await device.appearance();
      final previews = await device.previews();
      await previews.delete(recursive: true);
      await device.clearShares();
      _available = await device.biometricsAvailable();
      final stored = await device.session();
      if (stored == null) {
        _stage = VaultStage.signedOut;
      } else {
        api.token = stored;
        await _loadAccount();
      }
      _syncError = null;
    } on VaultException catch (error) {
      if (error.code == 'session_required') {
        await _expireSession();
      } else {
        _syncError = error.message;
      }
    } on Exception {
      _syncError =
          'Kagaz could not open its protected device storage. Try again.';
    } finally {
      notifyListeners();
    }
  }

  @override
  Future<void> setAppearance(Appearance value) async {
    try {
      await device.setAppearance(value);
      _appearance = value;
      notifyListeners();
    } on Exception {
      throw const VaultException(
        'The appearance preference could not be saved.',
      );
    }
  }

  Future<void> _loadAccount() async {
    final vault = await api.json('GET', 'vault');
    _account = vault['account'] as String;
    _biometric = await device.cacheEnabled(_owner);
    _stage = vault['initialized'] == true
        ? VaultStage.locked
        : VaultStage.setup;
    notifyListeners();
  }

  Future<Json> _passkey(
    String start,
    String finish,
    Json payload, {
    bool register = false,
  }) async {
    final begin = await api.json('POST', 'auth/$start', payload);
    final credential = await _platform(
      () => device.usePasskey(begin['options'] as Json, register: register),
    );
    return api.json('POST', 'auth/$finish', {
      ...payload,
      'requestId': begin['requestId'],
      'credential': credential,
    });
  }

  @override
  Future<void> signIn({String? invite}) => _withSession(() {
    final route = invite != null ? 'register' : 'signin';
    return _passkey('$route/start', '$route/finish', {
      'invite': ?invite,
    }, register: invite != null);
  });

  @override
  Future<void> signInWithPassword(String username, String password, {String? invite}) =>
      _withSession(() => api.json(
        'POST',
        invite == null ? 'auth/password/signin' : 'auth/password/register',
        {'username': username, 'password': password, 'invite': ?invite},
      ));

  Future<void> _withSession(Future<Json> Function() authenticate) async {
    if (api.token == null) {
      final response = await _guard(authenticate);
      final token = response['token'] as String;
      try {
        await device.setSession(token);
        api.token = token;
      } on Exception {
        throw const VaultException(
          'The session could not be saved on this device. Sign in again.',
        );
      }
    }
    await _guard(_loadAccount);
  }

  @override
  Future<String> prepareSetup(String password) async {
    final generation = _generation;
    final ready = await _guard(() => api.json('GET', 'vault'));
    if (ready['initialized'] == true) {
      _stage = VaultStage.locked;
      notifyListeners();
      throw const VaultException(
        'A vault already exists. Unlock it with your passphrase.',
      );
    }
    final key = crypto.key();
    final recovery = crypto.key();
    try {
      final envelope = await crypto.passwordEnvelope(
        password,
        key,
        _context,
        1,
      );
      _active(generation);
      final wrapped = crypto.wrap(recovery, key, _context.aad('recovery-key'));
      // Retain the key in a secure native buffer until recovery confirmation.
      _pendingSetup = (envelope, wrapped);
      _setupUnlock?.dispose();
      _setupUnlock = crypto.importKey(key.extractBytes());
      return crypto.recoveryCode(recovery);
    } finally {
      key.dispose();
      recovery.dispose();
    }
  }

  SecureKey? _setupUnlock;

  @override
  Future<void> finishSetup() async {
    final pending = _pendingSetup;
    if (pending == null) throw const VaultException('Start vault setup again.');
    final generation = _generation;
    final account = _owner;
    try {
      await _guard(
        () => api.json('POST', 'vault/initialize', {
          'password': pending.$1.toJson(),
          'recovery': pending.$2,
        }),
      );
    } on VaultException catch (error) {
      if (error.code == 'already_initialized') {
        lock();
        await _loadAccount();
      }
      rethrow;
    }
    _active(generation);
    final key = _setupUnlock;
    _setupUnlock = null;
    _pendingSetup = null;
    if (key == null) {
      await _loadAccount();
      return;
    }
    _unlock(account, key);
  }

  @override
  Future<void> unlock(String password) async {
    final generation = _generation;
    final owner = _owner;
    final envelope = await _getEnvelope();
    final key = await _guard(
      () => crypto.unlockPassword(password, envelope.$1, CryptoContext(owner)),
    );
    try {
      _active(generation);
    } catch (_) {
      key.dispose();
      rethrow;
    }
    _unlock(owner, key);
  }

  @override
  Future<void> unlockBiometric() async {
    final generation = _generation;
    final owner = _owner;
    try {
      await _getEnvelope();
      final stored = await _platform(() => device.cachedKey(owner));
      if (stored == null)
        throw const VaultException(
          'The saved key is unavailable. Unlock with your passphrase.',
        );
      _active(generation);
      _unlock(owner, crypto.importKey(decodeBytes(stored)));
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'Biometric unlock did not complete. Try again or use your passphrase.',
      );
    }
  }

  @override
  Future<void> setBiometric(bool enabled) async {
    if (enabled && !_available)
      throw const VaultException(
        'Set up strong biometrics in your device settings first.',
      );
    final owner = _owner;
    try {
      final encoded = enabled
          ? _open.vaultKey.runUnlockedSync(encodeBytes)
          : null;
      await _platform(() => device.setCachedKey(owner, encoded));
      await device.setCacheEnabled(owner, enabled);
      _biometric = enabled;
      notifyListeners();
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'The biometric setting could not be saved. Check device enrollment and try again.',
      );
    }
  }

  Future<(PasswordEnvelope, String)> _getEnvelope() async => _guard(() async {
    final data = await api.json('GET', 'vault');
    if (data['initialized'] != true || data['account'] != _owner) {
      throw const VaultException(
        'The account vault is not ready. Sign in again.',
      );
    }
    final envelope = PasswordEnvelope.fromJson(data['password'] as Json);
    if (envelope.revision != data['revision'])
      throw const FormatException('Envelope revision mismatch');
    return (envelope, data['recovery'] as String);
  });

  void _unlock(String owner, SecureKey key) {
    _repository?.close();
    _repository = VaultRepository(api, crypto, device, owner, key);
    _stage = VaultStage.open;
    _documents = [];
    _syncError = null;
    _loading = true;
    notifyListeners();
    unawaited(_afterUnlock());
  }

  Future<void> _afterUnlock() async {
    try {
      await refresh();
    } on VaultException {
      // Vault displays the sync error with Retry.
    }
  }

  Future<String> _fresh(String scope, [AccountPasswordPrompt? requestAccountPassword]) async {
    final begin = await api.json('POST', 'auth/reauth/start', {'scope': scope});
    if (begin['method'] == 'password') {
      final password = await requestAccountPassword?.call();
      if (password == null) {
        throw const VaultException('Account verification was cancelled.');
      }
      final proof = await api.json('POST', 'auth/reauth/password', {
        'scope': scope, 'password': password,
      });
      return proof['proof'] as String;
    }
    final credential = await _platform(
      () => device.usePasskey(begin['options'] as Json, register: false),
    );
    final proof = await api.json('POST', 'auth/reauth/finish', {
      'scope': scope, 'requestId': begin['requestId'], 'credential': credential,
    });
    return proof['proof'] as String;
  }

  @override
  Future<void> replacePassword(
    String newPassword, {
    String? oldPassword,
    String? recovery,
    AccountPasswordPrompt? requestAccountPassword,
  }) async {
    final context = _context;
    final generation = _generation;
    final previous = await _getEnvelope();
    final key = await _guard(() async {
      if (oldPassword != null)
        return crypto.unlockPassword(oldPassword, previous.$1, context);
      if (recovery != null)
        return crypto.unlockRecovery(recovery, previous.$2, context);
      return crypto.importKey(_open.vaultKey.extractBytes());
    });
    try {
      final candidate = await crypto.passwordEnvelope(
        newPassword,
        key,
        context,
        previous.$1.revision + 1,
      );
      _active(generation);
      final proof = await _guard(() => _fresh('password', requestAccountPassword));
      _active(generation);
      VaultException? uncertainty;
      try {
        final result = await _guard(
          () => api.json('PUT', 'vault/password', {
            'expectedRevision': previous.$1.revision,
            'password': candidate.toJson(),
            'proof': proof,
          }),
        );
        final confirmed = PasswordEnvelope.fromJson(result['password'] as Json);
        if (_sameEnvelope(confirmed, candidate)) return;
      } on VaultException catch (error) {
        if (![
          'network',
          'service_unavailable',
          'revision_conflict',
          'fresh_passkey_required',
        ].contains(error.code))
          rethrow;
        uncertainty = error;
      }
      final (latest, _) = await _getEnvelope();
      if (_sameEnvelope(latest, candidate)) return;
      if (latest.revision != previous.$1.revision) {
        throw const VaultException(
          'Another device changed the vault passphrase. Use the latest passphrase or your recovery key.',
          code: 'revision_conflict',
        );
      }
      throw VaultException(
        'The vault service did not confirm the change. Verify your account and try again.',
        code: uncertainty?.code,
      );
    } finally {
      key.dispose();
    }
  }

  bool _sameEnvelope(PasswordEnvelope a, PasswordEnvelope b) =>
      jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  @override
  Future<void> addPasskey({AccountPasswordPrompt? requestAccountPassword}) => _guard(() async {
    final proof = await _fresh('add-passkey', requestAccountPassword);
    await _passkey('credentials/add/start', 'credentials/add/finish', {
      'proof': proof,
    }, register: true);
  });

  @override
  Future<List<PasskeyInfo>> passkeys() => _guard(() async {
    final result = await api.json('GET', 'auth/credentials');
    return [
      for (final item in (result['items'] as List).cast<Json>())
        PasskeyInfo(
          item['id'] as String,
          DateTime.fromMillisecondsSinceEpoch(
            (item['createdAt'] as int) * 1000,
          ),
        ),
    ];
  });

  @override
  Future<void> removePasskey(String id) => _guard(() async {
    final proof = await _fresh('remove-passkey');
    await api.json('POST', 'auth/credentials/remove', {
      'proof': proof,
      'id': id,
    });
  });

  @override
  Future<void> signOut() async {
    if (_revoking) return;
    _revoking = true;
    try {
      if (api.token != null) {
        try {
          await api.json('POST', 'auth/signout', {});
        } on VaultException catch (error) {
          if (error.code != 'session_required') rethrow;
        }
      }
      final owner = _account;
      if (owner != null && _biometric) {
        await device.setCacheEnabled(owner, false);
        try {
          await device.setCachedKey(owner, null);
        } on Exception {
          // The preference remains off if Keychain rejects deletion.
        }
      }
      await _expireSession();
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'The device could not finish signing out. Try again.',
      );
    } finally {
      _revoking = false;
    }
  }

  Future<void> _expireSession() async {
    lock();
    api.token = null;
    _account = null;
    _biometric = false;
    _stage = VaultStage.signedOut;
    notifyListeners();
    await device.setSession(null);
  }

  @override
  void lock() {
    _generation++;
    _backgroundTimer?.cancel();
    _repository?.close();
    _repository = null;
    _resumedTransfersFor = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    _setupUnlock?.dispose();
    _setupUnlock = null;
    final resetSetup = _stage == VaultStage.setup && _pendingSetup != null;
    _pendingSetup = null;
    _documents = [];
    _loading = false;
    _syncError = null;
    _shareTimer?.cancel();
    unawaited(_clearTemporary());
    if (_stage == VaultStage.open) _stage = VaultStage.locked;
    if (resetSetup) {
      _stage = VaultStage.starting;
      unawaited(start());
    }
    notifyListeners();
  }

  Future<void> _clearTemporary() async {
    try {
      await device.releaseSelection();
      await device.clearShares();
    } on Exception {
      // Launch cleanup will retry app-private share storage.
    }
  }

  @override
  Future<void> refresh() async {
    final repo = _open;
    _loading = true;
    _syncError = null;
    notifyListeners();
    try {
      if (!_resumingTransfers && _resumedTransfersFor != repo) {
        _resumingTransfers = true;
        try {
          await _guard(repo.resume);
          _resumedTransfersFor = repo;
        } on VaultException catch (error) {
          if (_repository == repo) _syncError = error.message;
        } finally {
          _resumingTransfers = false;
        }
      }
      final result = await _guard(repo.load);
      if (_repository != repo) return;
      _documents = result;
    } on VaultException catch (error) {
      if (_repository == repo) _syncError = error.message;
      rethrow;
    } finally {
      if (_repository == repo) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<T> _guard<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on VaultException catch (error) {
      if (error.code == 'session_required') await _expireSession();
      rethrow;
    } on FormatException {
      throw const VaultException(
        'Kagaz found an invalid encrypted record or file.',
      );
    } on SodiumException {
      throw const VaultException(
        'Kagaz could not authenticate encrypted data.',
      );
    } on TypeError {
      throw const VaultException(
        'Kagaz found an invalid encrypted record or service response.',
      );
    } on Exception {
      throw const VaultException(
        'The vault operation could not be completed. Try again.',
      );
    }
  }

  void _replace(VaultDocument doc) {
    final index = _documents.indexWhere((item) => item.id == doc.id);
    if (index == -1) {
      _documents.add(doc);
    } else {
      _documents[index] = doc;
    }
    notifyListeners();
  }

  @override
  Future<void> save(VaultDocument document) => _guard(() async {
    final repo = _open;
    final saved = await repo.save(document);
    repo.checkOpen();
    _replace(saved);
  });

  @override
  Future<void> deleteDocument(String id) => _guard(() async {
    final repo = _open;
    final doc = _documents.where((doc) => doc.id == id).firstOrNull;
    if (doc == null)
      throw const VaultException('This document is no longer available.');
    await repo.deleteDocument(doc);
    repo.checkOpen();
    _documents.removeWhere((doc) => doc.id == id);
    notifyListeners();
  });

  @override
  Future<SelectedAttachment?> pickFile() =>
      _guard(() => _platform(device.pick));

  @override
  Future<void> attach(
    String documentId,
    SelectedAttachment selection,
    String label,
    TransferControl control,
    void Function(TransferPhase) onPhase,
  ) => _guard(() async {
    final repo = _open;
    final added = await repo.attach(
      documentId,
      selection,
      label,
      control,
      onPhase,
    );
    repo.checkOpen();
    _replaceAttachments(
      documentId,
      (items) => [...items.where((item) => item.id != added.id), added],
    );
    try {
      await device.releaseSelection();
    } on Exception {
      // Lock and app disposal also release the picker handle.
    }
  });

  @override
  Future<void> rename(String documentId, Attachment attachment, String label) =>
      _guard(() async {
        final repo = _open;
        final updated = await repo.rename(documentId, attachment, label);
        repo.checkOpen();
        _replaceAttachments(
          documentId,
          (items) => [
            for (final item in items) item.id == attachment.id ? updated : item,
          ],
        );
      });

  @override
  Future<void> remove(String documentId, String attachmentId) =>
      _guard(() async {
        final repo = _open;
        await repo.remove(documentId, attachmentId);
        repo.checkOpen();
        _replaceAttachments(
          documentId,
          (items) => items.where((item) => item.id != attachmentId).toList(),
        );
      });

  void _replaceAttachments(
    String docId,
    List<Attachment> Function(List<Attachment>) update,
  ) {
    final doc = _documents.where((item) => item.id == docId).firstOrNull;
    if (doc == null) return;
    final updated = {for (final item in update(doc.attachments)) item.id: item};
    final ordered = [
      for (final id in doc.order)
        if (updated.remove(id) case final item?) item,
      ...(updated.values.toList()..sort((a, b) => a.id.compareTo(b.id))),
    ];
    _replace(
      VaultDocument(
        id: doc.id,
        title: doc.title,
        category: doc.category,
        style: doc.style,
        icon: doc.icon,
        fields: doc.fields,
        tags: doc.tags,
        notes: doc.notes,
        order: doc.order,
        revision: doc.revision,
        attachments: ordered,
      ),
    );
  }

  @override
  Future<File> preview(String documentId, Attachment attachment) =>
      _guard(() => _open.preview(documentId, attachment));

  @override
  Future<void> discardPreview(File file) async {
    await FileImage(file).evict();
    final repo = _repository;
    if (repo != null) await repo.discardPreview(file);
  }

  @override
  Future<void> export(File file, Attachment attachment, {Rect? origin}) =>
      _guard(() async {
        if (!_open.isPreview(file) || !await file.exists())
          throw const VaultException(
            'Open the attachment again before exporting.',
          );
        await _platform(() => device.share(file, attachment, origin));
        _shareTimer?.cancel();
        _shareTimer = Timer(
          const Duration(minutes: 5),
          () => unawaited(device.clearShares().catchError((Object _) {})),
        );
      });

  @override
  void dispose() {
    _backgroundTimer?.cancel();
    _shareTimer?.cancel();
    _repository?.close();
    _setupUnlock?.dispose();
    api.dispose();
    super.dispose();
  }
}
