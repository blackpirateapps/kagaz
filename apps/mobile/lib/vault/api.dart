import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'crypto.dart';
import 'models.dart';

class VaultApi {
  VaultApi(this.origin);
  final String origin;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 15);
  String? token;

  Uri _uri(String route) {
    final base = Uri.tryParse(origin);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.path.isNotEmpty && base.path != '/')) {
      throw const VaultException(
        'No vault service is configured. Install a build configured for your vault domain.',
        code: 'configuration',
      );
    }
    return base.resolve('/v1/$route');
  }

  Future<HttpClientRequest> _request(String method, String route) async {
    final request = await _client.openUrl(method, _uri(route));
    request.followRedirects = false;
    if (token case final value?)
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $value');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    return request;
  }

  static const _timeout = Duration(seconds: 45);

  Future<T> _network<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on VaultException {
      rethrow;
    } on Exception {
      throw const VaultException(
        'Could not reach the vault service. Check your connection and try again.',
        code: 'network',
      );
    }
  }

  Future<Json> json(String method, String route, [Json? payload]) =>
      _network(() async {
        final request = await _request(method, route);
        if (payload != null) {
          final bytes = utf8.encode(jsonEncode(payload));
          request.headers.contentType = ContentType.json;
          request.contentLength = bytes.length;
          request.add(bytes);
        }
        final response = await request.close().timeout(
          _timeout,
          onTimeout: () {
            request.abort();
            throw TimeoutException('Request timed out');
          },
        );
        return _decode(response);
      });

  Future<void> upload(
    String route,
    File file,
    int size,
    TransferControl control,
  ) => _network(() async {
    control.check();
    final request = await _request('PUT', route);
    control.onAbort(() async => request.abort());
    try {
      control.check();
      request.contentLength = size;
      request.headers.contentType = ContentType.binary;
      await request
          .addStream(
            file.openRead().map((chunk) {
              control.check();
              return chunk;
            }),
          )
          .timeout(
            _timeout,
            onTimeout: () {
              request.abort();
              throw TimeoutException('Upload timed out');
            },
          );
      final response = await request.close().timeout(
        _timeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException('Upload timed out');
        },
      );
      await _decode(response);
    } finally {
      if (control.cancelled) request.abort();
      control.onAbort(null);
    }
  });

  Future<HttpClientResponse> download(String route) => _network(() async {
    final request = await _request('GET', route);
    final response = await request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Download timed out');
      },
    );
    if (response.statusCode != 200) await _decode(response);
    if (response.headers.contentType?.mimeType != 'application/octet-stream' ||
        response.contentLength < 50 ||
        response.contentLength > VaultCrypto.maxCiphertext) {
      await response.listen(null).cancel();
      throw const VaultException('The vault service returned an invalid file.');
    }
    return response;
  });

  Future<Json> _decode(HttpClientResponse response) async {
    final jsonText = await response
        .timeout(_timeout)
        .transform(utf8.decoder)
        .join();
    final decoded = jsonDecode(jsonText) as Json;
    if (response.statusCode >= 200 && response.statusCode < 300) return decoded;
    final code =
        (decoded['error'] as Json?)?['code'] as String? ??
        'service_unavailable';
    throw VaultException(switch (code) {
      'session_required' =>
        'Your session expired. Sign in with your passkey again.',
      'account_credentials_invalid' => 'The username or account password is incorrect.',
      'username_invalid' => 'Use 3 to 32 letters, numbers, dots, underscores or hyphens. Start with a letter or number.',
      'username_unavailable' => 'That username is already taken.',
      'account_password_invalid' => 'Use at least 15 characters for your account password.',
      'invite_invalid' =>
        'This invitation has expired or has already been used.',
      'challenge_invalid' => 'The passkey request expired. Start again.',
      'passkey_verification_failed' =>
        'The passkey could not be verified for this vault.',
      'passkey_configuration' =>
        'Passkeys are not configured for this vault domain.',
      'fresh_passkey_required' => 'Verify with your passkey again and retry.',
      'rate_limited' => 'Too many attempts. Wait a few minutes and try again.',
      'revision_conflict' => 'This item changed on another device. Review the latest version before retrying.',
      'import_changed' =>
        'An Inbox file changed. Refresh the Inbox and review your selection.',
      'not_found' => 'This item is no longer available.',
      'last_passkey' => 'Add a backup passkey before removing this passkey.',
      'passkey_limit' || 'passkey_limit_or_duplicate' =>
        'This passkey is already registered or you reached the passkey limit.',
      'quota_exceeded' =>
        'This upload would exceed the available storage quota.',
      'reservation_expired' =>
        'The upload reservation expired. Select the file again.',
      'object_missing' =>
        'The stored file is missing or still uploading. Try again.',
      'upload_interrupted' => 'Upload interrupted. Retry to continue.',
      'already_initialized' =>
        'A vault already exists. Unlock it with your passphrase.',
      _ => 'The vault service could not complete the request. Try again.',
    }, code: code);
  }

  Stream<Json> pages(String route) async* {
    String? after;
    do {
      final response = await json(
        'GET',
        '$route?limit=25${after == null ? '' : '&after=$after'}',
      );
      yield* Stream.fromIterable((response['items'] as List).cast<Json>());
      final next = response['next'] as String?;
      if (next != null && next == after)
        throw const VaultException(
          'The vault service could not finish syncing.',
        );
      after = next;
    } while (after != null);
  }

  void dispose() => _client.close(force: true);
}
