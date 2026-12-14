import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';
import 'package:sodium/sodium_sumo.dart';

import 'api.dart';
import 'crypto.dart';
import 'driver.dart';
import 'models.dart';
import 'import_crypto.dart';
import 'import_models.dart';
import 'platform.dart';

part 'import_repository.dart';
part 'list_cache.dart';
part 'thumbnail_cache.dart';
part 'attachment_transfer.dart';

class VaultRepository {
  VaultRepository(
    this.api,
    this.crypto,
    this.device,
    this.account,
    this.vaultKey,
  );

  final VaultApi api;
  final VaultCrypto crypto;
  final DeviceServices device;
  final String account;
  final SecureKey vaultKey;
  final _documentRows = <String, Json>{};
  final _attachmentRows = <String, Json>{};
  DateTime? _documentsSyncedAt;
  int _documentChanges = 0;
  Future<void> _cacheWrites = Future.value();
  final _inFlight = <String, Future<Json>>{};
  final _aborts = <String, TransferControl>{};
  final _selections = Map<SelectedAttachment, _Pending>.identity();
  final _previews = <String, File>{};
  Future<void> _thumbnailWork = Future.value();
  (String, Json)? _create;
  final _inboxRows = <String, Json>{};
  DateTime? _inboxSyncedAt;
  int _cachedInboxCount = 0, _inboxChanges = 0;
  String? _cachedInboxCursor;
  final _importKeyRows = <String, Json>{};
  (String, Json)? _organizing;
  bool _organizationActive = false;
  bool _closed = false;
  bool _attachmentTransferActive = false;
  (String, String, Json)? _pendingAttachmentTransfer;

  void checkOpen() {
    if (_closed)
      throw const VaultException(
        'The vault locked. Unlock it and retry.',
        code: 'locked',
      );
  }

  void close() {
    _closed = true;
    vaultKey.dispose();
    _documentRows.clear();
    _attachmentRows.clear();
    _selections.clear();
    _create = null;
    _inboxRows.clear();
    _importKeyRows.clear();
    _organizing = null;
    _pendingAttachmentTransfer = null;
    for (final control in _aborts.values) {
      control.interrupt();
    }
    for (final file in _previews.values) {
      unawaited(_delete(file));
    }
    _previews.clear();
  }

  Future<List<VaultDocument>> load() async {
    checkOpen();
    final changes = _documentChanges;
    final documentRows = <String, Json>{};
    final attachmentRows = <String, Json>{};
    final docs = <VaultDocument>[];
    await for (final record in api.pages('documents')) {
      checkOpen();
      final id = record['id'] as String;
      final attachments = await api.pages('documents/$id/attachments').toList();
      checkOpen();
      docs.add(_decodeDocument(record, attachments));
      documentRows[id] = record;
      for (final attachment in attachments) {
        attachmentRows['$id/${attachment['id']}'] = attachment;
      }
    }
    checkOpen();
    if (changes != _documentChanges) {
      return _decodeDocuments(_documentRows, _attachmentRows);
    }
    _replaceDocumentRows(documentRows, attachmentRows);
    _documentsSyncedAt = DateTime.now();
    await _cacheDocuments();
    return docs;
  }

  void _replaceDocumentRows(
    Map<String, Json> documents,
    Map<String, Json> attachments,
  ) {
    _documentRows
      ..clear()
      ..addAll(documents);
    _attachmentRows
      ..clear()
      ..addAll(attachments);
  }

  List<VaultDocument> _decodeDocuments(
    Map<String, Json> documents,
    Map<String, Json> attachments,
  ) {
    final byDocument = <String, List<Json>>{};
    for (final entry in attachments.entries) {
      final id = entry.key.split('/').first;
      (byDocument[id] ??= []).add(entry.value);
    }
    for (final rows in byDocument.values) {
      rows.sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    }
    return [
      for (final entry in documents.entries)
        _decodeDocument(entry.value, byDocument[entry.key] ?? const []),
    ];
  }

  bool get documentsCacheFresh => _cacheFresh(_documentsSyncedAt);

  Future<List<VaultDocument>?> restoreDocuments() async {
    final cached = await _readCache('documents-v1');
    if (cached == null || _closed || _documentChanges != 0) return null;
    try {
      final documents = (cached['documents'] as Json).cast<String, Json>();
      final attachments = (cached['attachments'] as Json).cast<String, Json>();
      final syncedAt = DateTime.fromMillisecondsSinceEpoch(
        cached['syncedAt'] as int,
      );
      final decoded = _decodeDocuments(documents, attachments);
      _replaceDocumentRows(documents, attachments);
      _documentsSyncedAt = syncedAt;
      return decoded;
    } on Exception {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  Future<void> _cacheDocumentChange() {
    _documentChanges++;
    return _cacheDocuments();
  }

  Future<void> _cacheDocuments() async {
    if (_documentsSyncedAt case final syncedAt?) {
      await _writeCache('documents-v1', {
        'documents': Map.of(_documentRows),
        'attachments': Map.of(_attachmentRows),
        'syncedAt': syncedAt.millisecondsSinceEpoch,
      });
    }
  }

  static Future<void> clearListCache(DeviceServices device, String account) =>
      _clearListCache(device, account);

  static Future<void> clearThumbnailCache(DeviceServices device, String account) =>
      _clearThumbnailCache(device, account);

  VaultDocument _decodeDocument(Json row, List<Json> attachments) {
    final id = row['id'] as String;
    final context = CryptoContext(account, id);
    final key = crypto.unwrap(
      vaultKey,
      row['wrappedKey'] as String,
      context.aad('document-key'),
    );
    try {
      final details = crypto.openJson(
        key,
        row['details'] as String,
        context.aad('document-details'),
      );
      final order = (details['order'] as List).cast<String>();
      final sections = (details['attachmentSections'] as List?)?.whereType<String>().toSet() ?? <String>{};
      final assignments = details['attachmentSectionById'] as Map? ?? {};
      final decoded = <String, Attachment>{
        for (final attachment in attachments)
          attachment['id'] as String: _decodeAttachment(id, key, attachment),
      };
      final sorted = <Attachment>[
        for (final id in order)
          if (decoded.remove(id) case final attachment?) attachment,
        ...decoded.values,
      ];
      return VaultDocument(
        id: id,
        title: details['title'] as String,
        category: Category.values.byName(details['category'] as String),
        style: RecordStyle.values.byName(details['style'] as String),
        icon: DocumentIcon.values.firstWhere(
          (icon) => icon.name == details['icon'],
          orElse: () => DocumentIcon.automatic,
        ),
        fields: (details['fields'] as List)
            .cast<Json>()
            .map(VaultField.fromJson)
            .toList(),
        tags: (details['tags'] as List).cast<String>(),
        notes: details['notes'] as String,
        order: order,
        attachments: sorted,
        attachmentSections: sections.toList(),
        attachmentSectionById: {
          for (final file in sorted)
            if (assignments[file.id] case final String section)
              if (sections.contains(section)) file.id: section,
        },
        revision: row['revision'] as int,
      );
    } finally {
      key.dispose();
    }
  }

  Attachment _decodeAttachment(String doc, SecureKey key, Json row) {
    final id = row['id'] as String;
    final context = CryptoContext(account, doc, id);
    final metadata = crypto.openJson(
      key,
      row['metadata'] as String,
      context.aad('attachment-metadata'),
    );
    return _attachmentFromMetadata(id, row['revision'] as int, metadata);
  }

  Attachment _attachmentFromMetadata(String id, int revision, Json metadata) {
    final mime = metadata['mime'] as String;
    final kind = FileKind.fromMime(mime);
    final dimensions = switch ((kind.isImage, metadata['width'], metadata['height'])) {
      (true, final int width, final int height)
          when width > 0 && height > 0 =>
        (width: width, height: height),
      _ => null,
    };
    return Attachment(
      id: id,
      label: metadata['label'] as String,
      filename: metadata['filename'] as String,
      kind: kind,
      mime: mime,
      size: metadata['size'] as int,
      dimensions: dimensions,
      uploadedAt: switch (metadata['uploadedAt']) {
        final int millis when millis >= 0 && millis <= 8640000000000000 =>
          DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
        _ => null,
      },
      revision: revision,
    );
  }

  SecureKey _documentKey(String doc) {
    checkOpen();
    final row = _documentRows[doc];
    if (row == null)
      throw const VaultException('This document is no longer available.');
    return crypto.unwrap(
      vaultKey,
      row['wrappedKey'] as String,
      CryptoContext(account, doc).aad('document-key'),
    );
  }

  Future<VaultDocument> save(VaultDocument draft) async {
    checkOpen();
    if (draft.id.isEmpty) {
      final content = jsonEncode(draft.content());
      if (_create?.$1 != content) {
        final id = crypto.id();
        final context = CryptoContext(account, id);
        final key = crypto.key();
        try {
          _create = (
            content,
            {
              'id': id,
              'wrappedKey': crypto.wrap(
                vaultKey,
                key,
                context.aad('document-key'),
              ),
              'details': crypto.sealJson(
                key,
                draft.content(),
                context.aad('document-details'),
              ),
            },
          );
        } finally {
          key.dispose();
        }
      }
      final created = await _write('POST', 'documents', _create!.$2);
      _create = null;
      checkOpen();
      _documentRows[created['id'] as String] = created;
      final decoded = _decodeDocument(created, []);
      await _cacheDocumentChange();
      return decoded;
    }
    final key = _documentKey(draft.id);
    final Json payload;
    try {
      final aad = CryptoContext(account, draft.id).aad('document-details');
      payload = {
        'expectedRevision': draft.revision,
        'details': crypto.sealJson(key, draft.content(), aad),
      };
    } finally {
      key.dispose();
    }
    final updated = await _write('PATCH', 'documents/${draft.id}', payload);
    checkOpen();
    _documentRows[draft.id] = updated;
    final attachments =
        _attachmentRows.entries
            .where((item) => item.key.startsWith('${draft.id}/'))
            .map((item) => item.value)
            .toList()
          ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    final decoded = _decodeDocument(updated, attachments);
    await _cacheDocumentChange();
    return decoded;
  }

  Future<Json> _write(String method, String route, Json payload) async {
    try {
      return await api.json(method, route, payload);
    } on VaultException catch (error) {
      if (error.code != 'network' && error.code != 'service_unavailable')
        rethrow;
      checkOpen();
      return api.json(method, route, payload);
    }
  }

  Future<void> deleteDocument(VaultDocument doc) async {
    await _write('DELETE', 'documents/${doc.id}', {
      'expectedRevision': doc.revision,
    });
    checkOpen();
    _documentRows.remove(doc.id);
    _attachmentRows.removeWhere((id, _) => id.startsWith('${doc.id}/'));
    await _removeThumbnails(doc.id, doc.attachments.map((file) => file.id));
    await _cacheDocumentChange();
  }

  Future<Directory> _pendingDirectory() async {
    final directory = await device.storage();
    return Directory('${directory.path}/$account').create(recursive: true);
  }

  Future<Attachment> attach(
    String doc,
    SelectedAttachment selected,
    String label,
    TransferControl control,
    void Function(TransferPhase) phase,
  ) async {
    checkOpen();
    control.check();
    var pending = _selections[selected];
    if (pending == null) {
      phase(TransferPhase.encrypting);
      pending = await _stage(doc, selected, label, control);
      checkOpen();
      _selections[selected] = pending;
    }

    final transfer = pending;
    control.onCancel(() => _cancel(transfer));
    final row = await _send(transfer, control, phase);
    _selections.remove(selected);
    control.onCancel(null);
    checkOpen();
    final key = _documentKey(doc);
    try {
      final result = _decodeAttachment(doc, key, row);
      _attachmentRows['$doc/${result.id}'] = row;
      await _cacheDocumentChange();
      if (result.label != label) return await rename(doc, result, label);
      return result;
    } finally {
      key.dispose();
    }
  }

  Future<_Pending> _stage(
    String doc,
    SelectedAttachment selected,
    String label,
    TransferControl control,
  ) async {
    final directory = await _pendingDirectory();
    checkOpen();
    final id = crypto.id();
    final context = CryptoContext(account, doc, id);
    final documentKey = _documentKey(doc);
    final fileKey = crypto.key();
    final file = File('${directory.path}/$id.bin');
    final manifest = File('${directory.path}/$id.json');
    final transient = File('${manifest.path}.partial');
    try {
      final metadata = Attachment(
        id: id,
        label: label,
        filename: safeFilename(selected.name, selected.kind),
        kind: selected.kind,
        mime: selected.mime,
        size: selected.size,
        dimensions: selected.dimensions,
        uploadedAt: DateTime.now().toUtc(),
      );
      final sealed = crypto.sealJson(
        documentKey,
        metadata.content(),
        context.aad('attachment-metadata'),
      );
      final wrapped = crypto.wrap(
        documentKey,
        fileKey,
        context.aad('attachment-key'),
      );
      final selection = selected.open().map((chunk) {
        checkOpen();
        control.check();
        return chunk;
      });
      await crypto.encryptFile(
        selection,
        file,
        fileKey,
        context,
        selected.size,
        control,
      );
      checkOpen();
      control.check();
      final pending = _Pending(doc, file, manifest, {
        'id': id,
        'idempotency': crypto.id(),
        'bytes': await file.length(),
        'metadata': sealed,
        'wrappedKey': wrapped,
      });
      await transient.writeAsString(
        jsonEncode({'doc': doc, 'payload': pending.payload}),
        flush: true,
      );
      await transient.rename(manifest.path);
      return pending;
    } catch (error) {
      await _delete(file);
      await _delete(transient);
      if (error is VaultException) rethrow;
      throw const VaultException(
        'Could not encrypt this selection. Check available storage or choose the file again.',
      );
    } finally {
      documentKey.dispose();
      fileKey.dispose();
    }
  }

  Future<void> _cancel(_Pending pending) async {
    _selections.removeWhere((_, value) => value.id == pending.id);
    await pending.cancel();
    await _drain(pending);
  }

  Future<void> _drain(_Pending pending) async {
    try {
      await api.json('DELETE', pending.route);
      await pending.clear();
    } on VaultException catch (error) {
      if (error.code == 'not_found') await pending.clear();
    }
  }

  Future<Json> _send(
    _Pending pending,
    TransferControl control,
    void Function(TransferPhase) phase,
  ) {
    final existing = _inFlight[pending.id];
    if (existing != null) return existing;
    final operation = _sendOnce(pending, control, phase).whenComplete(() {
      _inFlight.remove(pending.id);
      _aborts.remove(pending.id);
    });
    _aborts[pending.id] = control;
    _inFlight[pending.id] = operation;
    return operation;
  }

  Future<Json> _sendOnce(
    _Pending pending,
    TransferControl control,
    void Function(TransferPhase) phase,
  ) async {
    try {
      checkOpen();
      control.check();
      var committed = await api.json(
        'POST',
        'documents/${pending.doc}/attachments',
        pending.payload,
      );
      checkOpen();
      control.check();
      if (committed['state'] != 'committed') {
        phase(TransferPhase.uploading);
        final route = pending.route;
        final status = await api.json('GET', route);
        if (status['uploaded'] != true && status['state'] != 'committed') {
          await api.upload(
            '$route/upload',
            pending.file,
            pending.payload['bytes'] as int,
            control,
          );
        }
        checkOpen();
        control.check();
        phase(TransferPhase.finishing);
        committed = await api.json('POST', '$route/commit', {});
      }
      control.check();
      await pending.clear();
      return committed;
    } on VaultException catch (error) {
      if (control.cancelled)
        throw const VaultException('Transfer cancelled.', code: 'cancelled');
      if (error.code == 'reservation_expired' || error.code == 'not_found') {
        _selections.removeWhere((_, value) => value.id == pending.id);
        await pending.clear();
      }
      rethrow;
    }
  }

  Future<bool> resume() async {
    final directory = await _pendingDirectory();
    final entries = await directory.list(followLinks: false).toList();
    final manifests = entries
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    final knownIds = manifests
        .map((file) => file.uri.pathSegments.last.split('.').first)
        .toSet();
    for (final file in entries.whereType<File>()) {
      final basename = file.uri.pathSegments.last;
      if (basename.endsWith('.partial') ||
          (basename.endsWith('.bin') &&
              !knownIds.contains(basename.split('.').first))) {
        await _delete(file);
      }
    }
    for (final manifest in manifests) {
      checkOpen();
      final data = jsonDecode(await manifest.readAsString()) as Json;
      final payload = data['payload'] as Json;
      final id = payload['id'] as String;
      if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(id)) continue;
      final file = File('${directory.path}/$id.bin');
      final pending = _Pending(data['doc'] as String, file, manifest, payload);
      if (await pending.cancelled.exists()) {
        await _drain(pending);
      } else if (await file.exists()) {
        await _send(pending, TransferControl(), (_) {});
      } else {
        await _cancel(pending);
      }
    }
    return manifests.isNotEmpty;
  }

  Future<Attachment> rename(
    String doc,
    Attachment attachment,
    String label,
  ) async {
    final key = _documentKey(doc);
    final updated = Attachment(
      id: attachment.id,
      label: label,
      filename: attachment.filename,
      kind: attachment.kind,
      mime: attachment.mime,
      size: attachment.size,
      dimensions: attachment.dimensions,
      uploadedAt: attachment.uploadedAt,
      revision: attachment.revision,
    );
    final Json payload;
    try {
      payload = {
        'expectedRevision': attachment.revision,
        'metadata': crypto.sealJson(
          key,
          updated.content(),
          CryptoContext(account, doc, attachment.id).aad('attachment-metadata'),
        ),
      };
    } finally {
      key.dispose();
    }
    final record = await _write(
      'PATCH',
      'documents/$doc/attachments/${attachment.id}',
      payload,
    );
    checkOpen();
    _attachmentRows['$doc/${attachment.id}'] = record;
    await _cacheDocumentChange();
    final documentKey = _documentKey(doc);
    try {
      return _decodeAttachment(doc, documentKey, record);
    } finally {
      documentKey.dispose();
    }
  }

  Future<void> remove(String doc, String attachment) async {
    await _write('DELETE', 'documents/$doc/attachments/$attachment', {});
    checkOpen();
    _attachmentRows.remove('$doc/$attachment');
    await _removeThumbnails(doc, [attachment]);
    await _cacheDocumentChange();
  }

  Future<File> preview(String doc, Attachment attachment) =>
      _previewFile(attachment, _attachmentSource(doc, attachment.id));

  _FileSource _attachmentSource(String doc, String id) {
    final row = _attachmentRows['$doc/$id'];
    if (row == null) {
      throw const VaultException('Sync the vault before opening this file.');
    }
    final context = CryptoContext(account, doc, id);
    final importKey = row['importKeyId'] as String?;
    final key = _documentKey(doc);
    try {
      return (
        route: 'documents/$doc/attachments/$id/download',
        key: crypto.unwrap(key, row['wrappedKey'] as String, context.aad('attachment-key')),
        context: context,
        fileAad: importKey == null
            ? null
            : ImportContext(account, id, importKey).aad('import-file'),
      );
    } finally {
      key.dispose();
    }
  }

  Future<File> _previewFile(Attachment attachment, _FileSource source) async {
    File? partial;
    try {
      final directory = await device.previews();
      checkOpen();
      final stem = '${directory.path}/${crypto.id()}';
      partial = File('$stem.partial');
      final response = await api.download(source.route);
      await crypto.decryptFile(
        response.timeout(const Duration(seconds: 25)),
        partial,
        source.key,
        source.context,
        attachment,
        checkOpen,
        fileAad: source.fileAad,
      );
      checkOpen();
      final verified = await partial.rename(
        '$stem.${attachment.kind.extension}',
      );
      _previews[verified.path] = verified;
      if (_closed) {
        await discardPreview(verified);
        checkOpen();
      }
      return verified;
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'The file could not be authenticated or read. Sync and try again.',
      );
    } finally {
      source.key.dispose();
      if (partial != null) await _delete(partial);
    }
  }

  bool isPreview(File file) => !_closed && _previews.containsKey(file.path);

  Future<void> discardPreview(File file) async {
    _previews.remove(file.path);
    await _delete(file);
  }
}

typedef _FileSource = ({
  String route,
  SecureKey key,
  CryptoContext context,
  Uint8List? fileAad,
});

class _Pending {
  const _Pending(this.doc, this.file, this.manifest, this.payload);
  final String doc;
  final File file, manifest;
  final Json payload;
  String get id => payload['id'] as String;
  String get route => 'documents/$doc/attachments/$id';
  File get cancelled => File('${manifest.path}.cancelled');
  Future<void> cancel() async {
    await cancelled.writeAsString('', flush: true);
    await _delete(file);
  }

  Future<void> clear() async {
    await _delete(file);
    await _delete(manifest);
    await _delete(cancelled);
  }
}

Future<void> _delete(File file) async {
  try {
    await file.delete();
  } on PathNotFoundException {
    // Deletion is idempotent.
  }
}
