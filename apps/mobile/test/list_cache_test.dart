import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/api.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/import_crypto.dart';
import 'package:kagaz/vault/mobile_driver.dart';
import 'package:kagaz/vault/models.dart';
import 'package:kagaz/vault/platform.dart';
import 'package:kagaz/vault/repository.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sodium/sodium_sumo.dart';

class _CacheApi extends VaultApi {
  _CacheApi(this.vault) : super('https://vault.test');

  final Json vault;
  final documents = <String, Json>{};
  final imports = <Json>[];
  final documentAttachments = <String, List<Json>>{};
  final downloads = <String, Uint8List>{};
  int downloadReads = 0;
  Json? importKey;
  int listReads = 0, inboxReads = 0, keyReads = 0, vaultReads = 0;
  bool offline = false;
  Future<void>? holdDocuments;

  void _checkOnline() {
    if (offline) throw const VaultException('Offline', code: 'network');
  }

  @override
  Stream<Json> pages(String route) async* {
    _checkOnline();
    if (route == 'documents') {
      listReads++;
      await holdDocuments;
      yield* Stream.fromIterable(documents.values);
    } else if (documentAttachments[route] case final attachments?) {
      yield* Stream.fromIterable(attachments);
    }
  }

  @override
  Future<Stream<List<int>>> download(String route) async {
    downloadReads++;
    _checkOnline();
    return Stream.value(downloads[route]!);
  }

  @override
  Future<Json> json(String method, String route, [Json? payload]) async {
    if (route == 'vault') vaultReads++;
    _checkOnline();
    if (route == 'vault') return vault;
    if (route.startsWith('imports?')) {
      inboxReads++;
      final index = int.parse(Uri.parse(route).queryParameters['after'] ?? '0');
      final next = index + 1;
      return {
        'items': imports.skip(index).take(1).toList(),
        'count': imports.length,
        'next': next < imports.length ? next.toString() : null,
      };
    }
    if (route.startsWith('imports/keys/')) {
      keyReads++;
      return {'key': importKey};
    }
    if (route.startsWith('imports/') && method == 'PATCH') {
      final index = imports.indexWhere(
        (row) => row['id'] == route.split('/').last,
      );
      final row = imports[index];
      return imports[index] = {
        ...row,
        'revision': (row['revision'] as int) + 1,
        'metadata': payload!['metadata'],
      };
    }
    if (route.startsWith('imports/') && method == 'DELETE') {
      imports.removeWhere((row) => row['id'] == route.split('/').last);
      return {'deleted': true};
    }
    if (route == 'auth/signout') return {'signedOut': true};
    if (route == 'documents' && method == 'POST') {
      return documents[payload!['id'] as String] = {...payload, 'revision': 1};
    }
    if (route.startsWith('documents/') && method == 'DELETE') {
      documents.remove(route.split('/').last);
      return {'deleted': true};
    }
    throw StateError('Unexpected route $method $route');
  }
}

class _CacheDevice extends DeviceServices {
  _CacheDevice(this.directory);
  final Directory directory;
  String? _session = 'fixture-session';
  String? _vaultState;
  final pinStates = <String, String>{};

  @override
  Future<String?> session() async => _session;
  @override
  Future<void> setSession(String? value) async => _session = value;
  @override
  Future<String?> vaultState() async => _vaultState;
  @override
  Future<void> setVaultState(String? value) async => _vaultState = value;
  @override
  Future<String?> appPinState(String scope) async => pinStates[scope];
  @override
  Future<void> setAppPinState(String scope, String? value) async {
    if (value == null) {
      pinStates.remove(scope);
    } else {
      pinStates[scope] = value;
    }
  }
  @override
  Future<Directory> storage() async => directory;
  @override
  Future<Directory> previews() =>
      Directory('${directory.path}/preview').create();
  @override
  Future<bool> cacheEnabled(String account) async => false;
  @override
  Future<bool> biometricsAvailable() async => false;
  @override
  Future<Appearance> appearance() async => Appearance.system;
  @override
  Future<void> clearShares() async {}
  @override
  Future<void> releaseSelection([String? token]) async {}
}

class _ScreenLockDevice extends _CacheDevice {
  _ScreenLockDevice(super.directory);
  @override
  bool get locksOnInactivity => true;
  bool enabled = false;
  bool dismissAuthentication = false;
  Uint8List? key;

  @override
  Future<bool> screenLockAvailable() async => true;
  @override
  Future<bool> screenLockEnabled(String account) async => enabled;
  @override
  Future<void> setScreenLockEnabled(String account, bool value) async {
    enabled = value;
  }
  @override
  Future<void> setScreenLockKey(String account, Uint8List? value) async {
    key = value == null ? null : Uint8List.fromList(value);
  }
  @override
  Future<Uint8List?> screenLockKey(String account) async {
    if (dismissAuthentication) throw const FormatException('Cancelled');
    return key == null ? null : Uint8List.fromList(key!);
  }
}

Future<void> _waitForLists(MobileVault driver) async {
  if (!driver.loading && !driver.inboxLoading) return;
  final done = Completer<void>();
  void listener() {
    if (!driver.loading && !driver.inboxLoading && !done.isCompleted) {
      done.complete();
    }
  }

  driver.addListener(listener);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    driver.removeListener(listener);
  }
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAcAAAAFAQMAAACzVGSbAAAAA1BMVEX/AAAZ4gk3AAAAC0lEQVQI12NggAEAAAoAAef42voAAAAASUVORK5CYII=',
);

Uint8List _pdfFixture() {
  const content = '0 0 1 rg 12 12 172 220 re f';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /Resources << >> /MediaBox [0 0 200 250] /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(buffer.length);
    buffer.write('${index + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = buffer.length;
  buffer.write('xref\n0 5\n0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write('trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return Uint8List.fromList(ascii.encode(buffer.toString()));
}

Future<Uint8List> _encryptFixture(
  VaultCrypto crypto, SecureKey key, Uint8List aad, [Uint8List? original]
) async {
  final bytes = BytesBuilder()..add(VaultCrypto.magic);
  final frames = Stream.fromIterable([
    SecretStreamPlainMessage(original ?? _png, additionalData: aad),
    SecretStreamPlainMessage(Uint8List(0), additionalData: aad, tag: SecretStreamMessageTag.finalPush),
  ]);
  var header = true;
  await for (final frame in crypto.sodium.crypto.secretStream.pushEx(messageStream: frames, key: key)) {
    if (!header) bytes.add((ByteData(4)..setUint32(0, frame.message.length)).buffer.asUint8List());
    bytes.add(frame.message);
    header = false;
  }
  return bytes.takeBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late VaultCrypto crypto;
  setUpAll(() async => crypto = VaultCrypto(await SodiumSumoInit.init()));

  test('App PIN unlocks offline and persists its attempt limit across restarts', () async {
    final directory = await Directory.systemTemp.createTemp('kagaz-app-pin');
    addTearDown(() => directory.delete(recursive: true));
    final device = _CacheDevice(directory);
    final account = crypto.id(32);
    final key = crypto.key();
    addTearDown(key.dispose);
    const passphrase = 'Synthetic App PIN passphrase';
    const pin = '482706';
    final envelope = await crypto.passwordEnvelope(
      passphrase, key, CryptoContext(account), 1,
    );
    final api = _CacheApi({
      'account': account,
      'initialized': true,
      'password': envelope.toJson(),
      'recovery': 'fixture-ciphertext',
      'revision': 1,
    });
    final vault = MobileVault(api, device, crypto);
    await vault.start();
    await vault.unlock(passphrase);
    await _waitForLists(vault);
    api.offline = true;
    await expectLater(vault.setAppPin(pin, passphrase: 'wrong'),
        throwsA(isA<VaultException>()));
    expect(device.pinStates, isEmpty);
    await vault.setAppPin(pin, passphrase: passphrase);
    expect(vault.appPinEnabled, isTrue);
    expect((jsonDecode(device.pinStates.values.single) as Json)['pin'], isNull);
    vault.dispose();

    final restarted = MobileVault(api, device, crypto);
    await restarted.start();
    expect(restarted.appPinEnabled, isTrue);
    await restarted.unlockAppPin(pin);
    await _waitForLists(restarted);
    expect(restarted.stage, VaultStage.open);
    expect(api.vaultReads, 1);
    restarted.lock();
    for (var attempt = 0; attempt < 4; attempt++) {
      await expectLater(restarted.unlockAppPin('105382'),
          throwsA(isA<VaultException>().having((e) => e.code, 'code', 'wrong_pin')));
    }
    restarted.dispose();

    final locked = MobileVault(api, device, crypto);
    addTearDown(locked.dispose);
    await locked.start();
    final pinLocked = isA<VaultException>()
        .having((e) => e.code, 'code', 'pin_locked');
    await expectLater(locked.unlockAppPin('105382'), throwsA(pinLocked));
    await expectLater(locked.unlockAppPin(pin), throwsA(pinLocked));
    expect(locked.stage, VaultStage.locked);
    await locked.unlock(passphrase);
    await _waitForLists(locked);
    await locked.setAppPin(null);
    expect(locked.appPinEnabled, isFalse);
    expect(device.pinStates, isEmpty);
    await locked.setAppPin('917624', passphrase: passphrase);
    api.offline = false;
    await locked.signOut();
    expect(device.pinStates, isEmpty);
  });

  test('device screen lock works without biometrics and clears on sign-out', () async {
    final directory = await Directory.systemTemp.createTemp('kagaz-screen-lock');
    addTearDown(() => directory.delete(recursive: true));
    final device = _ScreenLockDevice(directory);
    final account = crypto.id(32);
    final key = crypto.key();
    addTearDown(key.dispose);
    const passphrase = 'Synthetic screen lock passphrase';
    final password = await crypto.passwordEnvelope(passphrase, key, CryptoContext(account), 1);
    final api = _CacheApi({
      'account': account,
      'initialized': true,
      'password': password.toJson(),
      'recovery': 'fixture-ciphertext',
      'revision': 1,
    });
    final vault = MobileVault(api, device, crypto);
    await vault.start();
    expect(vault.biometricsAvailable, isFalse);
    expect(vault.screenLockAvailable, isTrue);
    expect(vault.screenLockEnabled, isFalse);
    await vault.unlock(passphrase);
    await _waitForLists(vault);
    vault.background();
    expect(vault.stage, VaultStage.open);
    vault.foreground();
    expect(vault.stage, VaultStage.open);
    await _waitForLists(vault);
    await vault.setScreenLock(true);
    expect(vault.screenLockEnabled, isTrue);
    vault.dispose();

    final restarted = MobileVault(api, device, crypto);
    addTearDown(restarted.dispose);
    await restarted.start();
    api.offline = true;
    device.dismissAuthentication = true;
    await expectLater(restarted.unlockScreenLock(), throwsA(isA<VaultException>()));
    expect(restarted.stage, VaultStage.locked);
    device.dismissAuthentication = false;
    await restarted.unlockScreenLock();
    expect(restarted.stage, VaultStage.open);
    expect(api.vaultReads, 1);
    await _waitForLists(restarted);
    api.offline = false;
    await restarted.signOut();
    expect(device.enabled, isFalse);
    expect(device.key, isNull);
  });

  test(
    'document metadata is cached across lock and offline cold start',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'kagaz-list-cache',
      );
      addTearDown(() => directory.delete(recursive: true));
      final device = _CacheDevice(directory);
      final account = crypto.id(32);
      final key = crypto.key();
      addTearDown(key.dispose);
      const passphrase = 'Synthetic vault passphrase';
      final password = await crypto.passwordEnvelope(
        passphrase,
        key,
        CryptoContext(account),
        1,
      );
      final server = {
        'account': account,
        'initialized': true,
        'password': password.toJson(),
        'recovery': 'fixture-ciphertext',
        'revision': 1,
      };

      final api = _CacheApi(server);
      final vault = MobileVault(api, device, crypto);
      await vault.start();
      expect(vault.stage, VaultStage.locked);
      await vault.unlock(passphrase);
      await _waitForLists(vault);
      expect(api.listReads, 1);
      await vault.save(
        const VaultDocument(
          id: '',
          title: 'Private fixture title',
          category: Category.other,
          style: RecordStyle.blank,
          fields: [VaultField('Exact field', 'Private fixture value')],
        ),
      );
      final id = vault.documents.single.id;
      final cache = File('${directory.path}/$account/list-cache/documents-v1');
      final packed = await cache.readAsString();
      expect(packed, isNot(contains('Private fixture')));
      expect(packed, isNot(contains(id)));
      final wrongKey = VaultRepository(
        api,
        crypto,
        device,
        account,
        crypto.key(),
      );
      expect(await wrongKey.restoreDocuments(), isNull);
      wrongKey.close();

      vault.lock();
      expect(vault.documents, isEmpty);
      await vault.unlock(passphrase);
      await _waitForLists(vault);
      expect(vault.documents.single.id, id);
      expect(api.listReads, 1);
      await vault.refresh();
      expect(api.listReads, 2);
      vault.dispose();

      final offlineApi = _CacheApi(server)..offline = true;
      final restarted = MobileVault(offlineApi, device, crypto);
      addTearDown(restarted.dispose);
      await restarted.start();
      expect(restarted.stage, VaultStage.locked);
      await expectLater(
        restarted.unlock('Wrong passphrase for fixture'),
        throwsA(isA<VaultException>()),
      );
      await restarted.unlock(passphrase);
      await _waitForLists(restarted);
      expect(
        restarted.documents.single.fields.single.value,
        'Private fixture value',
      );
      expect(offlineApi.listReads, 0);
      expect(offlineApi.vaultReads, 0);

      offlineApi.offline = false;
      offlineApi.documents.addAll(api.documents);
      await restarted.deleteDocument(id);
      restarted.lock();
      await restarted.unlock(passphrase);
      await _waitForLists(restarted);
      expect(restarted.documents, isEmpty);
      expect(offlineApi.listReads, 0);

      final aad = CryptoContext(account).aad('list-cache', [
        offlineApi.origin,
        'documents-v1',
      ]);
      final snapshot = crypto.openJson(key, await cache.readAsString(), aad);
      snapshot['syncedAt'] = 0;
      await cache.writeAsString(crypto.sealJson(key, snapshot, aad));
      // A stale, empty vault is still a usable snapshot while sync is pending.
      final blocked = Completer<void>();
      offlineApi.holdDocuments = blocked.future;
      final restored = Completer<void>();
      void onRestore() {
        if (restarted.stage == VaultStage.open &&
            !restarted.restoringLists &&
            !restored.isCompleted) {
          restored.complete();
        }
      }

      restarted.addListener(onRestore);
      try {
        restarted.lock();
        await restarted.unlock(passphrase);
        await restored.future.timeout(const Duration(seconds: 5));
        expect(restarted.loading, isTrue);
        expect(restarted.documents, isEmpty);
      } finally {
        restarted.removeListener(onRestore);
        blocked.complete();
      }
      await _waitForLists(restarted);
      expect(offlineApi.listReads, 1);
      await restarted.signOut();
      expect(await cache.exists(), isFalse);
    },
  );

  test('document previews and thumbnails share authenticated downloads for seven days', () async {
    final directory = await Directory.systemTemp.createTemp('kagaz-doc-thumbnail');
    addTearDown(() => directory.delete(recursive: true));
    final device = _CacheDevice(directory);
    final account = crypto.id(32);
    final api = _CacheApi({});
    final vaultKey = crypto.key();
    addTearDown(vaultKey.dispose);
    final repo = VaultRepository(api, crypto, device, account, vaultKey.copy());
    addTearDown(repo.close);
    final doc = await repo.save(const VaultDocument(
      id: '', title: 'Fixture', category: Category.other, style: RecordStyle.blank,
    ));
    Pdfrx.cacheDirectoryPath = directory.path;
    final docContext = CryptoContext(account, doc.id);
    final docKey = crypto.unwrap(vaultKey, api.documents[doc.id]!['wrappedKey'] as String, docContext.aad('document-key'));
    addTearDown(docKey.dispose);
    final route = 'documents/${doc.id}/attachments';
    final rows = api.documentAttachments[route] = [];
    for (final (kind, original) in [(FileKind.png, _png), (FileKind.pdf, _pdfFixture())]) {
      final fileId = crypto.id();
      final fileContext = CryptoContext(account, doc.id, fileId);
      final fileKey = crypto.key();
      addTearDown(fileKey.dispose);
      rows.add({
        'id': fileId,
        'revision': 1,
        'wrappedKey': crypto.wrap(docKey, fileKey, fileContext.aad('attachment-key')),
        'metadata': crypto.sealJson(docKey, {
          'label': 'Private fixture', 'filename': 'fixture.${kind.extension}', 'mime': kind.mime, 'size': original.length,
        }, fileContext.aad('attachment-metadata')),
      });
      api.downloads['$route/$fileId/download'] = await _encryptFixture(crypto, fileKey, fileContext.aad('attachment-file'), original);
    }
    final files = (await repo.load()).single.attachments;
    final originals = {FileKind.png: _png, FileKind.pdf: _pdfFixture()};
    expect(await repo.thumbnail(files.first, document: doc.id, visible: () => false), isNull);
    expect(api.downloadReads, 0);
    final previews = <FileKind, Uint8List>{};
    for (final file in files) {
      final (opened, preview) = await (
        repo.preview(doc.id, file),
        repo.thumbnail(file, document: doc.id, visible: () => true),
      ).wait;
      expect(opened.bytes, originals[file.kind]);
      repo.discardPreview(opened);
      expect(opened.bytes, everyElement(0));
      expect(preview, isNotNull, reason: 'Generate a thumbnail for ${file.kind}');
      previews[file.kind] = preview!;
    }
    expect(api.downloadReads, 2);
    final cached = (await Directory('${directory.path}/$account/attachments-v1')
        .list().toList()).whereType<File>().toList();
    expect(cached, hasLength(2));
    for (final entry in cached) {
      expect(api.downloads.values.map(base64Encode),
          contains(base64Encode(await entry.readAsBytes())));
      await entry.setLastModified(DateTime.now().subtract(const Duration(days: 6)));
    }
    expect(await Directory('${directory.path}/preview').exists(), isFalse);
    final thumbnailDirectory = Directory('${directory.path}/$account/thumbnails-v1');
    final saved = (await thumbnailDirectory.list().toList()).whereType<File>().toList();
    expect(saved, hasLength(2));
    for (final entry in saved) {
      final ciphertext = await entry.readAsString();
      for (final thumbnail in previews.values) {
        expect(ciphertext, isNot(contains(base64Encode(thumbnail))));
      }
    }

    api.offline = true;
    final restarted = VaultRepository(api, crypto, device, account, vaultKey.copy());
    addTearDown(restarted.close);
    final restored = (await restarted.restoreDocuments())!.single.attachments;
    for (final file in restored) {
      expect(await restarted.thumbnail(file, document: doc.id, visible: () => true), previews[file.kind]);
      expect((await restarted.preview(doc.id, file)).bytes, originals[file.kind]);
    }
    expect(api.downloadReads, 2);
    for (final entry in saved) {
      await entry.writeAsString('tampered');
    }
    expect(await restarted.thumbnail(restored.first, document: doc.id, visible: () => true), previews[restored.first.kind]);
    expect(api.downloadReads, 2);
    for (final entry in cached) {
      await entry.writeAsBytes([1, 2, 3]);
    }
    await expectLater(restarted.preview(doc.id, restored.first), throwsA(isA<VaultException>()));
    api.offline = false;
    final fresh = await restarted.preview(doc.id, restored.first);
    expect(fresh.bytes, originals[restored.first.kind]);
    for (final entry in cached) {
      await entry.setLastModified(DateTime.now().subtract(const Duration(days: 8)));
    }
    await restarted.pruneAttachments();
    expect(await cached.first.exists(), isFalse);
    expect(await cached.last.exists(), isFalse);
    api.offline = true;
    await expectLater(
      restarted.preview(doc.id, restored.first),
      throwsA(isA<VaultException>()),
    );
    restarted.close();
    expect(fresh.bytes, everyElement(0));
  });

  test('Inbox restores multiple pages and import keys offline, with edits retained', () async {
    final directory = await Directory.systemTemp.createTemp(
      'kagaz-inbox-cache',
    );
    addTearDown(() => directory.delete(recursive: true));
    final device = _CacheDevice(directory);
    final account = crypto.id(32);
    final key = crypto.key();
    addTearDown(key.dispose);
    const passphrase = 'Synthetic Inbox passphrase';
    final password = await crypto.passwordEnvelope(
      passphrase,
      key,
      CryptoContext(account),
      1,
    );
    final server = {
      'account': account,
      'initialized': true,
      'password': password.toJson(),
      'recovery': 'fixture-ciphertext',
      'revision': 1,
    };
    final api = _CacheApi(server);
    final keyId = crypto.id();
    final box = crypto.sodium.crypto.box;
    final pair = box.keyPair();
    addTearDown(pair.dispose);
    final privatePair = Uint8List(64)..setAll(0, pair.publicKey);
    pair.secretKey.runUnlockedSync((bytes) => privatePair.setAll(32, bytes));
    api.importKey = {
      'id': keyId,
      'version': 1,
      'envelope': crypto.seal(key, privatePair, importKeyAad(account, keyId)),
    };
    privatePair.fillRange(0, privatePair.length, 0);

    for (final number in [1, 2]) {
      final id = crypto.id();
      final context = ImportContext(account, id, keyId);
      final fileKey = crypto.key();
      try {
        final payload = Uint8List(64)
          ..setAll(
            0,
            crypto.sodium.crypto.genericHash(
              message: context.aad('import-file-key'),
              outLen: 32,
            ),
          );
        fileKey.runUnlockedSync((bytes) => payload.setAll(32, bytes));
        api.imports.add({
          'id': id,
          'keyId': keyId,
          'version': 1,
          'revision': 1,
          'finalizedAt': 1000 - number,
          'sealedKey': encodeBytes(
            box.seal(message: payload, publicKey: pair.publicKey),
          ),
          'metadata': crypto.sealJson(fileKey, {
            'label': 'Private Inbox file $number',
            'filename': 'private-$number.png',
            'mime': FileKind.png.mime,
            'size': _png.length,
          }, context.aad('import-metadata')),
        });
        api.downloads['imports/$id/download'] =
            await _encryptFixture(crypto, fileKey, context.aad('import-file'));
        payload.fillRange(0, payload.length, 0);
      } finally {
        fileKey.dispose();
      }
    }

    final vault = MobileVault(api, device, crypto);
    await vault.start();
    await vault.unlock(passphrase);
    await _waitForLists(vault);
    expect(vault.inbox, hasLength(1));
    expect(vault.hasMoreImports, isTrue);
    await vault.refreshInbox(more: true);
    expect(vault.inbox, hasLength(2));
    expect(vault.hasMoreImports, isFalse);
    expect(api.inboxReads, 2);
    expect(api.keyReads, 1);
    await vault.refreshInbox();
    expect(vault.inbox, hasLength(2));
    expect(api.inboxReads, 4);

    final thumbnail = await vault.thumbnail(vault.inbox.last.attachment, visible: () => true);
    expect(thumbnail, isNotNull);
    await vault.renameInbox(vault.inbox.last, 'Renamed private file');
    await vault.deleteInbox(vault.inbox.first);
    final remaining = vault.inbox.single.id;
    vault.dispose();
    final cache = File('${directory.path}/$account/list-cache/inbox-v1');
    final packed = await cache.readAsString();
    expect(packed, isNot(contains(remaining)));
    expect(packed, isNot(contains('Renamed private file')));

    final offlineApi = _CacheApi(server)..offline = true;
    final restarted = MobileVault(offlineApi, device, crypto);
    addTearDown(restarted.dispose);
    await restarted.start();
    await restarted.unlock(passphrase);
    await _waitForLists(restarted);
    expect(restarted.inbox.single.id, remaining);
    expect(restarted.inbox.single.attachment.label, 'Renamed private file');
    expect(restarted.inboxCount, 1);
    expect(offlineApi.inboxReads, 0);
    expect(offlineApi.keyReads, 0);
    expect(await restarted.thumbnail(restarted.inbox.single.attachment, visible: () => true), thumbnail);
    expect((await restarted.previewInbox(restarted.inbox.single)).bytes, _png);
    expect(offlineApi.downloadReads, 0);
    final files = Directory('${directory.path}/$account/attachments-v1');
    offlineApi.offline = false;
    await restarted.signOut();
    expect(await files.exists(), isFalse);
  });
}
