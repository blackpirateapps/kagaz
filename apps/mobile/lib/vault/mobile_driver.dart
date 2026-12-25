import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import 'package:sodium/sodium_sumo.dart';

import 'api.dart';
import 'crypto.dart';
import 'driver.dart';
import 'models.dart';
import 'import_models.dart';
import 'inactivity_lock.dart';
import 'platform.dart';
import 'repository.dart';

class MobileVault extends VaultDriver {
  MobileVault(this.api, this.device, this.crypto) {
    if (supportsAutoImport) {
      _autoChannel.setMethodCallHandler((call) async {
        if (call.method == 'lock') lock();
        if (call.method == 'screenOff') _automaticLock();
      });
    }
  }
  final VaultApi api;
  final DeviceServices device;
  final VaultCrypto crypto;

  String? _account;
  PasswordEnvelope? _cachedPassword;
  Future<void>? _pinRequest;
  bool _appPinEnabled = false;
  Future<void>? _documentRequest;
  bool _forceDocumentSync = false;
  bool _restoringDocuments = false, _restoringInbox = false;
  int _documentChanges = 0;
  VaultRepository? _repository;
  (PasswordEnvelope, String)? _pendingSetup;
  ({String expected, String replacement})? _recoveryRotation;
  VaultStage _stage = VaultStage.starting;
  Appearance _appearance = Appearance.system;
  List<VaultDocument> _documents = [];
  String? _syncError;
  bool _loading = false,
      _biometric = false,
      _available = false,
      _background = false;
  bool _revoking = false, _resumingTransfers = false;
  bool _screenLockAvailable = false, _screenLockEnabled = false;
  bool _disposed = false;
  bool _screenshotsAllowed = false;
  VaultRepository? _resumedTransfersFor;
  int _generation = 0, _external = 0;
  Timer? _backgroundTimer, _shareTimer, _documentSyncTimer;
  static const _documentSyncInterval = Duration(minutes: 5);
  late final _inactivity = InactivityLock(_automaticLock);
  @override
  bool restoreScreenAfterLock = false;

  @override
  bool get restoringLists => _restoringDocuments || _restoringInbox;

  bool get _usesIdleLock => device.locksOnInactivity && _stage == VaultStage.open;

  void _automaticLock() {
    lock(restoreScreen: _stage == VaultStage.open || restoreScreenAfterLock);
  }

  @override
  void userActivity() {
    if (_usesIdleLock && !_background) _inactivity.activity();
  }

  static const _autoChannel = MethodChannel(
    'app.blackpirate.kagaz/auto-import',
  );
  AutoImportStatus _auto = const AutoImportStatus();
  String? _autoSnapshot;
  List<InboxFile> _inbox = [];
  int _inboxCount = 0;
  String? _inboxCursor, _inboxError;
  Future<void>? _inboxRequest;
  int _inboxChanges = 0;
  bool _inboxErrorOnMore = false, _inboxRefreshQueued = false;

  @override
  List<InboxFile> get inbox => List.unmodifiable(_inbox);
  @override
  int get inboxCount => _inboxCount;
  @override
  bool get inboxLoading => _inboxRequest != null;
  @override
  String? get inboxError => _inboxError;
  @override
  bool get hasMoreImports => _inboxCursor != null;
  @override
  bool get supportsAutoImport => Platform.isAndroid;
  @override
  AutoImportStatus get autoImport => _auto;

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
  @override
  bool get supportsDeviceUnlock => DeviceServices.supportsDeviceUnlock;
  @override
  bool get supportsPasskeys => DeviceServices.supportsPasskeys;
  @override
  bool get supportsShareSheet => DeviceServices.supportsShareSheet;
  @override
  bool get screenLockAvailable => _screenLockAvailable;
  @override
  bool get screenLockEnabled => _screenLockEnabled;
  @override
  bool get supportsAppPin => true;
  @override
  bool get appPinEnabled => _appPinEnabled;
  @override
  bool get supportsScreenshotSetting => Platform.isAndroid;
  @override
  bool get screenshotsAllowed => _screenshotsAllowed;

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
      if (_background && _external == 0 && !_usesIdleLock) lock();
    }
  }

  @override
  void foreground() {
    _inactivity.checkExpired();
    _background = false;
    _backgroundTimer?.cancel();
    if (_account != null && supportsAutoImport) {
      unawaited(_activateAutoImport());
    }
    if (_stage == VaultStage.open) {
      unawaited(refreshInbox());
      if (!_open.documentsCacheFresh) unawaited(_syncDocuments());
    }
    unawaited(_refreshScreenLockAvailability());
  }

  Future<void> _refreshScreenLockAvailability() async {
    final available = await device.screenLockAvailable();
    if (!_disposed && _screenLockAvailable != available) {
      _screenLockAvailable = available;
      notifyListeners();
    }
  }

  @override
  void background() {
    if (_background) return;
    _background = true;
    if (_usesIdleLock) return;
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
      _screenshotsAllowed = await device.screenshotsAllowed();
      final previews = await device.previews();
      await previews.delete(recursive: true);
      await device.clearShares();
      _available = await device.biometricsAvailable();
      _screenLockAvailable = await device.screenLockAvailable();
      final stored = await device.session();
      if (stored == null) {
        _stage = VaultStage.signedOut;
      } else {
        api.token = stored;
        if (!await _restoreAccount()) await _loadAccount();
      }
      _syncError = null;
    } on VaultException catch (error) {
      if (error.code == 'session_required') {
        await _expireSession();
      } else {
        _syncError = error.message;
      }
    } on Exception {
      _syncError = Platform.isLinux
          ? 'Kagaz could not open its protected storage. Check that the desktop keyring is running and unlocked, then retry.'
          : 'Kagaz could not open its protected device storage. Try again.';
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

  String _sessionBinding(String token) => encodeBytes(
    crypto.sodium.crypto.genericHash(message: utf8.encode(token)),
  );

  Future<bool> _restoreAccount() async {
    final token = api.token;
    if (token == null) return false;
    final String account;
    final PasswordEnvelope password;
    try {
      final stored = await device.vaultState();
      if (stored == null || api.token != token) return false;
      final data = jsonDecode(stored) as Json;
      if (data['origin'] != api.origin ||
          data['session'] != _sessionBinding(token)) {
        return false;
      }
      account = data['account'] as String;
      if (!RegExp(r'^[A-Za-z0-9_-]{22,128}$').hasMatch(account)) return false;
      password = PasswordEnvelope.fromJson(data['password'] as Json);
    } on Exception {
      return false;
    } on TypeError {
      return false;
    }
    _account = account;
    _cachedPassword = password;
    await _showAccount(initialized: true);
    return true;
  }

  Future<void> _rememberPassword(PasswordEnvelope envelope) async {
    final token = api.token;
    final account = _account;
    if (token == null || account == null) return;
    if ((_cachedPassword?.revision ?? 0) > envelope.revision) return;
    _cachedPassword = envelope;
    try {
      await device.setVaultState(
        jsonEncode({
          'origin': api.origin,
          'session': _sessionBinding(token),
          'account': account,
          'password': envelope.toJson(),
        }),
      );
    } on Exception {
      // The current session remains usable when protected storage is unavailable.
    }
  }

  Future<void> _loadAccount() async {
    final vault = await api.json('GET', 'vault');
    _account = vault['account'] as String;
    final initialized = vault['initialized'] == true;
    if (initialized && vault['password'] != null) {
      await _rememberPassword(
        PasswordEnvelope.fromJson(vault['password'] as Json),
      );
    }
    await _showAccount(initialized: initialized);
  }

  Future<void> _showAccount({required bool initialized}) async {
    _biometric = await device.cacheEnabled(_owner);
    _screenLockEnabled = await device.screenLockEnabled(_owner);
    if (initialized) {
      final scope = _pinScope;
      try {
        _appPinEnabled = scope != null && await device.appPinState(scope) != null;
      } on Exception {
        _appPinEnabled = false;
      }
    }
    _stage = initialized ? VaultStage.locked : VaultStage.setup;
    notifyListeners();
    if (supportsAutoImport) unawaited(_activateAutoImport());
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
    await _rememberPassword(pending.$1);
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
    final envelope = _localPassword;
    final key = await _guard(
      () => crypto.unlockPassword(password, envelope, CryptoContext(owner)),
    );
    try {
      _active(generation);
    } catch (_) {
      key.dispose();
      rethrow;
    }
    _unlock(owner, key);
  }

  PasswordEnvelope get _localPassword => _cachedPassword ??
      (throw const VaultException(
        'Sync your vault passphrase once to enable offline unlock.',
        code: 'passphrase_sync_needed',
      ));

  String? get _pinScope {
    final owner = _account;
    final token = api.token;
    if (owner == null || token == null) return null;
    return encodeBytes(crypto.sodium.crypto.genericHash(
      message: CryptoContext(owner).aad('app-pin-v1', [api.origin, _sessionBinding(token)]),
    ));
  }

  Future<void> _withPinOperation(Future<void> Function() operation) async {
    if (_pinRequest != null) {
      throw const VaultException('An App PIN operation is already in progress.');
    }
    final request = _guard(operation);
    _pinRequest = request;
    try {
      await request;
    } finally {
      _pinRequest = null;
    }
  }

  @override
  Future<void> setAppPin(String? pin, {String? passphrase}) =>
      _withPinOperation(() async {
        final repo = _open;
        final scope = _pinScope;
        if (scope == null) throw const VaultException('Sign in to set an App PIN.');
        String? state;
        if (pin != null) {
          if (!validAppPin(pin)) {
            throw const VaultException('Choose a PIN with 6 to 12 digits.');
          }
          if (passphrase == null || passphrase.isEmpty) {
            throw const VaultException('Enter your vault passphrase.');
          }
          final verified = await crypto.unlockPassword(
            passphrase, _localPassword, _context,
          );
          try {
            repo.checkOpen();
            final secret = crypto.id(32);
            final envelope = await crypto.passwordEnvelope(
              '$pin:$secret', verified, CryptoContext(_owner, scope, 'app-pin'), 1,
            );
            state = jsonEncode({
              'secret': secret,
              'envelope': envelope.toJson(),
              'attempts': 0,
            });
          } finally {
            verified.dispose();
          }
        }
        repo.checkOpen();
        await device.setAppPinState(scope, state);
        if (_pinScope != scope || _disposed) return;
        _appPinEnabled = pin != null;
        notifyListeners();
      });

  static const _maxPinAttempts = 5;
  static const _pinLocked = VaultException(
    'Too many incorrect PIN attempts. Unlock another way and set a new App PIN in Settings.',
    code: 'pin_locked',
  );

  @override
  Future<void> unlockAppPin(String pin) => _withPinOperation(() async {
    if (!validAppPin(pin)) {
      throw const VaultException('Enter your 6- to 12-digit App PIN.');
    }
    final scope = _pinScope;
    if (scope == null || !_appPinEnabled || _stage != VaultStage.locked) {
      throw const VaultException('App PIN unlock is unavailable.');
    }
    final owner = _owner;
    final generation = _generation;
    final stored = await device.appPinState(scope);
    _active(generation);
    if (stored == null) {
      _appPinEnabled = false;
      notifyListeners();
      throw const VaultException('Unlock another way and set up App PIN again.');
    }
    final data = jsonDecode(stored) as Json;
    final attempts = data['attempts'] as int;
    if (attempts < 0 || attempts >= _maxPinAttempts) throw _pinLocked;
    final secret = data['secret'] as String;
    final envelope = PasswordEnvelope.fromJson(data['envelope'] as Json);

    // Charge the attempt before verification so quitting cannot reset it.
    data['attempts'] = attempts + 1;
    await device.setAppPinState(scope, jsonEncode(data));
    _active(generation);
    SecureKey? key;
    try {
      key = await crypto.unlockPassword(
        '$pin:$secret', envelope, CryptoContext(owner, scope, 'app-pin'),
      );
      _active(generation);
      data['attempts'] = 0;
      await device.setAppPinState(scope, jsonEncode(data));
      _active(generation);
      _unlock(owner, key);
      key = null;
    } on VaultException catch (error) {
      if (error.code != 'wrong_password') rethrow;
      if (attempts + 1 >= _maxPinAttempts) throw _pinLocked;
      throw const VaultException('The App PIN is incorrect.', code: 'wrong_pin');
    } finally {
      key?.dispose();
    }
  });

  @override
  Future<void> unlockBiometric() async {
    final generation = _generation;
    final owner = _owner;
    try {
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

  @override
  Future<void> setScreenshotsAllowed(bool allowed) => _guard(() async {
    await device.setScreenshotsAllowed(allowed);
    _screenshotsAllowed = allowed;
    if (!_disposed) notifyListeners();
  });

  @override
  Future<void> unlockScreenLock() async {
    final generation = _generation;
    final owner = _owner;
    Uint8List? stored;
    try {
      if (!_screenLockEnabled) {
        throw const VaultException('Enable Device Screen Lock in Settings first.');
      }
      await _platform(() async {
        stored = await device.screenLockKey(owner);
      });
      _active(generation);
      final key = stored;
      if (key == null) {
        throw const VaultException('Unlock with your passphrase and set up Device Screen Lock again.');
      }
      _unlock(owner, crypto.importKey(key));
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException('Screen lock verification did not complete. Try again or use your vault passphrase.');
    } finally {
      stored?.fillRange(0, stored!.length, 0);
    }
  }

  @override
  Future<void> setScreenLock(bool enabled) async {
    final owner = _owner;
    final repo = _open;
    Uint8List? key;
    try {
      if (enabled) {
        _screenLockAvailable = await device.screenLockAvailable();
        if (!_screenLockAvailable) {
          throw const VaultException('Set a PIN, pattern, password, or passcode in your device settings first.');
        }
        repo.checkOpen();
        key = repo.vaultKey.extractBytes();
        await _platform(() => device.setScreenLockKey(owner, key));
        repo.checkOpen();
        await device.setScreenLockEnabled(owner, true);
        _screenLockEnabled = true;
      } else {
        await device.setScreenLockEnabled(owner, false);
        _screenLockEnabled = false;
        await device.setScreenLockKey(owner, null);
      }
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException('The device could not save the screen lock setting.');
    } finally {
      key?.fillRange(0, key.length, 0);
      if (!_disposed) notifyListeners();
    }
  }

  @override
  Future<void> syncPassphrase() async {
    await _getEnvelope();
  }

  Future<(PasswordEnvelope, String)> _getEnvelope() async => _guard(() async {
    final owner = _owner;
    final token = api.token;
    final data = await api.json('GET', 'vault');
    if (data['initialized'] != true ||
        data['account'] != owner ||
        _account != owner ||
        api.token != token) {
      throw const VaultException(
        'The account vault is not ready. Sign in again.',
      );
    }
    final envelope = PasswordEnvelope.fromJson(data['password'] as Json);
    if (envelope.revision != data['revision'])
      throw const FormatException('Envelope revision mismatch');
    if (_cachedPassword == null || !_sameEnvelope(_cachedPassword!, envelope)) {
      await _rememberPassword(envelope);
    }
    return (envelope, data['recovery'] as String);
  });

  void _unlock(String owner, SecureKey key) {
    _repository?.close();
    final repo = VaultRepository(api, crypto, device, owner, key);
    _repository = repo;
    _stage = VaultStage.open;
    userActivity();
    _documents = [];
    _syncError = null;
    _loading = true;
    _restoringDocuments = true;
    _restoringInbox = true;
    _documentSyncTimer?.cancel();
    _documentSyncTimer = Timer.periodic(_documentSyncInterval, (_) {
      if (!_background) unawaited(_syncDocuments());
    });
    notifyListeners();
    unawaited(_syncDocuments(restore: true));
    unawaited(_refreshInbox(restore: true));
    unawaited(repo.pruneAttachments());
    if (supportsAutoImport) unawaited(_activateAutoImport());
  }

  Future<void> _syncDocuments({bool restore = false}) async {
    try {
      if (_repository != null) await _refreshDocuments(restore: restore);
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
      final proof = await _guard(
        () => _fresh('password', requestAccountPassword),
      );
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
        if (_sameEnvelope(confirmed, candidate)) {
          _active(generation);
          await _rememberPassword(confirmed);
          return;
        }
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
  Future<String> prepareRecoveryRotation() => _guard(() async {
    final generation = _generation;
    final repo = _open;
    final (_, expected) = await _getEnvelope();
    _active(generation);
    repo.checkOpen();
    final key = crypto.key();
    try {
      final replacement = crypto.wrap(key, repo.vaultKey, _context.aad('recovery-key'));
      _recoveryRotation = (expected: expected, replacement: replacement);
      return crypto.recoveryCode(key);
    } finally {
      key.dispose();
    }
  });

  @override
  Future<void> confirmRecoveryRotation({
    AccountPasswordPrompt? requestAccountPassword,
  }) => _guard(() async {
    final generation = _generation;
    final repo = _open;
    final pending = _recoveryRotation;
    if (pending == null) {
      throw const VaultException('Generate a recovery key first.');
    }
    final proof = await _fresh('recovery', requestAccountPassword);
    _active(generation);
    if (_recoveryRotation != pending) {
      throw const VaultException('Generate a recovery key first.');
    }
    repo.checkOpen();
    try {
      final result = await api.json('PUT', 'vault/recovery', {
        'expectedRecovery': pending.expected,
        'recovery': pending.replacement,
        'proof': proof,
      });
      if (result['recovery'] != pending.replacement) {
        throw const VaultException('The vault service did not confirm the new recovery key.');
      }
    } on VaultException catch (error) {
      if (error.code == 'revision_conflict') {
        discardRecoveryRotation();
        throw const VaultException(
          'Another device changed the recovery key. Generate a new replacement.',
          code: 'revision_conflict',
        );
      }
      if (error.code != 'network' && error.code != 'service_unavailable') rethrow;
      final (_, latest) = await _getEnvelope();
      if (latest != pending.replacement) rethrow;
    }
    _active(generation);
    discardRecoveryRotation();
  });

  @override
  void discardRecoveryRotation() => _recoveryRotation = null;

  @override
  Future<Uri> createInvite({
    AccountPasswordPrompt? requestAccountPassword,
  }) => _guard(() async {
    final generation = _generation;
    final repo = _open;
    final proof = await _fresh('invite', requestAccountPassword);
    _active(generation);
    repo.checkOpen();
    final result = await api.json('POST', 'auth/invites', {'proof': proof});
    _active(generation);
    return Uri.parse(api.origin).replace(
      path: '/invite',
      fragment: result['code'] as String,
    );
  });

  @override
  Future<void> shareInvite(Uri link, {Rect? origin}) => _guard(() async {
    _open.checkOpen();
    await _platform(() => device.shareInvite(link, origin));
  });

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
      if (owner != null && supportsAutoImport) await _nativeImport('signOut');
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
    final owner = _account;
    final pinScope = _pinScope;
    lock(restartSetup: false);
    api.token = null;
    _account = null;
    _cachedPassword = null;
    _appPinEnabled = false;
    _biometric = false;
    final clearScreenLock = _screenLockEnabled;
    _screenLockEnabled = false;
    _stage = VaultStage.signedOut;
    notifyListeners();
    await device.setSession(null);
    try {
      await device.setVaultState(null);
    } on Exception {
      // The cleared session prevents reuse of the saved account state.
    }
    if (pinScope != null) {
      try {
        await _pinRequest?.then<void>((_) {}, onError: (Object _, StackTrace _) {});
        await device.setAppPinState(pinScope, null);
      } on Exception {
        // A new session uses a different protected storage entry.
      }
    }
    if (owner != null) {
      if (clearScreenLock) {
        try {
          await device.setScreenLockEnabled(owner, false);
          await device.setScreenLockKey(owner, null);
        } on Exception {
          // The local vault session has already been cleared.
        }
      }
      await Future.wait([
        VaultRepository.clearListCache(device, owner),
        VaultRepository.clearThumbnailCache(device, owner),
        VaultRepository.clearAttachmentCache(device, owner),
      ]);
    }
  }

  @override
  void lock({bool restartSetup = true, bool? restoreScreen}) {
    restoreScreenAfterLock = restoreScreen ?? _usesIdleLock;
    _inactivity.stop();
    _generation++;
    _documentSyncTimer?.cancel();
    _backgroundTimer?.cancel();
    _repository?.close();
    _repository = null;
    _resumedTransfersFor = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    _setupUnlock?.dispose();
    _setupUnlock = null;
    discardRecoveryRotation();
    final resetSetup = _stage == VaultStage.setup && _pendingSetup != null;
    _pendingSetup = null;
    _documents = [];
    _documentRequest = null;
    _restoringDocuments = false;
    _restoringInbox = false;
    _forceDocumentSync = false;
    _inbox = [];
    _inboxCount = 0;
    _inboxCursor = null;
    _inboxError = null;
    _inboxErrorOnMore = false;
    _inboxRefreshQueued = false;
    _inboxRequest = null;
    _auto = const AutoImportStatus();
    _autoSnapshot = null;
    _loading = false;
    _syncError = null;
    _shareTimer?.cancel();
    unawaited(_clearTemporary());
    if (_stage == VaultStage.open) _stage = VaultStage.locked;
    if (restartSetup && resetSetup) {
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
  Future<void> refresh() => _refreshDocuments();

  Future<void> _refreshDocuments({bool restore = false}) async {
    final repo = _open;
    if (!restore) _forceDocumentSync = true;
    await (_documentRequest ??= Future<void>.microtask(
      () => _readDocuments(repo, restore),
    ));
  }

  Future<void> _readDocuments(VaultRepository repo, bool restore) async {
    if (_repository != repo) return;
    final changes = _documentChanges;
    _loading = true;
    _syncError = null;
    notifyListeners();
    try {
      if (restore) {
        final cached = await repo.restoreDocuments();
        if (_repository != repo) return;
        if (cached != null && changes == _documentChanges) {
          _documents = cached;
          _restoringDocuments = false;
          notifyListeners();
        }
      }
      var resumed = false;
      if (!_resumingTransfers && _resumedTransfersFor != repo) {
        _resumingTransfers = true;
        try {
          resumed = await _guard(repo.resume);
          if (_repository == repo) _resumedTransfersFor = repo;
        } on VaultException catch (error) {
          if (_repository == repo) _syncError = error.message;
        } finally {
          _resumingTransfers = false;
        }
      }
      if (_repository != repo) return;
      if (!_forceDocumentSync && !resumed && repo.documentsCacheFresh) return;
      final result = await _guard(repo.load);
      if (_repository == repo && changes == _documentChanges)
        _documents = result;
    } on VaultException catch (error) {
      if (_repository == repo) _syncError = error.message;
      rethrow;
    } finally {
      if (_repository == repo) {
        _documentRequest = null;
        _restoringDocuments = false;
        _forceDocumentSync = false;
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<T> _guard<T>(Future<T> Function() operation) async {
    final token = api.token;
    try {
      return await operation();
    } on VaultException catch (error) {
      if (error.code == 'session_required' && api.token == token)
        await _expireSession();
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
    _documentChanges++;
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
    _documentChanges++;
    _documents.removeWhere((doc) => doc.id == id);
    notifyListeners();
  });

  @override
  Future<List<SelectedAttachment>> pickFiles() => _guard(() async {
    List<SelectedAttachment> selected = [];
    try {
      return await _platform(() async => selected = await device.pick());
    } catch (_) {
      for (final file in selected) {
        await file.release?.call();
      }
      rethrow;
    }
  });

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
  Future<void> transferAttachment(
    VaultDocument source,
    Attachment attachment,
    VaultDocument destination, {
    required bool copy,
    String? section,
  }) => _guard(() async {
    final repo = _open;
    final List<VaultDocument> updated;
    try {
      updated = await repo.transferAttachment(
        source, attachment, destination, copy: copy, section: section,
      );
    } on EarlierAttachmentTransfer catch (earlier) {
      repo.checkOpen();
      for (final document in earlier.documents) {
        _replace(document);
      }
      throw const VaultException(
        'The earlier transfer finished. Choose this destination again.',
      );
    }
    repo.checkOpen();
    for (final document in updated) {
      _replace(document);
    }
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
        attachmentSections: doc.attachmentSections,
        attachmentSectionById: {
          for (final file in ordered)
            if (doc.attachmentSectionById[file.id] case final section?)
              file.id: section,
        },
      ),
    );
  }

  @override
  Future<VaultPreview> preview(String documentId, Attachment attachment) =>
      _guard(() => _open.preview(documentId, attachment));

  @override
  Future<Uint8List?> thumbnail(
    Attachment attachment, {
    String? documentId,
    required bool Function() visible,
  }) => _guard(() =>
      _open.thumbnail(attachment, document: documentId, visible: visible));

  @override
  Future<void> discardPreview(VaultPreview preview) async {
    final eviction = MemoryImage(preview.bytes).evict();
    _repository?.discardPreview(preview);
    preview.clear();
    await eviction;
  }

  @override
  Future<void> export(VaultPreview preview, Attachment attachment, {Rect? origin}) =>
      _guard(() async {
        final repo = _open;
        void checkPreview() {
          if (!repo.isPreview(preview)) {
            throw const VaultException('Open the attachment again before exporting.');
          }
        }

        checkPreview();
        await _platform(() => device.share(
          preview, attachment, origin, checkPreview,
        ));
        if (!supportsShareSheet) return;
        _shareTimer?.cancel();
        _shareTimer = Timer(
          const Duration(minutes: 5),
          () => unawaited(device.clearShares().catchError((Object _) {})),
        );
      });

  @override
  void dispose() {
    _disposed = true;
    _inactivity.stop();
    _generation++;
    _backgroundTimer?.cancel();
    _documentSyncTimer?.cancel();
    _shareTimer?.cancel();
    _repository?.close();
    _setupUnlock?.dispose();
    api.dispose();
    super.dispose();
  }

  Future<T?> _nativeImport<T>(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await _autoChannel.invokeMethod<T>(method, {
        'account': _owner,
        ...args,
      });
    } on PlatformException catch (error) {
      throw VaultException(switch (error.code) {
        'permission' => 'Folder access is required. Choose an eligible local folder and grant Kagaz read access.',
        'duplicate' => 'This folder is already watched.',
        _ => 'Android could not complete this action. Try again.',
      }, code: error.code);
    }
  }

  Future<void> _activateAutoImport() async {
    try {
      await _nativeImport('account');
      if (_stage == VaultStage.open) await refreshAutoImport();
    } on VaultException {
      // Auto Import settings surface any platform failure on explicit refresh.
    }
  }

  @override
  Future<void> refreshAutoImport() async {
    if (!supportsAutoImport || _stage != VaultStage.open) return;
    final generation = _generation;
    final status = await _nativeImport<Map<Object?, Object?>>('status');
    if (status == null || generation != _generation) return;
    final encoding = jsonEncode(status);
    if (_autoSnapshot == encoding) return;
    final next = AutoImportStatus.fromMap(status);
    final changedUpload = next.lastUpload != _auto.lastUpload;
    _auto = next;
    _autoSnapshot = encoding;
    notifyListeners();
    if (changedUpload && next.lastUpload != null) {
      unawaited(_refreshInboxAfterUpload(next.lastUpload!));
    }
  }

  Future<void> _refreshInboxAfterUpload(DateTime upload) async {
    final repo = _repository;
    if (repo == null) return;
    await _inboxRequest;
    if (_repository == repo && repo.inboxNeedsRefreshAfter(upload)) {
      await refreshInbox();
    }
  }

  @override
  Future<void> autoImportAction(
    String command, [
    Map<String, Object?> args = const {},
  ]) => _guard(() async {
    final repo = _open;
    final syncing = command == 'sync' || command == 'importExisting';
    VaultException? missingImportApi;
    if (command == 'connect' ||
        command == 'rotate' ||
        (syncing && !_auto.credentialReady) ||
        (command == 'configure' &&
            args['key'] == 'enabled' &&
            args['value'] == true)) {
      try {
        await _provisionAutoImport(repo, rotate: command == 'rotate');
      } on VaultException catch (error) {
        if (!syncing) rethrow;
        if (error.code == 'import_unavailable') {
          missingImportApi = error;
        } else if (error.code != 'network') {
          rethrow;
        }
        // Keep local discovery available when the service cannot authorize uploads.
      }
    }
    repo.checkOpen();
    if (command == 'folder' || command == 'notifications') {
      await _platform(() => _nativeImport(command, args));
    } else if (command == 'connect' && !_auto.enabled) {
      await _nativeImport('sync');
    } else if (command != 'connect' && command != 'rotate') {
      await _nativeImport(command, args);
    }
    await refreshAutoImport();
    if (missingImportApi != null) throw missingImportApi;
  });

  Future<void> _provisionAutoImport(
    VaultRepository repo, {
    required bool rotate,
  }) async {
    try {
      final key = await repo.provisionImportKey(rotate: rotate);
      final id = await _nativeImport<String>('device');
      repo.checkOpen();
      final credential = await api.json('POST', 'imports/devices', {
        'id': id,
        'keyId': key.id,
      });
      repo.checkOpen();
      await _nativeImport('provision', {
        ...credential,
        'keyId': key.id,
        'publicKey': encodeBytes(key.publicKey),
        'origin': api.origin,
      });
    } on VaultException catch (error) {
      if (error.code == 'not_found') {
        throw const VaultException(
          'Auto Import uploads are unavailable on this vault server.',
          code: 'import_unavailable',
        );
      }
      rethrow;
    }
  }

  @override
  Future<List<({String id, DateTime expires})>> importDevices() =>
      _guard(() async {
        _open.checkOpen();
        final response = await api.json('GET', 'imports/devices');
        return [
          for (final row in (response['items'] as List).cast<Json>())
            (
              id: row['id'] as String,
              expires: DateTime.fromMillisecondsSinceEpoch(
                (row['expiresAt'] as int) * 1000,
              ),
            ),
        ];
      });

  @override
  Future<void> revokeImportDevice(String id) => _guard(() async {
    _open.checkOpen();
    await api.json('DELETE', 'imports/devices/$id', {});
  });

  @override
  Future<void> refreshInbox({bool more = false}) => _refreshInbox(more: more);

  @override
  Future<void> retryInbox() => refreshInbox(more: _inboxErrorOnMore);

  Future<void> _refreshInbox({bool more = false, bool restore = false}) {
    final repo = _repository;
    if (repo == null || (more && _inboxCursor == null)) return Future.value();
    if (_inboxRequest case final request?) {
      if (more || restore) return request;
      _inboxRefreshQueued = true;
      return request.then((_) async {
        if (_repository == repo) await _inboxRequest;
      });
    }
    final request = Future<void>.microtask(
      () => _readInbox(repo, more, restore),
    );
    _inboxRequest = request;
    notifyListeners();
    return request;
  }

  void _showInbox(InboxPage page, {bool more = false}) {
    final files = {
      if (more)
        for (final file in _inbox) file.id: file,
      for (final file in page.files) file.id: file,
    };
    _inbox = files.values.toList();
    _inboxCount = page.count;
    _inboxCursor = page.next;
  }

  Future<void> _readInbox(VaultRepository repo, bool more, bool restore) async {
    if (_repository != repo) return;
    final capturedChanges = _inboxChanges;
    try {
      if (restore) {
        final cached = await repo.restoreInbox();
        if (_repository != repo || _inboxChanges != capturedChanges) return;
        if (cached != null) {
          _showInbox(cached);
          _restoringInbox = false;
          notifyListeners();
          if (repo.inboxCacheFresh) return;
        }
      }
      final page = await _guard(
        () => repo.inboxPage(
          after: more ? _inboxCursor : null,
          minimum: more ? 0 : _inbox.length,
        ),
      );
      if (_repository != repo ||
          _inboxChanges != capturedChanges ||
          page == null) {
        return;
      }
      _showInbox(page, more: more);
      _inboxError = null;
      _inboxErrorOnMore = false;
    } on VaultException catch (error) {
      if (_repository == repo) {
        _inboxError = error.message;
        _inboxErrorOnMore = more;
      }
    } finally {
      if (_repository == repo) {
        if (restore) _restoringInbox = false;
        final refreshAgain =
            _inboxRefreshQueued || _inboxChanges != capturedChanges;
        _inboxRefreshQueued = false;
        _inboxRequest = null;
        if (refreshAgain) {
          unawaited(refreshInbox());
        } else {
          notifyListeners();
        }
      }
    }
  }

  @override
  Future<VaultPreview> previewInbox(InboxFile file) =>
      _guard(() => _open.previewImport(file));

  @override
  Future<void> renameInbox(InboxFile file, String label) => _guard(() async {
    final repo = _open;
    final renamed = await repo.renameImport(file, label);
    repo.checkOpen();
    _inboxChanges++;
    _inbox = [
      for (final item in _inbox)
        if (item.id == file.id) renamed else item,
    ];
    notifyListeners();
  });

  @override
  Future<void> deleteInbox(InboxFile file) => _guard(() async {
    final repo = _open;
    await repo.deleteImport(file);
    repo.checkOpen();
    _inboxChanges++;
    if (_inbox.any((item) => item.id == file.id))
      _inboxCount = (_inboxCount - 1).clamp(0, _inboxCount);
    _inbox.removeWhere((item) => item.id == file.id);
    notifyListeners();
  });

  @override
  Future<VaultDocument> organizeInbox(
    List<InboxFile> files,
    VaultDocument document,
  ) => _guard(() async {
    final repo = _open;
    final VaultDocument updated;
    try {
      updated = await repo.organizeImports(files, document);
    } on VaultException catch (error) {
      if (error.code == 'import_changed') unawaited(refreshInbox());
      rethrow;
    }
    repo.checkOpen();
    _inboxChanges++;
    _replace(updated);
    final organized = files.map((file) => file.id).toSet();
    final removed = _inbox.where((item) => organized.contains(item.id)).length;
    _inboxCount = (_inboxCount - removed).clamp(0, _inboxCount);
    _inbox.removeWhere((item) => organized.contains(item.id));
    notifyListeners();
    return updated;
  });
}
