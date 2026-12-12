part of 'repository.dart';

extension ImportRepository on VaultRepository {
  Future<({String id, Uint8List publicKey})> provisionImportKey({
    bool rotate = false,
  }) async {
    final response = await api.json('GET', 'imports/keys');
    checkOpen();
    var row = response['key'] as Json?;
    if (row == null || rotate) {
      final id = crypto.id();
      final pair = crypto.sodium.crypto.box.keyPair();
      final Uint8List bytes = Uint8List(64)..setRange(0, 32, pair.publicKey);
      final String envelope;
      try {
        pair.secretKey.runUnlockedSync(
          (secret) => bytes.setRange(32, 64, secret),
        );
        envelope = crypto.seal(vaultKey, bytes, importKeyAad(account, id));
      } finally {
        pair.dispose();
        bytes.fillRange(0, bytes.length, 0);
      }
      try {
        final saved = await _write('POST', 'imports/keys', {
          'id': id,
          'previous': row?['id'],
          'envelope': envelope,
        });
        row = saved['key'] as Json;
      } on VaultException catch (error) {
        if (error.code != 'revision_conflict' || rotate) rethrow;
        row = (await api.json('GET', 'imports/keys'))['key'] as Json;
      }
    }
    checkOpen();
    final id = row['id'] as String;
    final pair = _decodeImportPair(id, row);
    try {
      return (id: id, publicKey: pair.publicKey);
    } finally {
      pair.dispose();
    }
  }

  KeyPair _decodeImportPair(String id, Json row) {
    if (row['version'] != 1 || row['id'] != id) {
      throw const FormatException('Unknown import key format');
    }
    return openImportPair(
      crypto,
      vaultKey,
      account,
      id,
      row['envelope'] as String,
    );
  }

  Future<SecureKey> _fileImportKey(Json row) async {
    final context = _importContext(row);
    var keyRow = _importKeyRows[context.keyId];
    if (keyRow == null) {
      keyRow =
          (await api.json('GET', 'imports/keys/${context.keyId}'))['key']
              as Json?;
      checkOpen();
      if (keyRow == null)
        throw const VaultException('The key for this import is unavailable.');
      _importKeyRows[context.keyId] = keyRow;
    }
    final pair = _decodeImportPair(context.keyId, keyRow);
    try {
      return context.openFileKey(crypto, pair, row['sealedKey'] as String);
    } finally {
      pair.dispose();
    }
  }

  ImportContext _importContext(Json row) {
    if (row['version'] != 1)
      throw const FormatException('Unknown import format');
    return ImportContext(account, row['id'] as String, row['keyId'] as String);
  }

  Future<InboxPage> inboxPage([String? after]) async {
    final response = await api.json(
      'GET',
      'imports?limit=25${after == null ? '' : '&after=$after'}',
    );
    final rows = (response['items'] as List).cast<Json>();
    final files = <InboxFile>[];
    for (final row in rows) {
      files.add(await _decodeImport(row));
    }
    checkOpen();
    for (final row in rows) {
      _inboxRows[row['id'] as String] = row;
    }
    return (
      files: files,
      count: response['count'] as int,
      next: response['next'] as String?,
    );
  }

  Future<InboxFile> _decodeImport(Json row) async {
    final key = await _fileImportKey(row);
    try {
      checkOpen();
      final context = _importContext(row);
      final meta = crypto.openJson(
        key,
        row['metadata'] as String,
        context.aad('import-metadata'),
      );
      return InboxFile(
        _attachmentFromMetadata(context.id, row['revision'] as int, meta),
        DateTime.fromMillisecondsSinceEpoch((row['finalizedAt'] as int) * 1000),
      );
    } finally {
      key.dispose();
    }
  }

  Json _inboxRow(String id) =>
      _inboxRows[id] ??
      (throw const VaultException('Refresh the Inbox before trying again.'));

  Future<File> previewImport(InboxFile file) async {
    final row = _inboxRow(file.id);
    final context = _importContext(row);
    final key = await _fileImportKey(row);
    return _previewFile(
      'imports/${file.id}/download',
      file.attachment,
      key,
      CryptoContext(account),
      fileAad: context.aad('import-file'),
    );
  }

  Future<InboxFile> renameImport(InboxFile file, String label) async {
    final row = _inboxRow(file.id);
    final context = _importContext(row);
    final key = await _fileImportKey(row);
    final Json payload;
    try {
      checkOpen();
      final metadata = crypto.openJson(
        key,
        row['metadata'] as String,
        context.aad('import-metadata'),
      );
      metadata['label'] = label;
      payload = {
        'expectedRevision': file.attachment.revision,
        'metadata': crypto.sealJson(
          key,
          metadata,
          context.aad('import-metadata'),
        ),
      };
    } finally {
      key.dispose();
    }
    final updated = await _write('PATCH', 'imports/${file.id}', payload);
    final decoded = await _decodeImport(updated);
    checkOpen();
    _inboxRows[file.id] = updated;
    return decoded;
  }

  Future<void> deleteImport(InboxFile file) async {
    await _write('DELETE', 'imports/${file.id}', {
      'expectedRevision': file.attachment.revision,
    });
    _inboxRows.remove(file.id);
  }

  Future<VaultDocument> organizeImports(
    List<InboxFile> files,
    VaultDocument draft,
  ) async {
    checkOpen();
    if (_organizationActive)
      throw const VaultException('Organization is already in progress.');
    if (files.isEmpty || files.length > 25)
      throw const VaultException('Select between 1 and 25 files.');
    _organizationActive = true;
    try {
      final fingerprint = jsonEncode([
        draft.id,
        draft.revision,
        draft.content(),
        for (final file in files) [file.id, file.attachment.revision],
      ]);
      if (_organizing?.$1 != fingerprint) {
        _organizing = (fingerprint, await _prepareOrganization(files, draft));
      }
      checkOpen();
      final Json result;
      try {
        result = await _write('POST', 'imports/organize', _organizing!.$2);
      } on VaultException catch (error) {
        if (error.code != 'network' && error.code != 'service_unavailable')
          _organizing = null;
        rethrow;
      }
      checkOpen();
      final doc = result['documentId'] as String;
      // Keep the receipt for retry until the committed destination can be read.
      final record = await api.json('GET', 'documents/$doc');
      final attachments = await api
          .pages('documents/$doc/attachments')
          .toList();
      checkOpen();
      _organizing = null;
      _documentRows[doc] = record;
      for (final row in attachments) {
        _attachmentRows['$doc/${row['id']}'] = row;
      }
      for (final file in files) {
        _inboxRows.remove(file.id);
      }
      final decoded = _decodeDocument(record, attachments);
      await _cacheDocumentChange();
      return decoded;
    } finally {
      if (_closed) _organizing = null;
      _organizationActive = false;
    }
  }

  Future<Json> _prepareOrganization(
    List<InboxFile> files,
    VaultDocument draft,
  ) async {
    final creating = draft.id.isEmpty;
    final doc = creating ? crypto.id() : draft.id;
    final key = creating ? crypto.key() : _documentKey(doc);
    try {
      final context = CryptoContext(account, doc);
      final items = <Json>[];
      for (final file in files) {
        final row = _inboxRow(file.id);
        if (row['revision'] != file.attachment.revision) {
          throw const VaultException(
            'An Inbox file changed. Refresh your selection.',
            code: 'import_changed',
          );
        }
        final fileKey = await _fileImportKey(row);
        try {
          checkOpen();
          final destination = CryptoContext(account, doc, file.id);
          items.add({
            'id': file.id,
            'revision': file.attachment.revision,
            'metadata': crypto.sealJson(
              key,
              file.attachment.content(),
              destination.aad('attachment-metadata'),
            ),
            'wrappedKey': crypto.wrap(
              key,
              fileKey,
              destination.aad('attachment-key'),
            ),
          });
        } finally {
          fileKey.dispose();
        }
      }
      return {
        'id': crypto.id(),
        'documentId': doc,
        'expectedRevision': draft.revision,
        if (creating)
          'wrappedKey': crypto.wrap(vaultKey, key, context.aad('document-key')),
        'details': crypto.sealJson(key, {
          ...draft.content(),
          'order': {
            ...draft.order,
            ...draft.attachments.map((file) => file.id),
            ...files.map((file) => file.id),
          }.toList(),
        }, context.aad('document-details')),
        'items': items,
      };
    } finally {
      key.dispose();
    }
  }
}
