part of 'repository.dart';

extension AttachmentTransfer on VaultRepository {
  Future<List<VaultDocument>> transferAttachment(
    VaultDocument source,
    Attachment attachment,
    VaultDocument destination, {
    required bool copy,
    String? section,
  }) async {
    checkOpen();
    if (_attachmentTransferActive) {
      throw const VaultException('An attachment transfer is already in progress.');
    }
    if (section != null && !destination.attachmentSections.contains(section)) {
      throw const VaultException('That section is no longer available.');
    }
    _attachmentTransferActive = true;
    try {
      final sameDocument = source.id == destination.id;
      if (sameDocument && !copy) {
        if (_pendingAttachmentTransfer case final pending?) {
          throw EarlierAttachmentTransfer(await _finishAttachmentTransfer(pending));
        }
        if (source.attachmentSectionById[attachment.id] == section) return [];
        final assignments = Map.of(source.attachmentSectionById)
          ..remove(attachment.id);
        if (section != null) assignments[attachment.id] = section;
        return [
          await save(VaultDocument(
            id: source.id,
            title: source.title,
            category: source.category,
            style: source.style,
            icon: source.icon,
            fields: source.fields,
            tags: source.tags,
            notes: source.notes,
            attachments: source.attachments,
            order: source.order,
            attachmentSections: destination.attachmentSections,
            attachmentSectionById: assignments,
            revision: source.revision,
          )),
        ];
      }

      final fingerprint = jsonEncode([
        source.id, source.revision, attachment.id, attachment.revision,
        destination.id, destination.revision, destination.content(), copy, section,
      ]);
      var pending = _pendingAttachmentTransfer;
      if (pending != null && pending.$1 != fingerprint) {
        // Resolve an earlier request before staging another copy.
        final documents = await _finishAttachmentTransfer(pending);
        throw EarlierAttachmentTransfer(documents);
      }
      pending ??= await _stageAttachmentTransfer(
        fingerprint, source, attachment, destination, copy, section,
      );
      checkOpen();
      _pendingAttachmentTransfer = pending;
      return await _finishAttachmentTransfer(pending);
    } finally {
      _attachmentTransferActive = false;
    }
  }

  Future<(String, String, Json)> _stageAttachmentTransfer(
    String fingerprint,
    VaultDocument source,
    Attachment attachment,
    VaultDocument destination,
    bool copy,
    String? section,
  ) async {
    final creating = destination.id.isEmpty;
    final destinationId = creating ? crypto.id() : destination.id;
    final id = crypto.id();
    final context = CryptoContext(account, destinationId, id);
    final token = crypto.id();
    final collection = 'documents/${source.id}/attachments';
    final route = '$collection/$id';
    final control = TransferControl();
    _aborts[id] = control;
    VaultPreview? plaintext;
    File? ciphertext;
    try {
      final verified = await preview(source.id, attachment);
      plaintext = verified;
      final directory = await device.previews();
      checkOpen();
      final staged = File('${directory.path}/$id.partial');
      ciphertext = staged;
      final destinationKey = creating ? crypto.key() : _documentKey(destinationId);
      final fileKey = crypto.key();
      final Json reservation;
      final Json payload;
      try {
        final assignments = Map.of(destination.attachmentSectionById);
        if (section != null) assignments[id] = section;
        final destinationContext = CryptoContext(account, destinationId);
        final metadata = attachment.content();
        if (copy) metadata['uploadedAt'] = DateTime.now().millisecondsSinceEpoch;
        reservation = {
          'id': id,
          'idempotency': token,
          'metadata': crypto.sealJson(
            destinationKey, metadata, context.aad('attachment-metadata'),
          ),
          'wrappedKey': crypto.wrap(
            destinationKey, fileKey, context.aad('attachment-key'),
          ),
        };
        payload = {
          'idempotency': token,
          'sourceId': attachment.id,
          'sourceRevision': attachment.revision,
          'sourceDocumentRevision': source.revision,
          'documentId': destinationId,
          'expectedRevision': destination.revision,
          if (creating)
            'wrappedKey': crypto.wrap(
              vaultKey, destinationKey, destinationContext.aad('document-key'),
            ),
          'details': crypto.sealJson(destinationKey, {
            ...destination.content(),
            'order': {
              ...destination.order,
              ...destination.attachments.map((file) => file.id),
              id,
            }.toList(),
            'attachmentSectionById': assignments,
          }, destinationContext.aad('document-details')),
          if (!copy) 'sourceDetails': _detailsAfterMove(source, attachment.id),
        };
        await crypto.encryptFile(
          Stream.value(verified.bytes), staged, fileKey, context, attachment.size, control,
        );
      } finally {
        fileKey.dispose();
        destinationKey.dispose();
      }
      discardPreview(verified);
      plaintext = null;
      checkOpen();
      final bytes = await staged.length();
      await _write('POST', collection, {...reservation, 'bytes': bytes});
      checkOpen();
      await api.upload('$route/upload', staged, bytes, control);
      checkOpen();
      return (fingerprint, '$route/transfer', payload);
    } finally {
      _aborts.remove(id);
      if (plaintext != null) discardPreview(plaintext);
      if (ciphertext != null) await _delete(ciphertext);
    }
  }

  String _detailsAfterMove(VaultDocument source, String id) {
    final key = _documentKey(source.id);
    try {
      final assignments = Map.of(source.attachmentSectionById)..remove(id);
      return crypto.sealJson(key, {
        ...source.content(),
        'order': source.order.where((item) => item != id).toList(),
        'attachmentSectionById': assignments,
      }, CryptoContext(account, source.id).aad('document-details'));
    } finally {
      key.dispose();
    }
  }

  Future<List<VaultDocument>> _finishAttachmentTransfer(
    (String, String, Json) pending,
  ) async {
    final Json result;
    try {
      result = await _write('POST', pending.$2, pending.$3);
    } on VaultException catch (error) {
      if (error.code != 'network' && error.code != 'service_unavailable') {
        _pendingAttachmentTransfer = null;
      }
      rethrow;
    }
    checkOpen();
    _pendingAttachmentTransfer = null;
    final record = result['document'] as Json;
    final added = result['attachment'] as Json;
    final documentId = record['id'] as String;
    final attachmentId = added['id'] as String;
    _attachmentRows['$documentId/$attachmentId'] = added;
    final updated = [_applyTransferDocument(record)];
    Future<void>? thumbnailCleanup;
    if (result['source'] case final Json source) {
      final sourceId = source['id'] as String;
      final removedId = pending.$3['sourceId'] as String;
      _attachmentRows.remove('$sourceId/$removedId');
      updated.add(_applyTransferDocument(source));
      thumbnailCleanup = _removeCachedFiles(sourceId, [removedId]);
    }
    checkOpen();
    await _cacheDocumentChange();
    await thumbnailCleanup;
    return updated;
  }

  VaultDocument _applyTransferDocument(Json record) {
    final id = record['id'] as String;
    final current = _documentRows[id];
    final latest = current != null &&
            (current['revision'] as int) > (record['revision'] as int)
        ? current
        : record;
    _documentRows[id] = latest;
    final attachments = _attachmentRows.entries
        .where((item) => item.key.startsWith('$id/'))
        .map((item) => item.value)
        .toList()
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return _decodeDocument(latest, attachments);
  }
}

class EarlierAttachmentTransfer implements Exception {
  const EarlierAttachmentTransfer(this.documents);

  final List<VaultDocument> documents;
}
