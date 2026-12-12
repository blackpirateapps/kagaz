part of 'repository.dart';

const _thumbnailSize = 224;
const _maximumThumbnails = 256;
const _maximumThumbnailBytes = 512 * 1024;

Future<Directory> _thumbnailDirectory(
  DeviceServices device,
  String account,
) async {
  final storage = await device.storage();
  return Directory('${storage.path}/$account/thumbnails-v1');
}

Future<void> _clearThumbnailCache(DeviceServices device, String account) async {
  try {
    final directory = await _thumbnailDirectory(device, account);
    if (await directory.exists()) await directory.delete(recursive: true);
  } on Exception {
    // The remaining files require the account's vault key.
  }
}

extension VaultThumbnails on VaultRepository {
  Future<Uint8List?> thumbnail(
    Attachment attachment, {
    String? document,
    required bool Function() visible,
  }) {
    Future<Uint8List?> load() async {
      final id = attachment.id;
      bool current() =>
          !_closed &&
          visible() &&
          (document == null
              ? _inboxRows.containsKey(id)
              : _attachmentRows.containsKey('$document/$id'));
      if (!current()) return null;
      final aad = CryptoContext(
        account,
        document,
        id,
      ).aad('thumbnail-v1', [api.origin]);
      final directory = await _thumbnailDirectory(device, account);
      final file = _thumbnailFile(directory, document, id);
      final cached = await _readThumbnail(file, aad, current);
      if (cached != null || !current()) return cached;

      final source = document == null
          ? await _importSource(id)
          : _attachmentSource(document, id);
      Uint8List? original;
      Uint8List? rendered;
      try {
        if (!current()) return null;
        final download = await api.download(source.route);
        if (!current()) {
          await download.listen(null).cancel();
          return null;
        }
        original = await crypto.decryptFileBytes(
          download.timeout(const Duration(seconds: 25)),
          source.key,
          source.context,
          attachment,
          () {
            if (!current()) {
              throw const VaultException(
                'Thumbnail request ended.',
                code: 'cancelled',
              );
            }
          },
          fileAad: source.fileAad,
        );
        if (!current()) return null;
        rendered = await _renderThumbnail(original, attachment.kind);
        if (rendered == null || !current()) return null;
        if (rendered.length <= _maximumThumbnailBytes) {
          await _writeThumbnail(directory, file, rendered, aad, current);
        }
        if (!current()) return null;
        final bytes = rendered;
        rendered = null;
        return bytes;
      } finally {
        source.key.dispose();
        original?.fillRange(0, original.length, 0);
        rendered?.fillRange(0, rendered.length, 0);
      }
    }

    if (!attachment.kind.isImage && attachment.kind != FileKind.pdf) {
      return Future.value(null);
    }
    final request = _thumbnailWork.then((_) => load());
    _thumbnailWork = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return request;
  }

  File _thumbnailFile(Directory directory, String? doc, String id) {
    final name = encodeBytes(
      crypto.sodium.crypto.genericHash(
        message: CryptoContext(
          account,
          doc,
          id,
        ).aad('thumbnail-v1', [api.origin]),
        outLen: 32,
      ),
    );
    return File('${directory.path}/$name.enc');
  }

  Future<Uint8List?> _readThumbnail(
    File file,
    Uint8List aad,
    bool Function() current,
  ) async {
    try {
      final length = await file.length();
      if (length > 2 * _maximumThumbnailBytes) return null;
      final packed = await file.readAsString();
      if (!current()) return null;
      final bytes = crypto.open(vaultKey, packed, aad);
      try {
        file.setLastModifiedSync(DateTime.now());
      } on FileSystemException {
        // Last-used time is only needed for eviction.
      }
      return bytes;
    } on Exception {
      return null;
    }
  }

  Future<void> _writeThumbnail(
    Directory directory,
    File file,
    Uint8List png,
    Uint8List aad,
    bool Function() current,
  ) async {
    final partial = File('${file.path}.${crypto.id()}.tmp');
    try {
      await directory.create(recursive: true);
      if (!current()) return;
      final encrypted = crypto.seal(vaultKey, png, aad);
      await partial.writeAsString(encrypted, flush: true);
      if (!current()) return;
      partial.renameSync(file.path);
      await _trimThumbnails(directory);
    } on FileSystemException {
      // The visible thumbnail is still available if cache storage fails.
    } finally {
      try {
        await _delete(partial);
      } on FileSystemException {
        // Interrupted writes contain only ciphertext.
      }
    }
  }

  Future<void> _trimThumbnails(Directory directory) async {
    final files = <(File, DateTime)>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final time = (await entry.stat()).modified;
      if (entry.path.endsWith('.enc')) {
        files.add((entry, time));
      } else if (entry.path.endsWith('.tmp') &&
          DateTime.now().difference(time) > const Duration(hours: 1)) {
        await _delete(entry);
      }
    }
    if (files.length <= _maximumThumbnails) return;
    files.sort((a, b) => b.$2.compareTo(a.$2));
    for (final (file, _) in files.skip(_maximumThumbnails)) {
      await _delete(file);
    }
  }

  Future<void> _removeThumbnails(String? doc, Iterable<String> ids) async {
    try {
      final directory = await _thumbnailDirectory(device, account);
      for (final id in ids) {
        await _delete(_thumbnailFile(directory, doc, id));
      }
    } on Exception {
      // A deleted file's thumbnail can no longer be loaded from this account.
    }
  }
}

Future<Uint8List?> _renderThumbnail(Uint8List original, FileKind kind) async {
  final image = kind == FileKind.pdf
      ? await _renderPdfThumbnail(original)
      : await _decodeImageThumbnail(original);
  if (image == null) return null;
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}

Future<ui.Image?> _renderPdfThumbnail(Uint8List original) async {
  await pdfrxFlutterInitialize();
  final document = await PdfDocument.openData(
    original,
    passwordProvider: () async => null,
  );
  try {
    final page = document.pages.firstOrNull;
    if (page == null || page.width <= 0 || page.height <= 0) return null;
    final scale = _thumbnailSize / math.max(page.width, page.height);
    final width = math.max(1, (page.width * scale).round());
    final height = math.max(1, (page.height * scale).round());
    return await page.renderForDisplay(
      width: width,
      height: height,
      fullWidth: width.toDouble(),
      fullHeight: height.toDouble(),
    );
  } finally {
    await document.dispose();
  }
}

Future<ui.Image> _decodeImageThumbnail(Uint8List original) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(original);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(
      1.0,
      _thumbnailSize / math.max(descriptor.width, descriptor.height),
    );
    final codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}
