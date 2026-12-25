part of 'repository.dart';

const _attachmentCacheLifetime = Duration(days: 7);

String _fileRoute(String? document, String id) => document == null
    ? 'imports/$id/download'
    : 'documents/$document/attachments/$id/download';

Future<Directory> _attachmentCacheDirectory(
  DeviceServices device,
  String account,
) async {
  final storage = await device.storage();
  return Directory('${storage.path}/$account/attachments-v1');
}

bool _expiredAttachment(DateTime written, Duration lifetime) {
  final age = DateTime.now().difference(written);
  return age.isNegative || age >= lifetime;
}

extension VaultAttachmentCache on VaultRepository {
  Future<void> pruneAttachments() async {
    try {
      final directory = await _attachmentCacheDirectory(device, account);
      if (!await directory.exists()) return;
      await for (final entry in directory.list(followLinks: false)) {
        if (_closed) return;
        if (entry is! File) continue;
        final modified = entry.statSync().modified;
        final lifetime = entry.path.endsWith('.tmp')
            ? const Duration(hours: 1)
            : _attachmentCacheLifetime;
        if (_expiredAttachment(modified, lifetime)) entry.deleteSync();
      }
    } on Exception {
      // A later open can retry pruning.
    }
  }

  Future<File> _attachmentCacheFile(String route) async {
    final directory = await _attachmentCacheDirectory(device, account);
    final name = encodeBytes(
      crypto.sodium.crypto.genericHash(
        message: CryptoContext(account)
            .aad('attachment-cache', [api.origin, route]),
      ),
    );
    return File('${directory.path}/$name.enc');
  }

  Future<Uint8List> _readAttachment(
    Attachment attachment,
    _FileSource source,
    void Function() check,
  ) {
    // A thumbnail and a preview can request the same download together.
    final route = source.route;
    final previous = _fileReads[route] ?? Future<void>.value();
    final read = previous.then(
      (_) => _loadAttachment(attachment, source, check),
    );
    final tail = read.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _fileReads[route] = tail;
    return read.whenComplete(() {
      if (identical(_fileReads[route], tail)) _fileReads.remove(route);
    });
  }

  Future<Uint8List> _loadAttachment(
    Attachment attachment,
    _FileSource source,
    void Function() check,
  ) async {
    Future<Uint8List> decrypt(Stream<List<int>> ciphertext) =>
        crypto.decryptFileBytes(
          ciphertext,
          source.key,
          source.context,
          attachment,
          check,
          fileAad: source.fileAad,
        );

    File? cache;
    try {
      cache = await _attachmentCacheFile(source.route);
      final stat = await cache.stat();
      check();
      if (stat.type == FileSystemEntityType.file) {
        if (!_expiredAttachment(stat.modified, _attachmentCacheLifetime) &&
            stat.size <= VaultCrypto.maxCiphertext) {
          return await decrypt(cache.openRead());
        }
        await _delete(cache);
      }
    } on Exception {
      check();
      if (cache != null) {
        try {
          await _delete(cache);
        } on FileSystemException {
          cache = null;
        }
      }
    }

    check();
    final response = await api.download(source.route);
    final encrypted = BytesBuilder(copy: false);
    var received = 0;
    final bytes = await decrypt(
      response.timeout(const Duration(seconds: 25)).map((chunk) {
        check();
        received += chunk.length;
        if (received > VaultCrypto.maxCiphertext) {
          throw const FormatException('Invalid ciphertext size');
        }
        if (cache != null) encrypted.add(chunk);
        return chunk;
      }),
    );
    try {
      check();
      if (cache != null)
        await _writeAttachment(cache, encrypted.takeBytes(), check);
      check();
      return bytes;
    } catch (_) {
      bytes.fillRange(0, bytes.length, 0);
      rethrow;
    }
  }

  Future<void> _writeAttachment(
    File cache,
    Uint8List ciphertext,
    void Function() check,
  ) async {
    final temporary = File('${cache.path}.${crypto.id()}.tmp');
    try {
      await cache.parent.create(recursive: true);
      check();
      await temporary.writeAsBytes(ciphertext, flush: true);
      check();
      temporary.renameSync(cache.path);
    } on FileSystemException {
      // The verified file remains available if storage is full.
    } finally {
      try {
        await _delete(temporary);
      } on FileSystemException {
        // Interrupted writes contain ciphertext.
      }
    }
  }

  Future<void> _removeCachedFiles(String? doc, Iterable<String> ids) async {
    await _removeThumbnails(doc, ids);
    for (final id in ids) {
      try {
        await _delete(await _attachmentCacheFile(_fileRoute(doc, id)));
      } on Exception {
        // The deleted file is no longer reachable from the vault.
      }
    }
  }
}
