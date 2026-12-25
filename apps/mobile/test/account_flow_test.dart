import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/api.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/invitation.dart';
import 'package:kagaz/vault/mobile_driver.dart';
import 'package:kagaz/vault/platform.dart';
import 'package:sodium/sodium_sumo.dart';

class _AccountApi extends VaultApi {
  _AccountApi({required this.initialized}) : super('https://vault.test');

  final bool initialized;
  final requests = <(String, String, Json?)>[];

  @override
  Future<Json> json(String method, String route, [Json? payload]) async {
    requests.add((method, route, payload));
    return switch (route) {
      'auth/password/register' ||
      'auth/password/signin' => {'token': 'fixture-session'},
      'vault' => {'account': 'fixture-account', 'initialized': initialized},
      'auth/reauth/start' => {'method': 'password'},
      'auth/reauth/password' => {'proof': 'fixture-proof'},
      'auth/credentials/add/start' => {
        'options': <String, dynamic>{},
        'requestId': 'fixture-request',
      },
      'auth/credentials/add/finish' => {'id': 'fixture-passkey'},
      _ => throw StateError('Unexpected route: $route'),
    };
  }
}

class _AccountDevice extends DeviceServices {
  String? persistedSession;

  @override
  Future<void> setSession(String? value) async {
    persistedSession = value;
  }

  @override
  Future<bool> cacheEnabled(String account) async => false;

  @override
  Future<String?> appPinState(String scope) async => null;

  @override
  Future<Json> usePasskey(Json options, {required bool register}) async {
    expect(register, isTrue);
    return {'id': 'fixture-passkey'};
  }
}

void main() {
  late VaultCrypto crypto;
  setUpAll(() async => crypto = VaultCrypto(await SodiumSumoInit.init()));

  test('reads a shared link, app link, or standalone invitation code', () {
    final code = List.filled(43, 'a').join();
    expect(invitationCode(code), code);
    expect(invitationCode('https://vault.test/invite#$code'), code);
    expect(invitationCode('kagaz://invite/$code'), code);
    expect(invitationCode('kagaz://invite:99/$code'), isNull);
    expect(invitationCode('https://vault.test/other#$code'), isNull);
    expect(invitationCode('kagaz://invite/$code?other=1'), isNull);
  });

  test(
    'invite signup creates an account session before local vault setup',
    () async {
      final api = _AccountApi(initialized: false);
      final device = _AccountDevice();
      final vault = MobileVault(api, device, crypto);
      addTearDown(vault.dispose);

      await vault.signInWithPassword(
        'sample-user',
        'An account password for tests',
        invite: 'fixture-invitation',
      );

      expect(device.persistedSession, 'fixture-session');
      expect(api.token, 'fixture-session');
      expect(vault.stage, VaultStage.setup);
      expect(api.requests.map((request) => (request.$1, request.$2)), [
        ('POST', 'auth/password/register'),
        ('GET', 'vault'),
      ]);
      expect(api.requests.first.$3, {
        'username': 'sample-user',
        'password': 'An account password for tests',
        'invite': 'fixture-invitation',
      });
    },
  );

  test(
    'password-only account reauthenticates before adding a passkey',
    () async {
      final api = _AccountApi(initialized: true);
      final vault = MobileVault(api, _AccountDevice(), crypto);
      addTearDown(vault.dispose);

      const password = 'An account password for tests';
      await vault.signInWithPassword('sample-user', password);
      expect(vault.stage, VaultStage.locked);
      await vault.addPasskey(requestAccountPassword: () async => password);

      expect(api.requests.map((request) => request.$2), [
        'auth/password/signin',
        'vault',
        'auth/reauth/start',
        'auth/reauth/password',
        'auth/credentials/add/start',
        'auth/credentials/add/finish',
      ]);
      expect(api.requests[3].$3, {
        'scope': 'add-passkey',
        'password': password,
      });
      expect(api.requests[4].$3, {'proof': 'fixture-proof'});
    },
  );
}
