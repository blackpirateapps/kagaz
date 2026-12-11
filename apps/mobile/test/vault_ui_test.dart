import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/ui/app.dart';
import 'package:kagaz/ui/design.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/models.dart';

class _SyntheticVault extends VaultDriver {
  @override
  VaultStage stage = VaultStage.open;
  @override
  Appearance appearance = Appearance.system;
  @override
  bool get loading => false;
  @override
  String? get syncError => null;
  @override
  bool get biometricEnabled => false;
  @override
  bool get biometricsAvailable => false;

  final _docs = [
    VaultDocument(
      id: 'aadhaar',
      title: 'Aadhaar Card',
      category: Category.identity,
      style: RecordStyle.aadhaar,
      fields: const [
        VaultField('Name', 'Ananya Sharma'),
        VaultField('Aadhaar number', '0000 0000 1234', FieldKind.masked),
        VaultField('Date of birth', '14 Apr 2002', FieldKind.date),
        VaultField('Address', 'Synthetic test address', FieldKind.masked),
      ],
      attachments: [
        _file('1', 'e-Aadhaar', FileKind.pdf, 1887437),
        _file('2', 'Front scan', FileKind.jpeg, 655360),
        _file('3', 'Back scan', FileKind.jpeg, 593920),
        _file('4', 'Compressed copy', FileKind.pdf, 184320),
      ],
    ),
    VaultDocument(
      id: 'pan',
      title: 'PAN Card',
      category: Category.identity,
      style: RecordStyle.pan,
      attachments: [
        _file('1', 'Proof', FileKind.pdf, 3200),
        _file('2', 'Scan', FileKind.jpeg, 3200),
      ],
    ),
    VaultDocument(
      id: 'form',
      title: 'Application Form',
      category: Category.forms,
      style: RecordStyle.form,
      attachments: [
        _file('1', 'Blank form', FileKind.pdf, 9000),
        _file('2', 'Signed form', FileKind.pdf, 9000),
      ],
    ),
    VaultDocument(
      id: 'signature',
      title: 'Scanned Signature',
      category: Category.signatures,
      style: RecordStyle.signature,
      attachments: [
        _file('1', 'Blue ink', FileKind.png, 5400),
        _file('2', 'Black ink', FileKind.png, 5400),
      ],
    ),
  ];

  static Attachment _file(String id, String label, FileKind kind, int size) =>
      Attachment(
        id: id,
        label: label,
        filename: '$id.${kind.extension}',
        kind: kind,
        size: size,
      );

  int commits = 0;
  @override
  List<VaultDocument> get documents => _docs;
  @override
  Future<void> setAppearance(Appearance value) async {
    appearance = value;
    notifyListeners();
  }

  @override
  void lock() {
    stage = VaultStage.locked;
    notifyListeners();
  }

  @override
  Future<void> refresh() async {}
  @override
  Future<SelectedAttachment?> pickFile() async => const SelectedAttachment(
    'aadhaar-small.pdf',
    FileKind.pdf,
    184320,
    Stream.empty,
  );
  @override
  Future<void> attach(
    String documentId,
    SelectedAttachment selection,
    String label,
    TransferControl control,
    void Function(TransferPhase) onPhase,
  ) async {
    if (commits++ == 0)
      throw const VaultException('Upload interrupted. Retry to continue.');
    final index = _docs.indexWhere((doc) => doc.id == documentId);
    final doc = _docs[index];
    _docs[index] = VaultDocument(
      id: doc.id,
      title: doc.title,
      category: doc.category,
      style: doc.style,
      fields: doc.fields,
      attachments: [
        ...doc.attachments,
        _file('5', label, selection.kind, selection.size),
      ],
    );
    notifyListeners();
  }

  (String, String, String?)? accountCredentials;

  @override
  Future<void> signInWithPassword(
    String username,
    String password, {
    String? invite,
  }) async {
    accountCredentials = (username, password, invite);
    stage = invite == null ? VaultStage.locked : VaultStage.setup;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _screen = GlobalKey();

Future<void> _show(
  WidgetTester tester,
  _SyntheticVault vault, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 38, bottom: 22);
  tester.view.viewPadding = const FakeViewPadding(top: 38, bottom: 22);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: _screen,
      child: KagazApp(driver: vault, start: false, observeLifecycle: false),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final destination = Platform.environment['KAGAZ_SCREENSHOTS'];
  if (destination == null) return;
  final boundary =
      _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    await Directory(destination).create(recursive: true);
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File('$destination/$name.png')
        .writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    final fontPath = Platform.environment['KAGAZ_SCREENSHOT_FONT'];
    if (fontPath == null) return;
    for (final family in [
      'Ahem',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ]) {
      final loader = FontLoader(family)
        ..addFont(File(fontPath).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
    final icons = FontLoader('packages/cupertino_icons/CupertinoIcons')
      ..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
    await icons.load();
  });
  testWidgets('username signup sends the invite and leaves vault setup separate', (tester) async {
    final vault = _SyntheticVault()..stage = VaultStage.signedOut;
    await _show(tester, vault);
    expect(find.text('Sign in with passkey'), findsOneWidget);
    await tester.tap(find.text('Create account with invite'));
    await tester.pumpAndSettle();
    final fields = find.byType(CupertinoTextField);
    const accountPassword = 'Example account password only';
    await tester.enterText(fields.at(0), ' synthetic-invite ');
    await tester.enterText(fields.at(1), 'sample-user');
    await tester.enterText(fields.at(2), accountPassword);
    await tester.enterText(fields.at(3), 'typo');
    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    expect(vault.accountCredentials, isNull);
    expect(find.text('The two account passwords do not match.'), findsOneWidget);
    await tester.enterText(fields.at(3), accountPassword);
    await tester.ensureVisible(find.text('Create Account'));
    await tester.tap(find.text('Create Account'));
    await tester.pumpAndSettle();
    expect(vault.accountCredentials, ('sample-user', accountPassword, 'synthetic-invite'));
    expect(find.text('Create Vault'), findsOneWidget);
    expect(find.text('Vault passphrase'), findsOneWidget);
  });

  testWidgets('username sign-in opens the independent vault unlock screen', (tester) async {
    final vault = _SyntheticVault()..stage = VaultStage.signedOut;
    await _show(tester, vault);
    await tester.tap(find.text('Sign in with username'));
    await tester.pumpAndSettle();
    final fields = find.byType(CupertinoTextField);
    await tester.enterText(fields.at(0), 'sample-user');
    await tester.enterText(fields.at(1), 'Example account password only');
    await tester.tap(find.text('Sign In'));
    await tester.pumpAndSettle();
    expect(vault.accountCredentials, ('sample-user', 'Example account password only', null));
    expect(find.text('Unlock Vault'), findsOneWidget);
  });

  testWidgets('reference screens, search, reveal, cancel, retry, and lock', (
    tester,
  ) async {
    final vault = _SyntheticVault();
    await _show(tester, vault);
    await _capture(tester, 'vault-light');
    expect(find.text('4 attachments'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField), 'front scan');
    await tester.pumpAndSettle();
    expect(find.text('Aadhaar Card'), findsOneWidget);
    expect(find.text('PAN Card'), findsNothing);
    await tester.enterText(find.byType(CupertinoTextField), '0000');
    await tester.pumpAndSettle();
    expect(find.text('No matching documents'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aadhaar Card'));
    await tester.pumpAndSettle();
    await _capture(tester, 'details-light');
    expect(find.text('0000 0000 1234'), findsNothing);
    await tester.tap(find.bySemanticsLabel('Reveal Aadhaar number'));
    await tester.pumpAndSettle();
    expect(find.text('0000 0000 1234'), findsOneWidget);
    await tester.tap(find.text('+ Add'));
    await tester.pumpAndSettle();
    expect(find.text('0000 0000 1234'), findsNothing);
    await tester.tap(find.text('Choose File'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField).last,
      'Compressed copy',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _capture(tester, 'add-attachment-light');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(vault.commits, 0);
    await tester.tap(find.text('+ Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose File'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Upload interrupted. Retry to continue.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(vault.commits, 2);
    expect(vault.documents.first.attachments.length, 5);
    await tester.tap(find.text('Vault').first);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Lock vault'));
    await tester.pumpAndSettle();
    expect(find.text('Unlock Vault'), findsOneWidget);
    expect(find.text('Aadhaar Card'), findsNothing);
  });

  testWidgets('theme choice works and details scroll at large text scale', (
    tester,
  ) async {
    final vault = _SyntheticVault();
    await _show(tester, vault);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(vault.appearance, Appearance.dark);
    final context = tester.element(find.text('Dark'));
    expect(Palette(context).dark, isTrue);
    await tester.tap(find.text('Vault').last);
    await tester.pumpAndSettle();
    await _capture(tester, 'vault-dark');
    await tester.tap(find.text('Aadhaar Card'));
    await tester.pumpAndSettle();
    await _capture(tester, 'details-dark');
    await tester.tap(find.text('+ Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose File'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField).last,
      'Compressed copy',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _capture(tester, 'add-attachment-dark');

    tester.view.physicalSize = const Size(320, 600);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Compressed copy'),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
  });
}
