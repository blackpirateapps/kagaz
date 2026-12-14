import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:sodium/sodium_sumo.dart';

import 'ui/app.dart';
import 'vault/crypto.dart';
import 'vault/api.dart';
import 'vault/mobile_driver.dart';
import 'vault/platform.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LucideIcons.forceCompileTimeTreeShaking();
  const origin = String.fromEnvironment('KAGAZ_API_ORIGIN');
  final crypto = VaultCrypto(await SodiumSumoInit.init());
  runApp(
    KagazApp(
      driver: MobileVault(VaultApi(origin), DeviceServices(), crypto),
      invitationLinks: Platform.isLinux ? null : AppLinks().uriLinkStream,
    ),
  );
}
