part of 'repository.dart';

const _cacheLifetime = Duration(minutes: 1);

bool _cacheFresh(DateTime? syncedAt) {
  if (syncedAt == null) return false;
  final age = DateTime.now().difference(syncedAt);
  return !age.isNegative && age < _cacheLifetime;
}

Future<Directory> _listCacheDirectory(
  DeviceServices device,
  String account,
) async {
  final storage = await device.storage();
  return Directory('${storage.path}/$account/list-cache');
}

Future<void> _clearListCache(DeviceServices device, String account) async {
  try {
    final directory = await _listCacheDirectory(device, account);
    if (await directory.exists()) await directory.delete(recursive: true);
  } on Exception {
    // Account-bound ciphertext can remain if protected storage is unavailable.
  }
}

extension _ListCache on VaultRepository {
  Uint8List _cacheAad(String name) =>
      CryptoContext(account).aad('list-cache', [api.origin, name]);

  Future<Json?> _readCache(String name) async {
    try {
      final directory = await _listCacheDirectory(device, account);
      final file = File('${directory.path}/$name');
      if (!await file.exists()) return null;
      final packed = await file.readAsString();
      checkOpen();
      return crypto.openJson(vaultKey, packed, _cacheAad(name));
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> _writeCache(String name, Json snapshot) {
    final write = _cacheWrites.then((_) async {
      if (_closed) return;
      File? temporary;
      try {
        final directory = await _listCacheDirectory(device, account);
        checkOpen();
        await directory.create(recursive: true);
        checkOpen();
        final packed = crypto.sealJson(vaultKey, snapshot, _cacheAad(name));
        temporary = File('${directory.path}/$name.${crypto.id()}.tmp');
        await temporary.writeAsString(packed, flush: true);
        checkOpen();
        temporary.renameSync('${directory.path}/$name');
      } on Exception {
        // Items remain usable if protected storage is full or unavailable.
      } finally {
        if (temporary != null) await _delete(temporary);
      }
    });
    _cacheWrites = write;
    return write;
  }
}
