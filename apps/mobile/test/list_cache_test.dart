import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/api.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/mobile_driver.dart';
import 'package:kagaz/vault/models.dart';
import 'package:kagaz/vault/platform.dart';
import 'package:kagaz/vault/repository.dart';
import 'package:sodium/sodium_sumo.dart';

class _CacheApi extends VaultApi {
  _CacheApi(this.vault) : super('https://vault.test');

  final Json vault;
  final documents = <String, Json>{};
  int listReads = 0;
  bool offline = false;

  void _checkOnline() {
    if (offline) throw const VaultException('Offline', code: 'network');
  }

  @override
  Stream<Json> pages(String route) async* {
    _checkOnline();
    if (route == 'documents') {
      listReads++;
      yield* Stream.fromIterable(documents.values);
    }
  }

  @override
  Future<Json> json(String method, String route, [Json? payload]) async {
    _checkOnline();
    if (route == 'vault') return vault;
    if (route.startsWith('imports?'))
      return {'items': [], 'count': 0, 'next': null};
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

  @override
  Future<String?> session() async => _session;
  @override
  Future<void> setSession(String? value) async => _session = value;
  @override
  Future<String?> vaultState() async => _vaultState;
  @override
  Future<void> setVaultState(String? value) async => _vaultState = value;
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
  Future<void> releaseSelection() async {}
}

Future<void> _waitForLists(MobileVault driver) async {
  if (!driver.loading && !driver.inboxLoading) return;
  final done = Completer<void>();
  void listener() {
    if (!driver.loading && !driver.inboxLoading && !done.isCompleted)
      done.complete();
  }

  driver.addListener(listener);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    driver.removeListener(listener);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late VaultCrypto crypto;
  setUpAll(() async => crypto = VaultCrypto(await SodiumSumoInit.init()));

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

      offlineApi.offline = false;
      offlineApi.documents.addAll(api.documents);
      await restarted.deleteDocument(id);
      restarted.lock();
      await restarted.unlock(passphrase);
      await _waitForLists(restarted);
      expect(restarted.documents, isEmpty);
      expect(offlineApi.listReads, 0);
      await restarted.signOut();
      expect(await cache.exists(), isFalse);
    },
  );
}
