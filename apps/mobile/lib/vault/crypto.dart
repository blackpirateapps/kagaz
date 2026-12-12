import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'models.dart';

String encodeBytes(List<int> bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');
Uint8List decodeBytes(String value) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value))
    throw const FormatException('Invalid encoding');
  final bytes = base64Url.decode(base64Url.normalize(value));
  if (encodeBytes(bytes) != value)
    throw const FormatException('Noncanonical encoding');
  return bytes;
}

class CryptoContext {
  const CryptoContext(this.vault, [this.document, this.attachment]);
  final String vault;
  final String? document, attachment;

  Uint8List aad(String purpose, [List<Object> parameters = const []]) =>
      Uint8List.fromList(
        utf8.encode(
          jsonEncode([
            'kagaz',
            1,
            purpose,
            vault,
            document,
            attachment,
            ...parameters,
          ]),
        ),
      );
}

typedef Json = Map<String, dynamic>;

class PasswordEnvelope {
  PasswordEnvelope({
    required this.revision,
    required this.salt,
    required this.wrapped,
    this.ops = 2,
    this.mem = 67108864,
  }) {
    if (revision < 1 ||
        revision > 2147483647 ||
        salt.length != 16 ||
        ops < 2 ||
        ops > 4 ||
        mem < 67108864 ||
        mem > 134217728 ||
        decodeBytes(wrapped).length != 72) {
      throw const FormatException('Invalid password envelope');
    }
  }

  final int revision, ops, mem;
  final Uint8List salt;
  final String wrapped;

  Json toJson() => {
    'version': 1,
    'revision': revision,
    'salt': encodeBytes(salt),
    'ops': ops,
    'mem': mem,
    'wrapped': wrapped,
  };

  factory PasswordEnvelope.fromJson(Json input) {
    if (input['version'] != 1)
      throw const FormatException('Unknown envelope version');
    return PasswordEnvelope(
      revision: input['revision'] as int,
      salt: decodeBytes(input['salt'] as String),
      wrapped: input['wrapped'] as String,
      ops: input['ops'] as int,
      mem: input['mem'] as int,
    );
  }
}

Future<Uint8List> _argon2(String password, Uint8List salt, int ops, int mem) =>
    Isolate.run(() async {
      final sodium = await SodiumSumoInit.init();
      final key = sodium.crypto.pwhash.callStr(
        outLen: 32,
        password: password,
        salt: salt,
        opsLimit: ops,
        memLimit: mem,
        alg: CryptoPwhashAlgorithm.argon2id13,
      );
      try {
        return key.extractBytes();
      } finally {
        key.dispose();
      }
    });

class VaultCrypto {
  VaultCrypto(this.sodium);
  final SodiumSumo sodium;

  static const maxPlaintext = 25 * 1024 * 1024;
  static const frameSize = 64 * 1024;
  static const magic = [0x4b, 0x47, 0x5a, 0x01];
  static const maxCiphertext =
      maxPlaintext + 28 + (maxPlaintext ~/ frameSize + 1) * 21;

  String id([int size = 16]) => encodeBytes(sodium.randombytes.buf(size));
  SecureKey key() => sodium.secureRandom(32);
  SecureKey importKey(Uint8List bytes) {
    try {
      if (bytes.length != 32) throw const FormatException('Invalid key size');
      return sodium.secureCopy(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  String seal(SecureKey key, Uint8List plain, Uint8List aad) {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final nonce = sodium.randombytes.buf(aead.nonceBytes);
    final encrypted = aead.encrypt(
      message: plain,
      nonce: nonce,
      key: key,
      additionalData: aad,
    );
    final packed = Uint8List(nonce.length + encrypted.length)
      ..setAll(0, nonce)
      ..setAll(nonce.length, encrypted);
    return encodeBytes(packed);
  }

  Uint8List open(SecureKey key, String packed, Uint8List aad) {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final bytes = decodeBytes(packed);
    if (bytes.length < aead.nonceBytes + aead.aBytes)
      throw const FormatException('Invalid ciphertext');
    return aead.decrypt(
      cipherText: Uint8List.sublistView(bytes, aead.nonceBytes),
      nonce: Uint8List.sublistView(bytes, 0, aead.nonceBytes),
      key: key,
      additionalData: aad,
    );
  }

  String wrap(SecureKey wrapping, SecureKey wrapped, Uint8List aad) =>
      wrapped.runUnlockedSync((bytes) => seal(wrapping, bytes, aad));

  SecureKey unwrap(SecureKey wrapping, String packed, Uint8List aad) =>
      importKey(open(wrapping, packed, aad));

  String sealJson(SecureKey key, Json value, Uint8List aad) {
    final bytes = utf8.encode(jsonEncode(value));
    try {
      return seal(key, bytes, aad);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Json openJson(SecureKey key, String packed, Uint8List aad) {
    final bytes = open(key, packed, aad);
    try {
      return jsonDecode(utf8.decode(bytes)) as Json;
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<SecureKey> _derive(
    String password,
    Uint8List salt,
    int ops,
    int mem,
  ) async {
    try {
      return importKey(await _argon2(password, salt, ops, mem));
    } catch (_) {
      throw const VaultException(
        'This device could not derive the vault key. Free some memory and try again.',
      );
    }
  }

  Future<PasswordEnvelope> passwordEnvelope(
    String password,
    SecureKey vaultKey,
    CryptoContext context,
    int revision,
  ) async {
    final salt = sodium.randombytes.buf(16);
    const ops = 2, mem = 67108864;
    final wrapping = await _derive(password, salt, ops, mem);
    try {
      final aad = context.aad('password-key', [
        revision,
        encodeBytes(salt),
        ops,
        mem,
      ]);
      final wrapped = wrap(wrapping, vaultKey, aad);
      final verify = unwrap(wrapping, wrapped, aad);
      try {
        final equal = verify.runUnlockedSync(
          (actual) => vaultKey.runUnlockedSync(
            (expected) => _sameBytes(actual, expected),
          ),
        );
        if (!equal)
          throw const VaultException(
            'The new password envelope could not be verified.',
          );
      } finally {
        verify.dispose();
      }
      return PasswordEnvelope(
        revision: revision,
        salt: salt,
        wrapped: wrapped,
        ops: ops,
        mem: mem,
      );
    } finally {
      wrapping.dispose();
    }
  }

  Future<SecureKey> unlockPassword(
    String password,
    PasswordEnvelope envelope,
    CryptoContext context,
  ) async {
    final key = await _derive(
      password,
      envelope.salt,
      envelope.ops,
      envelope.mem,
    );
    try {
      return unwrap(
        key,
        envelope.wrapped,
        context.aad('password-key', [
          envelope.revision,
          encodeBytes(envelope.salt),
          envelope.ops,
          envelope.mem,
        ]),
      );
    } on SodiumException {
      throw const VaultException(
        'The passphrase could not unlock this vault.',
        code: 'wrong_password',
      );
    } finally {
      key.dispose();
    }
  }

  String recoveryCode(SecureKey recovery) {
    final payload = recovery.runUnlockedSync(
      (bytes) => Uint8List.fromList(bytes),
    );
    final checked = Uint8List(35);
    try {
      checked.setRange(0, 32, payload);
      checked.setRange(32, 35, _recoveryChecksum(payload));
      final encoded = checked
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase();
      return 'KG1-${RegExp(r'.{5}').allMatches(encoded).map((item) => item[0]).join('-')}';
    } finally {
      payload.fillRange(0, payload.length, 0);
      checked.fillRange(0, checked.length, 0);
    }
  }

  Uint8List _recoveryChecksum(Uint8List payload) {
    final input = Uint8List.fromList([
      ...utf8.encode('kagaz-recovery-v1'),
      ...payload,
    ]);
    try {
      return sodium.crypto.genericHash(message: input).sublist(0, 3);
    } finally {
      input.fillRange(0, input.length, 0);
    }
  }

  SecureKey parseRecovery(String code) {
    final normalized = code.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^KG1[0-9A-F]{70}$').hasMatch(normalized)) {
      throw const VaultException(
        'Enter the complete recovery key beginning with KG1.',
      );
    }
    final bytes = Uint8List.fromList([
      for (var i = 3; i < normalized.length; i += 2)
        int.parse(normalized.substring(i, i + 2), radix: 16),
    ]);
    try {
      final key = Uint8List.sublistView(bytes, 0, 32);
      if (!_sameBytes(
        _recoveryChecksum(key),
        Uint8List.sublistView(bytes, 32),
      )) {
        throw const VaultException('Check the recovery key for a typo.');
      }
      return importKey(key);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  SecureKey unlockRecovery(
    String code,
    String envelope,
    CryptoContext context,
  ) {
    final recovery = parseRecovery(code);
    try {
      return unwrap(recovery, envelope, context.aad('recovery-key'));
    } on SodiumException {
      throw const VaultException(
        'This recovery key could not unlock this vault.',
      );
    } finally {
      recovery.dispose();
    }
  }

  Future<void> encryptFile(
    Stream<List<int>> source,
    File destination,
    SecureKey key,
    CryptoContext context,
    int expectedSize,
    TransferControl control,
  ) async {
    if (expectedSize < 1 || expectedSize > maxPlaintext) {
      throw const VaultException('Choose a non-empty file up to 25 MiB.');
    }
    final input = _StreamBytes(source);
    final stream = sodium.crypto.secretStream;
    final aad = context.aad('attachment-file');
    Stream<SecretStreamPlainMessage> plain() async* {
      var left = expectedSize;
      while (left > 0) {
        control.check();
        final length = left > frameSize ? frameSize : left;
        final bytes = (await input.read(length))!;
        try {
          yield SecretStreamPlainMessage(bytes, additionalData: aad);
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
        left -= length;
      }
      if (await input.read(1, allowEnd: true) != null) {
        throw const VaultException(
          'The file changed while it was being read. Choose it again.',
        );
      }
      yield SecretStreamPlainMessage(
        Uint8List(0),
        additionalData: aad,
        tag: SecretStreamMessageTag.finalPush,
      );
    }

    final output = await destination.open(mode: FileMode.writeOnly);
    try {
      await output.writeFrom(magic);
      var header = true;
      await for (final message in stream.pushEx(
        messageStream: plain(),
        key: key,
      )) {
        control.check();
        if (!header)
          await output.writeFrom(
            (ByteData(
              4,
            )..setUint32(0, message.message.length)).buffer.asUint8List(),
          );
        await output.writeFrom(message.message);
        header = false;
      }
    } finally {
      await input.close();
      await output.close();
    }
  }

  Future<void> decryptFile(
    Stream<List<int>> source,
    File staging,
    SecureKey key,
    CryptoContext context,
    Attachment attachment,
    void Function() checkOpen, {
    Uint8List? fileAad,
  }) async {
    final output = await staging.open(mode: FileMode.writeOnly);
    var complete = false;
    try {
      await _decryptFile(source, key, context, attachment, checkOpen, output.writeFrom, fileAad);
      complete = true;
    } finally {
      await output.close();
      if (!complete && await staging.exists()) await staging.delete();
    }
  }

  Future<Uint8List> decryptFileBytes(
    Stream<List<int>> source,
    SecureKey key,
    CryptoContext context,
    Attachment attachment,
    void Function() checkOpen, {
    Uint8List? fileAad,
  }) async {
    _checkAttachmentSize(attachment);
    final bytes = Uint8List(attachment.size);
    var offset = 0;
    var complete = false;
    try {
      await _decryptFile(source, key, context, attachment, checkOpen, (frame) {
        bytes.setRange(offset, offset + frame.length, frame);
        offset += frame.length;
      }, fileAad);
      complete = true;
      return bytes;
    } finally {
      if (!complete) bytes.fillRange(0, bytes.length, 0);
    }
  }

  void _checkAttachmentSize(Attachment attachment) {
    if (attachment.size < 1 || attachment.size > maxPlaintext) {
      throw const FormatException('Invalid file size');
    }
  }

  Future<void> _decryptFile(
    Stream<List<int>> source,
    SecureKey key,
    CryptoContext context,
    Attachment attachment,
    void Function() checkOpen,
    FutureOr<void> Function(Uint8List) write,
    Uint8List? fileAad,
  ) async {
    final input = _StreamBytes(source);
    final stream = sodium.crypto.secretStream;
    final aad = fileAad ?? context.aad('attachment-file');
    final head = BytesBuilder(copy: true);
    var seen = 0;
    var ended = false;
    Stream<SecretStreamCipherMessage> cipher() async* {
      if (!_sameBytes((await input.read(magic.length))!, magic))
        throw const FormatException('Unknown file container');
      yield SecretStreamCipherMessage((await input.read(stream.headerBytes))!);
      var remaining = attachment.size;
      while (true) {
        checkOpen();
        final lengthData = (await input.read(4))!;
        final length = ByteData.sublistView(lengthData).getUint32(0);
        final nextSize = remaining > frameSize ? frameSize : remaining;
        if (length != nextSize + stream.aBytes)
          throw const FormatException('Invalid frame length');
        final frame = (await input.read(length))!;
        yield SecretStreamCipherMessage(frame, additionalData: aad);
        if (nextSize == 0) return;
        remaining -= nextSize;
      }
    }

    try {
      _checkAttachmentSize(attachment);
      await for (final frame in stream.pullEx(
        cipherStream: cipher(),
        key: key,
      )) {
        checkOpen();
        if (ended) throw const FormatException('Frame follows final tag');
        if (frame.tag == SecretStreamMessageTag.finalPush) {
          if (frame.message.isNotEmpty || seen != attachment.size) {
            throw const FormatException('Invalid final frame');
          }
          ended = true;
        } else {
          if (frame.tag != SecretStreamMessageTag.message ||
              frame.message.isEmpty) {
            throw const FormatException('Unexpected frame tag');
          }
          final plain = frame.message;
          try {
            if (head.length < 8) head.add(plain.take(8 - head.length).toList());
            seen += plain.length;
            await write(plain);
          } finally {
            plain.fillRange(0, plain.length, 0);
          }
        }
      }
      if (!ended || await input.read(1, allowEnd: true) != null) {
        throw const FormatException('Missing final tag or trailing data');
      }
      if (attachment.kind.hasKnownSignature &&
          FileKind.detect(head.takeBytes()) != attachment.kind) {
        throw const FormatException('Attachment type disagrees with metadata');
      }
      checkOpen();
    } finally {
      await input.close();
    }
  }
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

class _StreamBytes {
  _StreamBytes(Stream<List<int>> stream) : _source = StreamIterator(stream);
  final StreamIterator<List<int>> _source;
  List<int> _chunk = const [];
  int _offset = 0;
  bool _done = false;

  Future<Uint8List?> read(int count, {bool allowEnd = false}) async {
    final result = Uint8List(count);
    var written = 0;
    while (written < count) {
      if (_offset == _chunk.length) {
        if (_done || !await _source.moveNext()) {
          _done = true;
          if (written == 0 && allowEnd) return null;
          throw const FormatException('Truncated file');
        }
        _chunk = _source.current;
        _offset = 0;
        continue;
      }
      final available = _chunk.length - _offset;
      final wanted = count - written;
      final amount = available < wanted ? available : wanted;
      result.setRange(written, written + amount, _chunk, _offset);
      written += amount;
      _offset += amount;
    }
    return result;
  }

  Future<void> close() => _source.cancel();
}
