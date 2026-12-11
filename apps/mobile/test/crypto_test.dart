import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/models.dart';
import 'package:sodium/sodium_sumo.dart';

void main() {
  late VaultCrypto crypto;
  const context = CryptoContext('vault-123', 'document-456', 'attachment-789');
  setUpAll(() async => crypto = VaultCrypto(await SodiumSumoInit.init()));

  test('canonical associated data and encrypted record identity', () {
    final key = crypto.key();
    addTearDown(key.dispose);
    final aad = context.aad('attachment-metadata');
    expect(
      utf8.decode(aad),
      '["kagaz",1,"attachment-metadata","vault-123","document-456","attachment-789"]',
    );
    final fixtureKey = crypto.importKey(
      Uint8List.fromList(List.generate(32, (index) => index)),
    );
    addTearDown(fixtureKey.dispose);
    // Independently generated with libsodium and nonce bytes 0 through 23.
    const fixture =
        'AAECAwQFBgcICQoLDA0ODxAREhMUFRYX5eBjHvK34YwJZmC8pDzcyC81UYiPo3PJAsWfRkt2O3Nd_r7RzQ_K4RQ';
    expect(crypto.openJson(fixtureKey, fixture, aad), {
      'label': 'Front dry-run',
    });
    final data = crypto.sealJson(key, {'label': 'Front scan'}, aad);
    expect(crypto.openJson(key, data, aad), {'label': 'Front scan'});
    expect(
      () => crypto.openJson(
        key,
        data,
        const CryptoContext(
          'vault-123',
          'document-456',
          'swapped',
        ).aad('attachment-metadata'),
      ),
      throwsA(isA<SodiumException>()),
    );
    final corrupt = decodeBytes(data);
    corrupt[corrupt.length - 1] ^= 1;
    expect(
      () => crypto.openJson(key, encodeBytes(corrupt), aad),
      throwsA(isA<SodiumException>()),
    );
  });

  test('password change and recovery rewrap the same vault key', () async {
    final vault = crypto.key(), recovery = crypto.key();
    addTearDown(vault.dispose);
    addTearDown(recovery.dispose);
    const context = CryptoContext('independent-vault');
    const old = '  old passphrase  ';
    const next = 'correct recovery new passphrase';
    final before = await crypto.passwordEnvelope(old, vault, context, 1);
    final after = await crypto.passwordEnvelope(next, vault, context, 2);
    final envelope = crypto.wrap(recovery, vault, context.aad('recovery-key'));
    final code = crypto.recoveryCode(recovery);
    final unlocked = await crypto.unlockPassword(next, after, context);
    addTearDown(unlocked.dispose);
    final recovered = crypto.unlockRecovery(code, envelope, context);
    addTearDown(recovered.dispose);
    expect(unlocked.extractBytes(), vault.extractBytes());
    expect(recovered.extractBytes(), vault.extractBytes());
    expect(crypto.recoveryCode(recovery), code);
    final wrongCode = code.replaceRange(
      code.length - 1,
      code.length,
      code.endsWith('A') ? 'B' : 'A',
    );
    expect(
      () => crypto.parseRecovery(wrongCode),
      throwsA(isA<VaultException>()),
    );
    await expectLater(
      crypto.unlockPassword(old, after, context),
      throwsA(isA<VaultException>()),
    );
    await expectLater(
      crypto.unlockPassword(old.trim(), before, context),
      throwsA(isA<VaultException>()),
    );
    expect(
      () => PasswordEnvelope.fromJson({...before.toJson(), 'mem': 10000000000}),
      throwsFormatException,
    );
    final changed = PasswordEnvelope.fromJson({
      ...before.toJson(),
      'revision': 2,
    });
    await expectLater(
      crypto.unlockPassword(old, changed, context),
      throwsA(isA<VaultException>()),
    );
  });

  test(
    'secretstream authenticates every frame and rejects incomplete files',
    () async {
      final dir = await Directory.systemTemp.createTemp('kagaz-crypto-');
      addTearDown(() => dir.delete(recursive: true));
      final key = crypto.key(), wrongKey = crypto.key();
      addTearDown(key.dispose);
      addTearDown(wrongKey.dispose);
      final input = Uint8List(VaultCrypto.frameSize + 109)
        ..setRange(0, 5, utf8.encode('%PDF-'));
      final file = File('${dir.path}/cipher');
      final staging = File('${dir.path}/preview.partial');
      final attachment = Attachment(
        id: 'attachment-789',
        label: 'Fixture',
        filename: 'fixture.pdf',
        kind: FileKind.pdf,
        size: input.length,
      );
      await crypto.encryptFile(
        Stream.value(input),
        file,
        key,
        context,
        input.length,
        TransferControl(),
      );
      final ciphertext = await file.readAsBytes();
      expect(ciphertext.sublist(0, 4), VaultCrypto.magic);
      await crypto.decryptFile(
        file.openRead(),
        staging,
        key,
        context,
        attachment,
        () {},
      );
      expect(await staging.readAsBytes(), input);
      await staging.delete();

      final tampered = Uint8List.fromList(ciphertext);
      tampered[40] ^= 1;
      final badLength = Uint8List.fromList(ciphertext)..[28] = 0xff;
      for (final bad in [
        tampered,
        ciphertext.sublist(0, ciphertext.length - 21),
        ciphertext.sublist(0, ciphertext.length - 1),
        Uint8List.fromList([...ciphertext, 0]),
        badLength,
      ]) {
        await expectLater(
          crypto.decryptFile(
            Stream.value(bad),
            staging,
            key,
            context,
            attachment,
            () {},
          ),
          throwsA(
            anyOf(
              isA<SodiumException>(),
              isA<FormatException>(),
              isA<StreamClosedEarlyException>(),
            ),
          ),
        );
        expect(await staging.exists(), false);
      }
      await expectLater(
        crypto.decryptFile(
          file.openRead(),
          staging,
          wrongKey,
          context,
          attachment,
          () {},
        ),
        throwsA(isA<SodiumException>()),
      );
      expect(await staging.exists(), false);
      await expectLater(
        crypto.decryptFile(
          file.openRead(),
          staging,
          key,
          const CryptoContext('wrong'),
          attachment,
          () {},
        ),
        throwsA(isA<SodiumException>()),
      );
      expect(await staging.exists(), false);
    },
  );
}
