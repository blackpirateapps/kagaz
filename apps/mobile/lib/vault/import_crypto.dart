import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'crypto.dart';

class ImportContext {
  const ImportContext(this.account, this.id, this.keyId);
  final String account, id, keyId;

  Uint8List aad(String purpose) =>
      CryptoContext(account, null, id).aad(purpose, [keyId]);

  SecureKey openFileKey(VaultCrypto crypto, KeyPair pair, String envelope) {
    final plain = crypto.sodium.crypto.box.sealOpen(
      cipherText: decodeBytes(envelope),
      publicKey: pair.publicKey,
      secretKey: pair.secretKey,
    );
    try {
      final expected = crypto.sodium.crypto.genericHash(
        message: aad('import-file-key'),
        outLen: 32,
      );
      if (plain.length != 64 ||
          !Iterable<int>.generate(32).every((i) => plain[i] == expected[i])) {
        throw const FormatException('Import key context mismatch');
      }
      return crypto.importKey(Uint8List.sublistView(plain, 32, 64));
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }
}

Uint8List importKeyAad(String account, String id) =>
    CryptoContext(account).aad('import-key-pair', [id]);

KeyPair openImportPair(
  VaultCrypto crypto,
  SecureKey vault,
  String account,
  String id,
  String envelope,
) {
  final bytes = crypto.open(vault, envelope, importKeyAad(account, id));
  try {
    if (bytes.length != 64) throw const FormatException('Invalid import keys');
    return KeyPair(
      publicKey: Uint8List.fromList(bytes.take(32).toList()),
      secretKey: crypto.importKey(Uint8List.sublistView(bytes, 32)),
    );
  } finally {
    bytes.fillRange(0, bytes.length, 0);
  }
}
