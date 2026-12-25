import 'dart:io';

import 'package:mime/mime.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'crypto.dart';
import 'driver.dart';
import 'models.dart';

class DeviceServices {
  bool get locksOnInactivity => Platform.isAndroid;
  static bool get supportsDeviceUnlock => Platform.isAndroid || Platform.isIOS;
  static bool get supportsPasskeys => supportsDeviceUnlock;
  static bool get supportsShareSheet => !Platform.isLinux;

  static const _platform = MethodChannel('app.blackpirate.kagaz/device');
  static const _iosDeviceOnly = IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
  );
  final _storage = const FlutterSecureStorage(iOptions: _iosDeviceOnly);
  final _biometricStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions.biometric(
      enforceBiometrics: true,
      biometricType: AndroidBiometricType.strongBiometricOnly,
      requireBiometricsPerOperation: true,
      storageNamespace: 'kagaz.biometric',
      biometricPromptTitle: 'Unlock Vault',
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.passcode,
      accessControlFlags: [AccessControlFlag.biometryCurrentSet],
    ),
  );
  final _screenLockStorage = const FlutterSecureStorage(
    iOptions: IOSOptions(
      accountName: 'kagaz.screen-lock',
      accessibility: KeychainAccessibility.passcode,
      accessControlFlags: [AccessControlFlag.devicePasscode],
    ),
  );
  late final _preferences = SharedPreferencesAsync();
  late final _passkeys = PasskeyAuthenticator();

  /// Returns whether the system displays its own copy confirmation.
  static Future<bool> copyDocumentValue(String value) async {
    if (Platform.isAndroid) {
      return await _platform.invokeMethod<bool>('copyDocumentValue', value) ??
          false;
    }
    await Clipboard.setData(ClipboardData(text: value));
    return false;
  }

  Future<String?> session() => _storage.read(key: 'session-v1');
  Future<void> setSession(String? value) => value == null
      ? _storage.delete(key: 'session-v1')
      : _storage.write(key: 'session-v1', value: value);
  Future<String?> vaultState() => _storage.read(key: 'vault-state-v1');
  Future<void> setVaultState(String? value) => value == null
      ? _storage.delete(key: 'vault-state-v1')
      : _storage.write(key: 'vault-state-v1', value: value);
  Future<String?> appPinState(String scope) =>
      _storage.read(key: 'app-pin.$scope');
  Future<void> setAppPinState(String scope, String? value) => value == null
      ? _storage.delete(key: 'app-pin.$scope')
      : _storage.write(key: 'app-pin.$scope', value: value);
  Future<String?> cachedKey(String account) => supportsDeviceUnlock
      ? _biometricStorage.read(key: 'vault.$account')
      : Future.value();
  Future<void> setCachedKey(String account, String? value) async {
    if (!supportsDeviceUnlock) return;
    if (value == null) {
      await _biometricStorage.delete(key: 'vault.$account');
    } else {
      await _biometricStorage.write(key: 'vault.$account', value: value);
    }
  }

  Future<bool> biometricsAvailable() async {
    if (!supportsDeviceUnlock) return false;
    try {
      final enrolled = await LocalAuthentication().getAvailableBiometrics();
      return Platform.isIOS
          ? enrolled.isNotEmpty
          : enrolled.contains(BiometricType.strong);
    } on PlatformException {
      return false;
    }
  }

  Future<bool> cacheEnabled(String account) async =>
      supportsDeviceUnlock &&
      (await _preferences.getBool('biometric.$account') ?? false);
  Future<void> setCacheEnabled(String account, bool enabled) =>
      _preferences.setBool('biometric.$account', enabled);
  Future<bool> screenLockAvailable() async {
    try {
      if (Platform.isAndroid) {
        return await _platform.invokeMethod<bool>('screenLockAvailable') ?? false;
      }
      return Platform.isIOS && await LocalAuthentication().isDeviceSupported();
    } on PlatformException {
      return false;
    }
  }

  Future<bool> screenLockEnabled(String account) async =>
      (Platform.isAndroid || Platform.isIOS) &&
      (await _preferences.getBool('screenLock.$account') ?? false);

  Future<void> setScreenLockEnabled(String account, bool enabled) =>
      _preferences.setBool('screenLock.$account', enabled);

  Future<Uint8List?> screenLockKey(String account) async {
    if (!supportsDeviceUnlock) return null;
    if (Platform.isAndroid) {
      return _platform.invokeMethod<Uint8List>('readScreenLockKey', {'account': account});
    }
    final value = await _screenLockStorage.read(key: account);
    return value == null ? null : decodeBytes(value);
  }

  Future<void> setScreenLockKey(String account, Uint8List? key) async {
    if (!supportsDeviceUnlock) return;
    if (Platform.isAndroid) {
      await _platform.invokeMethod<void>(
        key == null ? 'deleteScreenLockKey' : 'writeScreenLockKey',
        {'account': account, 'key': ?key},
      );
    } else if (key == null) {
      await _screenLockStorage.delete(key: account);
    } else {
      await _screenLockStorage.write(key: account, value: encodeBytes(key));
    }
  }

  Future<bool> screenshotsAllowed() async =>
      Platform.isAndroid &&
      (await _platform.invokeMethod<bool>('screenshotsAllowed') ?? false);

  Future<void> setScreenshotsAllowed(bool allowed) =>
      _platform.invokeMethod<void>('setScreenshotsAllowed', allowed);

  Future<Appearance> appearance() async {
    final setting = await _preferences.getString('appearance');
    return Appearance.values.where((a) => a.name == setting).firstOrNull ??
        Appearance.system;
  }

  Future<void> setAppearance(Appearance setting) =>
      _preferences.setString('appearance', setting.name);

  Future<Json> usePasskey(Json options, {required bool register}) async {
    if (!supportsPasskeys) {
      throw const VaultException(
        'Passkeys require the Android or iOS app. Use an account with a username and password on Linux.',
      );
    }
    try {
      if (register) {
        final result = await _passkeys.register(
          RegisterRequestType.fromJson(options),
        );
        return result.toJson();
      }
      final result = await _passkeys.authenticate(
        AuthenticateRequestType.fromJson(options),
      );
      return result.toJson();
    } on PasskeyAuthCancelledException {
      throw const VaultException(
        'Passkey verification was cancelled. You can try again.',
      );
    } on DomainNotAssociatedException {
      throw const VaultException(
        'This app build is not associated with the vault’s passkey domain.',
      );
    } on MissingGoogleSignInException {
      throw const VaultException(
        'Sign in to an Android credential provider to use passkeys.',
      );
    } on NoCredentialsAvailableException {
      throw const VaultException(
        'No passkey is available. Try your backup passkey or another signed-in device.',
      );
    } on AuthenticatorException {
      throw const VaultException(
        'The passkey provider is unavailable. Check your screen lock and credential provider.',
      );
    } on PlatformException {
      throw const VaultException(
        'The device could not open its passkey provider. Try again.',
      );
    }
  }

  Future<Directory> storage() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/kagaz-ciphertext')
        .create(recursive: true);
  }

  Future<Directory> previews() async {
    final temp = Platform.isLinux
        ? await getApplicationCacheDirectory()
        : await getTemporaryDirectory();
    return Directory('${temp.path}/kagaz-previews').create(recursive: true);
  }

  Future<void> clearShares() async {
    if (Platform.isLinux) return;
    final temp = await getTemporaryDirectory();
    final directory = Directory('${temp.path}/share_plus');
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<List<SelectedAttachment>> pick() async {
    try {
      if (Platform.isAndroid) {
        final records = await _platform.invokeListMethod<Object?>('pick') ?? [];
        try {
          return [
            for (final record in records) await _inspectAndroid(record as Map),
          ];
        } catch (_) {
          for (final record in records) {
            await releaseSelection((record as Map)['id'] as String);
          }
          rethrow;
        }
      }
      final file = await openFile();
      if (file == null) return [];
      final length = _size(await file.length());
      final header = Uint8List.fromList(
        await file.openRead(0, length < 512 ? length : 512)
            .expand((chunk) => chunk).toList(),
      );
      return [
        await _inspect(file.name, file.mimeType, header, length, file.openRead),
      ];
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'The selected file could not be read. Choose it again from the file picker.',
      );
    }
  }

  Future<SelectedAttachment> _inspectAndroid(Map file) async {
    final length = _size(file['size'] as int);
    final token = file['id'] as String;
    final header = await _platform.invokeMethod<Uint8List>('header', token);
    if (header == null)
      throw const VaultException(
        'The selected file could not be read. Choose it again.',
      );
    return _inspect(
      file['name'] as String,
      file['mime'] as String?,
      header,
      length,
      () => _read(token),
      release: () => releaseSelection(token),
    );
  }

  static Future<SelectedAttachment> _inspect(
    String name,
    String? declaredMime,
    Uint8List header,
    int length,
    Stream<List<int>> Function() open, {
    Future<void> Function()? release,
  }) {
    final signature = FileKind.detect(header);
    final provided = declaredMime?.split(';').first.trim().toLowerCase();
    final inferred = lookupMimeType(name, headerBytes: header);
    final mime = signature?.mime ??
        (provided == null || provided == FileKind.other.mime ? inferred : provided) ??
        FileKind.other.mime;
    final kind = FileKind.fromMime(mime);
    if (kind.hasKnownSignature && signature != kind) {
      throw const VaultException('The file does not match its declared format.');
    }
    return SelectedAttachment.inspect(
      name,
      kind,
      length,
      open,
      mime: mime,
      release: release,
    );
  }

  static int _size(int value) {
    if (value <= 0 || value > VaultCrypto.maxPlaintext) {
      throw const VaultException(
        'Choose a non-empty file up to 25 MiB with a known size.',
      );
    }
    return value;
  }

  Stream<List<int>> _read(String token) async* {
    await _platform.invokeMethod<void>('beginRead', token);
    try {
      while (true) {
        final chunk = await _platform.invokeMethod<Uint8List>(
          'readChunk',
          token,
        );
        if (chunk == null || chunk.isEmpty) return;
        yield chunk;
      }
    } finally {
      await _platform.invokeMethod<void>('endRead', token);
    }
  }

  Future<void> releaseSelection([String? token]) async {
    if (Platform.isAndroid)
      await _platform.invokeMethod<void>('release', token);
  }

  Future<void> shareInvite(Uri link, Rect? origin) async {
    await SharePlus.instance.share(
      ShareParams(
        text: 'You’re invited to Kagaz. This link can be used once and expires in 24 hours.\n$link',
        sharePositionOrigin: origin ?? const Rect.fromLTWH(1, 1, 1, 1),
      ),
    );
  }

  Future<void> share(
    VaultPreview preview,
    Attachment attachment,
    Rect? origin,
    void Function() checkPreview,
  ) async {
    final filename = safeFilename(attachment.filename, attachment.kind);
    if (Platform.isLinux) {
      final destination = await getSaveLocation(suggestedName: filename);
      if (destination != null) {
        checkPreview();
        await File(destination.path).writeAsBytes(preview.bytes);
      }
      return;
    }
    final directory = await previews();
    final file = File('${directory.path}/${preview.id}.export.${attachment.kind.extension}');
    try {
      checkPreview();
      await file.writeAsBytes(preview.bytes);
      checkPreview();
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: attachment.mime)],
          sharePositionOrigin: origin ?? const Rect.fromLTWH(1, 1, 1, 1),
          fileNameOverrides: [filename],
        ),
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  }
}

String safeFilename(String filename, FileKind kind) {
  final cleaned = filename
      .replaceAll(RegExp(r'[\x00-\x1f\x7f/\\]'), '_')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..')
    return 'attachment.${kind.extension}';
  final length = cleaned.runes.length;
  if (length > 140)
    return '${String.fromCharCodes(cleaned.runes.take(130))}.${kind.extension}';
  return cleaned;
}
