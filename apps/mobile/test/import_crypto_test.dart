import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/import_crypto.dart';
import 'package:kagaz/vault/models.dart';
import 'package:sodium/sodium_sumo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late VaultCrypto crypto;
  late Json fixture;
  late ImportContext context;
  late Directory directory;

  setUpAll(() async {
    crypto = VaultCrypto(await SodiumSumoInit.init());
    // Emitted by ImportCipherTest using the production Kotlin encoder.
    fixture = jsonDecode(
      await File('test/fixtures/native_import_v1.json').readAsString(),
    ) as Json;
    context = ImportContext(
      fixture['account'] as String,
      fixture['id'] as String,
      fixture['keyId'] as String,
    );
    directory = await Directory.systemTemp.createTemp('kagaz-import-test-');
  });
  tearDownAll(() => directory.delete(recursive: true));

  KeyPair pair() => KeyPair(
    publicKey: decodeBytes(fixture['publicKey'] as String),
    secretKey: crypto.importKey(decodeBytes(fixture['privateKey'] as String)),
  );

  test('Kotlin encrypts without the vault key and unlocked Dart reads the same file after organization', () async {
    final importKeys = pair();
    addTearDown(importKeys.dispose);
    final fileKey = context.openFileKey(
      crypto,
      importKeys,
      fixture['sealedKey'] as String,
    );
    addTearDown(fileKey.dispose);
    final metadata = crypto.openJson(
      fileKey,
      fixture['metadata'] as String,
      context.aad('import-metadata'),
    );
    expect(metadata['filename'], 'fixture.pdf');
    expect(metadata['label'], 'Synthetic invoice');
    final file = Attachment(
      id: context.id,
      label: metadata['label'] as String,
      filename: metadata['filename'] as String,
      kind: FileKind.pdf,
      size: metadata['size'] as int,
    );
    final document = CryptoContext(context.account, crypto.id(), context.id);
    final documentKey = crypto.key();
    addTearDown(documentKey.dispose);
    final rewrapped = crypto.wrap(
      documentKey,
      fileKey,
      document.aad('attachment-key'),
    );
    final opened = crypto.unwrap(
      documentKey,
      rewrapped,
      document.aad('attachment-key'),
    );
    addTearDown(opened.dispose);
    final plain = File('${directory.path}/opened.pdf');
    final ciphertext = decodeBytes(fixture['ciphertext'] as String);
    expect(fixture['bytes'], ciphertext.length);
    await crypto.decryptFile(
      Stream.value(ciphertext),
      plain,
      opened,
      document,
      file,
      () {},
      fileAad: context.aad('import-file'),
    );
    expect(
      await plain.readAsString(),
      '%PDF-1.7\nKagaz interoperability fixture\n%%EOF',
    );

    for (final entry in {
      'wrong-context': (ciphertext, document.aad('attachment-file')),
      'truncated': (
        ciphertext.sublist(0, ciphertext.length - 1),
        context.aad('import-file'),
      ),
      'tampered': (
        Uint8List.fromList(ciphertext)..[38] ^= 1,
        context.aad('import-file'),
      ),
    }.entries) {
      final candidate = File('${directory.path}/${entry.key}.pdf');
      await expectLater(
        crypto.decryptFile(
          Stream.value(entry.value.$1),
          candidate,
          opened,
          document,
          file,
          () {},
          fileAad: entry.value.$2,
        ),
        throwsA(anyOf(isA<FormatException>(), isA<SodiumException>())),
      );
      expect(await candidate.exists(), isFalse);
    }
  });

  test('rejects substituted IDs, rotated public keys, and tampered envelopes and metadata', () {
    final keys = pair();
    final rotated = crypto.sodium.crypto.box.keyPair();
    addTearDown(keys.dispose);
    addTearDown(rotated.dispose);
    final sealed = fixture['sealedKey'] as String;
    for (final swapped in [
      ImportContext(crypto.id(), context.id, context.keyId),
      ImportContext(context.account, crypto.id(), context.keyId),
      ImportContext(context.account, context.id, crypto.id()),
    ]) {
      expect(
        () => swapped.openFileKey(crypto, keys, sealed),
        throwsFormatException,
      );
    }
    expect(
      () => context.openFileKey(crypto, rotated, sealed),
      throwsA(isA<SodiumException>()),
    );
    final altered = decodeBytes(sealed)..[55] ^= 1;
    expect(
      () => context.openFileKey(crypto, keys, encodeBytes(altered)),
      throwsA(isA<SodiumException>()),
    );
    final key = context.openFileKey(crypto, keys, sealed);
    addTearDown(key.dispose);
    final metadata = decodeBytes(fixture['metadata'] as String)..[24] ^= 1;
    expect(
      () => crypto.openJson(
        key,
        encodeBytes(metadata),
        context.aad('import-metadata'),
      ),
      throwsA(isA<SodiumException>()),
    );
  });

  test('vault recovery opens older import keys on a second device', () async {
    final keys = pair();
    final vault = crypto.key();
    final recovery = crypto.key();
    addTearDown(keys.dispose);
    addTearDown(vault.dispose);
    addTearDown(recovery.dispose);
    final bytes = Uint8List(64)..setRange(0, 32, keys.publicKey);
    keys.secretKey.runUnlockedSync((secret) => bytes.setRange(32, 64, secret));
    final envelope = crypto.seal(
      vault,
      bytes,
      importKeyAad(context.account, context.keyId),
    );
    final backup = crypto.wrap(
      recovery,
      vault,
      CryptoContext(context.account).aad('recovery-key'),
    );
    final recovered = crypto.unwrap(
      recovery,
      backup,
      CryptoContext(context.account).aad('recovery-key'),
    );
    addTearDown(recovered.dispose);
    final old = openImportPair(
      crypto,
      recovered,
      context.account,
      context.keyId,
      envelope,
    );
    addTearDown(old.dispose);
    expect(old.publicKey, keys.publicKey);
    context.openFileKey(crypto, old, fixture['sealedKey'] as String).dispose();
    expect(
      () => openImportPair(
        crypto,
        recovered,
        context.account,
        crypto.id(),
        envelope,
      ),
      throwsA(isA<SodiumException>()),
    );
  });
}
