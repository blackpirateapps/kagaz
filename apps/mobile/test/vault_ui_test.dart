import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:kagaz/ui/app.dart';
import 'package:kagaz/ui/design.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/models.dart';
import 'package:kagaz/vault/import_models.dart';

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
  @override
  bool supportsPasskeys = true;

  final _docs = [
    VaultDocument(
      id: 'aadhaar',
      title: 'Aadhaar Card',
      category: Category.identity,
      style: RecordStyle.aadhaar,
      tags: const ['test'],
      order: const ['1', '2', '3', '4'],
      revision: 1,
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

  int commits = 0, failOnAttempt = 0;
  @override
  bool restoreScreenAfterLock = false;

  @override
  Future<void> unlock(String password) async {
    stage = VaultStage.open;
    notifyListeners();
  }

  int saves = 0;
  VaultException? nextSaveError;
  Completer<void>? saveGate;
  VaultDocument? remoteDocument;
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
  Future<void> refresh() async {
    if (remoteDocument case final doc?) {
      _docs[_docs.indexWhere((item) => item.id == doc.id)] = doc;
      notifyListeners();
    }
  }

  @override
  Future<void> save(VaultDocument document) async {
    saves++;
    await saveGate?.future;
    if (nextSaveError case final error?) {
      nextSaveError = null;
      throw error;
    }
    final index = _docs.indexWhere((doc) => doc.id == document.id);
    final latest = _docs[index];
    if (latest.revision != document.revision) {
      throw const VaultException(
        'This item changed on another device.',
        code: 'revision_conflict',
      );
    }
    _docs[index] = VaultDocument(
      id: document.id,
      title: document.title,
      category: document.category,
      style: document.style,
      icon: document.icon,
      fields: document.fields
          .map((field) => VaultField.fromJson(field.toJson()))
          .toList(),
      tags: document.tags,
      notes: document.notes,
      attachments: latest.attachments,
      order: document.order,
      attachmentSections: document.attachmentSections,
      attachmentSectionById: document.attachmentSectionById,
      revision: document.revision + 1,
    );
    notifyListeners();
  }

  SelectedAttachment selection = const SelectedAttachment(
    'aadhaar-small.pdf',
    FileKind.pdf,
    184320,
    Stream.empty,
  );

  @override
  Future<List<SelectedAttachment>> pickFiles() async => [
    selection,
    ...additionalFiles,
  ];
  final additionalFiles = <SelectedAttachment>[];

  @override
  Future<void> attach(
    String documentId,
    SelectedAttachment selection,
    String label,
    TransferControl control,
    void Function(TransferPhase) onPhase,
  ) async {
    if (commits++ == failOnAttempt)
      throw const VaultException('Upload interrupted. Retry to continue.');
    final index = _docs.indexWhere((doc) => doc.id == documentId);
    final doc = _docs[index];
    _docs[index] = VaultDocument(
      id: doc.id,
      title: doc.title,
      category: doc.category,
      style: doc.style,
      icon: doc.icon,
      fields: doc.fields,
      attachments: [
        ...doc.attachments,
        Attachment(
          id: 'uploaded-$commits',
          label: label,
          filename: selection.name,
          kind: selection.kind,
          size: selection.size,
          dimensions: selection.dimensions,
        ),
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

class _PreviewVault extends _SyntheticVault {
  _PreviewVault() {
    _docs[0] = VaultDocument(
      id: 'fixture', title: 'Fixture', category: Category.other, style: RecordStyle.blank,
      attachments: [_SyntheticVault._file('file', 'Attachment', FileKind.other, 10)],
    );
    restoreScreenAfterLock = true;
  }
  int previewReads = 0;
  @override
  Future<VaultPreview> preview(String documentId, Attachment file) async =>
      VaultPreview('fixture-preview-${++previewReads}', Uint8List(0));
  @override
  Future<void> discardPreview(VaultPreview preview) async {}
}

class _ScreenLockVault extends _SyntheticVault {
  @override
  bool screenLockEnabled = true;
  bool cancel = true;

  @override
  Future<void> unlockScreenLock() async {
    if (cancel) throw const VaultException('Verification cancelled.');
    await unlock('');
  }
}

class _AppPinVault extends _ScreenLockVault {
  @override
  bool get supportsAppPin => true;
  @override
  bool get appPinEnabled => _configuredPin != null;
  String? _configuredPin;

  @override
  Future<void> setAppPin(String? pin, {String? passphrase}) async {
    if (pin != null) expect(passphrase, 'Fixture vault passphrase');
    _configuredPin = pin;
    notifyListeners();
  }

  @override
  Future<void> unlockAppPin(String pin) async {
    expect(pin, _configuredPin);
    await unlock('');
  }
}

class _RecoveryVault extends _SyntheticVault {
  static const replacement = 'KG1-SYNTHETIC-RECOVERY-KEY';
  int activations = 0;

  @override
  Future<String> prepareRecoveryRotation() async => replacement;

  @override
  Future<void> confirmRecoveryRotation({
    AccountPasswordPrompt? requestAccountPassword,
  }) async {
    activations++;
  }
}

class _ImportVault extends _SyntheticVault {
  _ImportVault({this.supportsAutoImport = true, bool populated = true}) {
    if (populated) {
      files.addAll([
        _example('1', 'Electricity bill.pdf', FileKind.pdf, 245760),
        _example('2', 'Scan_001.jpg', FileKind.jpeg, 1258291, (
          width: 2480,
          height: 3508,
        )),
        _example('3', 'Insurance.pdf', FileKind.pdf, 839680),
      ]);
    }
  }

  static InboxFile _example(
    String id,
    String name,
    FileKind kind,
    int size, [
    ImageDimensions? dimensions,
  ]) => InboxFile(
    Attachment(
      id: 'import$id',
      filename: name,
      label: name,
      kind: kind,
      size: size,
      dimensions: dimensions,
    ),
    DateTime.utc(2025, 12, 10, 11, 9),
  );

  final files = <InboxFile>[];
  @override
  final bool supportsAutoImport;
  @override
  bool inboxLoading = false;
  bool failOrganization = false;
  @override
  List<InboxFile> get inbox => files;
  @override
  int get inboxCount => files.length;
  @override
  AutoImportStatus autoImport = AutoImportStatus(
    enabled: true,
    lastScan: DateTime.utc(2025, 12, 10, 11, 9),
    scanSucceeded: true,
    folders: const [WatchedFolder('folder', 'Documents/Kagaz', false, false)],
  );
  final requests = <String>[];

  @override
  Future<void> autoImportAction(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    requests.add(command);
    if (command == 'folder') {
      throw const VaultException(
        'Folder access is required.',
        code: 'permission',
      );
    }
    if (command == 'configure' && args['key'] == 'enabled') {
      autoImport = AutoImportStatus(
        enabled: args['value'] == true,
        folders: autoImport.folders,
      );
      notifyListeners();
    }
  }

  @override
  Future<VaultDocument> organizeInbox(
    List<InboxFile> files,
    VaultDocument document,
  ) async {
    if (failOrganization) {
      failOrganization = false;
      throw const VaultException('Upload interrupted. Try again.');
    }
    final stored = VaultDocument(
      id: document.id.isEmpty ? 'new-import-document' : document.id,
      title: document.title,
      category: document.category,
      style: document.style,
      fields: document.fields,
      revision: document.revision + 1,
      attachments: [
        ...document.attachments,
        ...files.map((file) => file.attachment),
      ],
    );
    _docs.removeWhere((doc) => doc.id == stored.id);
    _docs.add(stored);
    this.files.removeWhere((file) => files.contains(file));
    notifyListeners();
    return stored;
  }
}

class _ScreenshotVault extends _SyntheticVault {
  @override
  bool get supportsScreenshotSetting => true;
  @override
  bool screenshotsAllowed = false;

  @override
  Future<void> setScreenshotsAllowed(bool allowed) async {
    screenshotsAllowed = allowed;
    notifyListeners();
  }
}

class _PagedImportVault extends _ImportVault {
  _PagedImportVault() : super(supportsAutoImport: false, populated: false) {
    _addPage(1, 24);
  }

  int pageRequests = 0;
  @override
  bool get hasMoreImports => pageRequests == 0;

  void _addPage(int first, int last) {
    for (var index = first; index <= last; index++) {
      files.add(_ImportVault._example('$index', 'Inbox file $index', FileKind.pdf, 512));
    }
  }

  @override
  Future<void> refreshInbox({bool more = false}) async {
    if (!more || !hasMoreImports) return;
    pageRequests++;
    _addPage(25, 28);
    notifyListeners();
  }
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

Future<void> _tapText(WidgetTester tester, String text) async {
  final target = find.text(text).hitTestable().last;
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _openEditor(
  WidgetTester tester, [
  String title = 'Aadhaar Card',
]) async {
  await _tapText(tester, title);
  await _tapText(tester, 'Edit');
}

Finder _sheetInput(int index) => find
    .descendant(
      of: find.byType(VaultSheet).last,
      matching: find.byType(CupertinoTextField),
    )
    .at(index);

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
  testWidgets(
    'automatic lock restores the attachment sheet after authentication',
    (tester) async {
      final vault = _SyntheticVault()..restoreScreenAfterLock = true;
      await _show(tester, vault);
      await _tapText(tester, 'Aadhaar Card');
      await _tapText(tester, '+ Add');
      vault.lock();
      await tester.pumpAndSettle();
      expect(find.text('Unlock Vault'), findsOneWidget);
      expect(find.text('Choose File', skipOffstage: false), findsNothing);
      expect(find.text('Aadhaar Card', skipOffstage: false), findsNothing);
      await vault.unlock('fixture');
      await tester.pumpAndSettle();
      expect(find.text('Choose File').hitTestable(), findsOneWidget);
      await _tapText(tester, 'Cancel');
      expect(find.text('+ Add').hitTestable(), findsOneWidget);
    },
  );

  testWidgets('unlock reopens a fresh preview and its rename page', (tester) async {
    final vault = _PreviewVault();
    await _show(tester, vault);
    await _tapText(tester, 'Fixture');
    await tester.ensureVisible(find.text('Attachment').last);
    await _tapText(tester, 'Attachment');
    await tester.tap(find.bySemanticsLabel('Attachment actions'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Rename');
    expect(find.text('Rename Attachment'), findsOneWidget);
    vault.lock();
    await tester.pumpAndSettle();
    await vault.unlock('fixture');
    await tester.pumpAndSettle();
    expect(find.text('Rename Attachment'), findsOneWidget);
    expect(vault.previewReads, 2);
  });

  testWidgets('retry uploads only the remaining selected attachments', (
    tester,
  ) async {
    final vault = _SyntheticVault()..failOnAttempt = 1;
    vault.additionalFiles.add(
      const SelectedAttachment('second.pdf', FileKind.pdf, 400, Stream.empty),
    );
    await _show(tester, vault);
    await _tapText(tester, 'Aadhaar Card');
    await _tapText(tester, '+ Add');
    await _tapText(tester, 'Choose File');
    expect(find.text('2 files').hitTestable(), findsOneWidget);
    await _tapText(tester, 'Add');
    await _tapText(tester, 'Retry');
    expect(vault.commits, 3);
    expect(
      vault.documents.first.attachments.skip(4).map((file) => file.label),
      ['aadhaar-small.pdf', 'second.pdf'],
    );
  });

  testWidgets('username signup sends the invite and leaves vault setup separate', (tester) async {
    final vault = _SyntheticVault()..stage = VaultStage.signedOut;
    await _show(tester, vault);
    expect(find.text('Sign in with passkey'), findsOneWidget);
    await tester.tap(find.text('Create account with invite'));
    await tester.pumpAndSettle();
    final fields = find.byType(CupertinoTextField);
    const accountPassword = 'Example account password only';
    final invite = List.filled(43, 'a').join();
    await tester.enterText(fields.at(0), ' https://vault.test/invite#$invite ');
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
    expect(vault.accountCredentials, ('sample-user', accountPassword, invite));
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

  testWidgets('password-only sign-in offers invite signup on a wide window', (
    tester,
  ) async {
    final vault = _SyntheticVault()
      ..stage = VaultStage.signedOut
      ..supportsPasskeys = false;
    await _show(tester, vault, size: const Size(1440, 900));
    expect(find.text('Sign in with passkey'), findsNothing);
    expect(
      tester.getSize(find.byType(CupertinoTextField).first).width,
      lessThan(480),
    );
    await _tapText(tester, 'Create account with invite');
    expect(find.text('Invitation code or link'), findsOneWidget);
    expect(find.text('Register with passkey'), findsNothing);
    await _tapText(tester, 'Back');
    await tester.enterText(
      find.byType(CupertinoTextField).first,
      'sample-user',
    );
    await tester.enterText(
      find.byType(CupertinoTextField).last,
      'Example account password only',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(vault.accountCredentials, (
      'sample-user',
      'Example account password only',
      null,
    ));
    expect(find.text('Unlock Vault'), findsOneWidget);
  });

  testWidgets(
    'wide workspaces keep the vault list beside details and adapt to resizing',
    (tester) async {
      final vault = _SyntheticVault()..appearance = Appearance.dark;
      await _show(tester, vault, size: const Size(1440, 900));
      await _capture(tester, 'desktop-vault');
      expect(find.text('Select a document'), findsOneWidget);
      await _tapText(tester, 'Aadhaar Card');
      expect(find.text('PAN Card').hitTestable(), findsOneWidget);
      expect(find.text('e-Aadhaar').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Attachments')).dx,
        lessThan(tester.getTopLeft(find.text('Details')).dx),
      );
      expect(
        tester.getTopLeft(find.text('Attachments')).dy,
        closeTo(tester.getTopLeft(find.text('Details')).dy, 1),
      );
      await _capture(tester, 'desktop-details');
      await vault.setAppearance(Appearance.light);
      await tester.pumpAndSettle();
      await _capture(tester, 'desktop-details-light');
      await vault.setAppearance(Appearance.dark);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Attachment options'));
      await tester.pumpAndSettle();
      expect(find.text('Manage Sections').hitTestable(), findsOneWidget);
      expect(find.text('Reorder Attachments').hitTestable(), findsOneWidget);
      await tester.tapAt(const Offset(16, 200));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Document actions'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Properties').hitTestable(), findsOneWidget);
      expect(find.text('Delete Document').hitTestable(), findsOneWidget);
      await tester.tapAt(const Offset(16, 200));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1920, 900);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const Key('document-details-scroll'))).width,
        closeTo(1040, 1),
      );

      tester.view.physicalSize = const Size(1200, 320);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Details')).dy,
        lessThan(tester.getTopLeft(find.text('Attachments')).dy),
      );
      final search = find.byType(CupertinoSearchTextField);
      final searchPosition = tester.getTopLeft(search);
      final firstTitle = find.text('Application Form');
      final firstTitlePosition = tester.getTopLeft(firstTitle);
      await tester.drag(
        find.byKey(const Key('vault-scroll')),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstTitle).dy, lessThan(firstTitlePosition.dy));
      expect(tester.getTopLeft(search), searchPosition);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Details')).dy,
        lessThan(tester.getTopLeft(find.text('Attachments')).dy),
      );
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();

      await _tapText(tester, 'Edit');
      await _tapText(tester, 'Add field');
      final sheet = tester.getRect(find.byType(VaultSheet));
      expect(sheet.width, lessThanOrEqualTo(560));
      expect(sheet.center.dx, closeTo(720, 1));
      await _capture(tester, 'desktop-field-sheet');
      await tester.enterText(_sheetInput(0), 'Draft field');
      tester.view.physicalSize = const Size(430, 820);
      await tester.pumpAndSettle();
      expect(find.text('Draft field'), findsOneWidget);
      expect(tester.getRect(find.byType(VaultSheet)).width, closeTo(430, 1));
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(16, 80));
      await tester.pumpAndSettle();
      await _tapText(tester, 'Cancel');

      await tester.enterText(find.byType(CupertinoSearchTextField), 'aadhaar');
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-scroll')).hitTestable(),
        findsOneWidget,
      );
      await _capture(tester, 'desktop-settings');
      await tester.tap(find.byKey(const Key('vault-tab-0')));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(430, 820);
      await tester.pumpAndSettle();
      expect(find.text('e-Aadhaar'), findsNothing);
      expect(find.text('PAN Card'), findsNothing);
      await _tapText(tester, 'Aadhaar Card');
      expect(find.text('e-Aadhaar').hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('vault-tab-0')).hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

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

  testWidgets('device screen lock is primary and passphrase remains available', (
    tester,
  ) async {
    final vault = _ScreenLockVault()..stage = VaultStage.locked;
    await _show(tester, vault);
    expect(find.byType(CupertinoTextField), findsNothing);
    await _tapText(tester, 'Unlock with device screen lock');
    expect(find.text('Verification cancelled.'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    await _tapText(tester, 'Use vault passphrase');
    expect(find.byType(CupertinoTextField), findsOneWidget);
    await _tapText(tester, 'Use device screen lock');
    expect(find.byType(CupertinoTextField), findsNothing);
    vault.cancel = false;
    await _tapText(tester, 'Unlock with device screen lock');
    expect(vault.stage, VaultStage.open);
  });

  testWidgets('set an App PIN in Settings and unlock with it', (tester) async {
    final vault = _AppPinVault()..screenLockEnabled = false;
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await tester.ensureVisible(find.text('App PIN'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'App PIN');

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is CupertinoTextField && widget.placeholder == label,
    );
    await tester.enterText(field('Current vault passphrase'), 'Fixture vault passphrase');
    await tester.enterText(field('New App PIN'), '194608');
    await tester.enterText(field('Confirm App PIN'), '194687');
    await _tapText(tester, 'Save PIN');
    expect(find.text('The two PINs do not match.'), findsOneWidget);
    await tester.enterText(field('Confirm App PIN'), '194608');
    await _tapText(tester, 'Save PIN');
    expect(vault.appPinEnabled, isTrue);

    vault.lock();
    await tester.pumpAndSettle();
    expect(field('App PIN'), findsOneWidget);
    expect(field('Vault passphrase'), findsNothing);
    await tester.enterText(field('App PIN'), '194608');
    await _tapText(tester, 'Unlock with App PIN');
    expect(vault.stage, VaultStage.open);

    vault.screenLockEnabled = true;
    vault.lock();
    await tester.pumpAndSettle();
    expect(find.text('Unlock with device screen lock'), findsOneWidget);
    await _tapText(tester, 'Use App PIN');
    expect(field('App PIN'), findsOneWidget);
  });

  testWidgets('attachment types filter immediately and hide for one type', (
    tester,
  ) async {
    final vault = _SyntheticVault().._docs.add(VaultDocument(
      id: 'mixed',
      title: 'Mixed Formats',
      category: Category.other,
      style: RecordStyle.blank,
      attachments: [
        _SyntheticVault._file('1', 'Portable document', FileKind.pdf, 1024),
        for (final (id, label, mime) in [
          ('2', 'Camera image', 'image/heic'),
          ('3', 'Vector image', 'image/svg+xml'),
          ('4', 'Spreadsheet', 'text/csv'),
        ])
          Attachment(
            id: id,
            label: label,
            filename: label,
            kind: FileKind.fromMime(mime),
            mime: mime,
            size: 1024,
          ),
      ],
    ));
    await _show(tester, vault);
    await _tapText(tester, 'Aadhaar Card');
    await _tapText(tester, 'Images');
    expect(find.text('Front scan'), findsOneWidget);
    expect(find.text('e-Aadhaar'), findsNothing);
    await _tapText(tester, 'PDF');
    expect(find.text('Front scan'), findsNothing);
    expect(find.text('e-Aadhaar'), findsOneWidget);
    await _tapText(tester, 'PDF');
    expect(find.text('Front scan'), findsOneWidget);
    await _tapText(tester, 'Vault');
    await _tapText(tester, 'Scanned Signature');
    expect(find.text('Images'), findsNothing);
    expect(find.text('PDF'), findsNothing);
    await _tapText(tester, 'Vault');
    await _tapText(tester, 'Mixed Formats');
    await _tapText(tester, 'Images');
    expect(find.text('Camera image'), findsOneWidget);
    expect(find.text('Vector image'), findsOneWidget);
    expect(find.text('Spreadsheet'), findsNothing);
    await _tapText(tester, 'Other');
    expect(find.text('Camera image'), findsNothing);
    expect(find.text('Spreadsheet'), findsOneWidget);
  });

  testWidgets('select and move files on mobile with scoped undo', (
    tester,
  ) async {
    final vault = _SyntheticVault();
    await _show(tester, vault);
    await _tapText(tester, 'Aadhaar Card');
    await _tapText(tester, 'Manage Sections');
    await _tapText(tester, 'Add Section');
    await tester.enterText(find.byType(CupertinoTextField), 'Certificate');
    await tester.pumpAndSettle();
    await _tapText(tester, 'Done');
    expect(find.text('Assign Attachments'), findsNothing);
    await _tapText(tester, 'Save');

    await _tapText(tester, 'Select Files');
    await tester.ensureVisible(find.text('e-Aadhaar'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'e-Aadhaar');
    final scan = find.text('Front scan');
    await tester.ensureVisible(scan);
    await tester.pumpAndSettle();
    await _tapText(tester, 'Front scan');
    expect(find.text('2 selected'), findsOneWidget);

    Future<void> chooseCertificate() async {
      await _tapText(tester, 'Move to Section');
      await tester.tap(
        find.descendant(
          of: find.byType(CupertinoActionSheet),
          matching: find.text('Certificate'),
        ),
      );
      await tester.pumpAndSettle();
    }

    vault.nextSaveError = const VaultException('Reconnect and try again.');
    await chooseCertificate();
    expect(vault.documents.first.attachmentSectionById, isEmpty);
    expect(find.text('2 selected'), findsOneWidget);
    expect(find.text('Reconnect and try again.'), findsOneWidget);
    await chooseCertificate();
    expect(vault.documents.first.attachmentSectionById, {
      '1': 'Certificate',
      '2': 'Certificate',
    });
    expect(find.text('Moved 2 files to Certificate'), findsOneWidget);

    final doc = vault.documents.first;
    await vault.save(
      doc.withAttachmentSections(doc.attachmentSections, {
        ...doc.attachmentSectionById,
        '3': 'Certificate',
      }),
    );
    await tester.pumpAndSettle();
    await _tapText(tester, 'Undo');
    expect(vault.documents.first.attachmentSectionById, {'3': 'Certificate'});
    expect(find.text('Undo'), findsNothing);

    await tester.ensureVisible(find.text('Jump to Section'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Jump to Section');
    await tester.tap(
      find.descendant(
        of: find.byType(CupertinoActionSheet),
        matching: find.text('Certificate'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Back scan').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create a section while moving and undo on a narrow phone', (
    tester,
  ) async {
    final vault = _SyntheticVault();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _show(tester, vault, size: const Size(320, 600));
    await tester.scrollUntilVisible(
      find.text('Aadhaar Card'),
      120,
      scrollable: find.descendant(
        of: find.byKey(const Key('vault-scroll')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tapVisible(String label) async {
      await tester.ensureVisible(find.text(label).last);
      await tester.pumpAndSettle();
      await _tapText(tester, label);
    }

    await tapVisible('Aadhaar Card');
    await tapVisible('Select Files');
    await tapVisible('e-Aadhaar');
    await _capture(tester, 'mobile-attachment-selection');
    await tapVisible('Move to Section');
    await tapVisible('New Section…');
    await tester.enterText(find.byType(CupertinoTextField), 'Receipts');
    await tester.pumpAndSettle();
    await _tapText(tester, 'Done');
    expect(vault.documents.first.attachmentSections, ['Receipts']);
    expect(vault.documents.first.attachmentSectionById, {'1': 'Receipts'});
    await tapVisible('Undo');
    expect(vault.documents.first.attachmentSections, isEmpty);
    expect(vault.documents.first.attachmentSectionById, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop dragging moves the selected attachments and undo restores their sections',
    (tester) async {
      final vault = _SyntheticVault();
      final doc = vault.documents.first;
      await vault.save(
        doc.withAttachmentSections(
          ['Originals', 'Certificate'],
          {'1': 'Originals'},
        ),
      );
      await _show(tester, vault, size: const Size(1440, 900));
      await _tapText(tester, 'Aadhaar Card');
      await _tapText(tester, 'Select Files');
      await _tapText(tester, 'e-Aadhaar');
      await _tapText(tester, 'Front scan');

      final handle = find.ancestor(
        of: find.bySemanticsLabel('Drag e-Aadhaar'),
        matching: find.byType(Draggable<List<String>>),
      );
      expect(handle.hitTestable(), findsOneWidget);
      final position = tester.getCenter(handle);
      final gesture = await tester.createGesture(
        kind: ui.PointerDeviceKind.mouse,
      );
      await gesture.addPointer(location: position);
      await gesture.down(position);
      await gesture.moveBy(const Offset(-45, 0));
      await tester.pumpAndSettle();
      expect(find.text('Drop files into a section'), findsOneWidget);
      await _capture(tester, 'desktop-attachment-drop');
      final target = find.byKey(
        const ValueKey<(String, String?)>(('sectionDrop', 'Certificate')),
      );
      await gesture.moveTo(tester.getCenter(target));
      await tester.pumpAndSettle();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(vault.documents.first.attachmentSectionById, {
        '1': 'Certificate',
        '2': 'Certificate',
      });
      await _tapText(tester, 'Undo');
      expect(vault.documents.first.attachmentSectionById, {'1': 'Originals'});
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.linux}),
  );

  testWidgets('sort changes order and attachment filters combine with search', (tester) async {
    final vault = _SyntheticVault().._docs.add(const VaultDocument(
      id: 'blank',
      title: 'Blank Receipt',
      category: Category.other,
      style: RecordStyle.blank,
    ));
    await _show(tester, vault);
    expect(tester.getTopLeft(find.text('Aadhaar Card')).dy,
        lessThan(tester.getTopLeft(find.text('Blank Receipt')).dy));
    await _tapText(tester, 'Sort');
    await _tapText(tester, 'Title Z–A');
    expect(tester.getTopLeft(find.text('Blank Receipt')).dy,
        lessThan(tester.getTopLeft(find.text('Aadhaar Card')).dy));
    await _tapText(tester, 'Filter');
    await _tapText(tester, 'Without attachments');
    await _tapText(tester, 'Apply');
    expect(find.text('Blank Receipt'), findsOneWidget);
    expect(find.text('Aadhaar Card'), findsNothing);
    await tester.enterText(find.byType(CupertinoSearchTextField), 'aadhaar');
    await tester.pumpAndSettle();
    expect(find.text('No matching documents'), findsOneWidget);
  });

  testWidgets('filter controls and result count fit a narrow dark screen', (tester) async {
    final vault = _SyntheticVault()..appearance = Appearance.dark;
    await _show(tester, vault, size: const Size(320, 600));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await _tapText(tester, 'Filter');
    expect(find.text('4 matching documents'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('With attachments'),
      95,
      scrollable: find.byType(Scrollable).last,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('With attachments')),
      alignment: .45,
    );
    await tester.pumpAndSettle();
    await _tapText(tester, 'With attachments');
    expect(find.text('Clear').hitTestable(), findsOneWidget);
    await _capture(tester, 'filters-dark-large-text');
    expect(tester.takeException(), isNull);
    await _tapText(tester, 'Clear');
    await _tapText(tester, 'Apply');
    expect(find.text('Filter').hitTestable(), findsOneWidget);
  });

  testWidgets('Allow Screenshots is an opt-in setting on supported devices', (tester) async {
    final vault = _ScreenshotVault();
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await tester.scrollUntilVisible(
      find.text('Allow Screenshots'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    final toggle = find.descendant(
      of: find.ancestor(
        of: find.text('Allow Screenshots'),
        matching: find.byType(VaultRow),
      ),
      matching: find.byType(CupertinoSwitch),
    );
    await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
    await tester.pumpAndSettle();
    expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(vault.screenshotsAllowed, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(vault.screenshotsAllowed, isFalse);
  });

  testWidgets('recovery key can be copied before confirming activation', (tester) async {
    final vault = _RecoveryVault();
    final copied = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await tester.ensureVisible(find.text('Recovery Key'));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Recovery Key');
    await _tapText(tester, 'Generate Recovery Key');
    await _tapText(tester, 'Copy Recovery Key');
    expect(copied, [_RecoveryVault.replacement]);
    expect(vault.activations, 0);
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    await _tapText(tester, 'Activate New Key');
    expect(vault.activations, 1);
    expect(find.text('Your new recovery key is active. Keep it somewhere safe.'), findsOneWidget);
  });

  testWidgets('tapping visible detail values copies their exact text', (
    tester,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _show(tester, _SyntheticVault());
    await _tapText(tester, 'Aadhaar Card');
    await _tapText(tester, 'Ananya Sharma');
    expect(copied, ['Ananya Sharma']);
    expect(find.text('Copied to clipboard'), findsOneWidget);
    await _tapText(tester, '14 Apr 2002');
    expect(copied.last, '14 Apr 2002');

    await tester.tap(find.bySemanticsLabel('Reveal Aadhaar number'));
    await tester.pumpAndSettle();
    expect(copied, hasLength(2));
    await _tapText(tester, '0000 0000 1234');
    expect(copied.last, '0000 0000 1234');
    await tester.tap(find.bySemanticsLabel('Hide Aadhaar number'));
    await tester.pumpAndSettle();
    expect(find.text('0000 0000 1234'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Copied to clipboard'), findsNothing);
  });

  testWidgets('manual icon choice is saved independently of the template', (
    tester,
  ) async {
    final vault = _SyntheticVault();
    await _show(tester, vault);
    await _openEditor(tester);
    await _tapText(tester, 'Change Icon');
    await tester.enterText(find.byType(CupertinoSearchTextField).last, 'stetho');
    await tester.pumpAndSettle();
    expect(find.text('Photo'), findsNothing);
    await _tapText(tester, 'Stethoscope');
    expect(vault.documents.first.icon, DocumentIcon.automatic);
    await _tapText(tester, 'Done');
    expect(vault.documents.first.icon, DocumentIcon.stethoscope);
    expect(vault.documents.first.style, RecordStyle.aadhaar);
    expect(
      find
          .byWidgetPredicate(
            (widget) => widget is IconTile &&
                widget.size == 73 &&
                widget.icon == LucideIcons.stethoscope,
          )
          .hitTestable(),
      findsOneWidget,
    );

    await _tapText(tester, 'Edit');
    await _tapText(tester, 'Change Icon');
    await _tapText(tester, 'Template default');
    await _tapText(tester, 'Done');
    expect(vault.documents.first.icon, DocumentIcon.automatic);
    expect(
      find
          .widgetWithIcon(IconTile, CupertinoIcons.person_crop_rectangle)
          .hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('image dimensions are shown before and after upload', (
    tester,
  ) async {
    final vault = _SyntheticVault()
      ..commits = 1
      ..selection = const SelectedAttachment(
        'synthetic.png',
        FileKind.png,
        655360,
        Stream.empty,
        dimensions: (width: 1200, height: 800),
      );
    await _show(tester, vault);
    await _tapText(tester, 'Aadhaar Card');
    await _tapText(tester, '+ Add');
    await _tapText(tester, 'Choose File');
    const subtitle = 'PNG · 640 KB · 1200 × 800 px';
    expect(find.text(subtitle).hitTestable(), findsOneWidget);
    await _tapText(tester, 'Add');
    expect(vault.documents.first.attachments.last.subtitle, subtitle);
    await tester.scrollUntilVisible(
      find.text(subtitle),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text(subtitle).hitTestable(), findsOneWidget);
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

  testWidgets('Unicode fields survive a failed save, retry, and rename', (
    tester,
  ) async {
    final vault = _SyntheticVault()
      ..nextSaveError = const VaultException('Save interrupted. Try again.')
      ..saveGate = Completer<void>();
    await _show(tester, vault);
    await _openEditor(tester);
    expect(find.text('Edit Document'), findsOneWidget);
    expect(find.text('•••• •••• 1234'), findsOneWidget);
    expect(find.text('0000 0000 1234'), findsNothing);

    final titleInput = find.byType(CupertinoTextField);
    await tester.enterText(titleInput, '   ');
    await _tapText(tester, 'Done');
    expect(find.text('Enter a document name.'), findsOneWidget);
    expect(vault.saves, 0);
    await tester.enterText(titleInput, 'Aadhaar Card');
    await tester.pumpAndSettle();
    await _tapText(tester, 'Add field');
    await _tapText(tester, 'Add');
    expect(find.text('Enter a field label.'), findsOneWidget);
    expect(find.text('Enter a field value.'), findsOneWidget);
    await tester.enterText(_sheetInput(0), 'Name in Hindi');
    await tester.enterText(_sheetInput(1), 'अनन्या शर्मा');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await _capture(tester, 'add-field-light');
    await _tapText(tester, 'Add');
    expect(find.text('अनन्या शर्मा'), findsOneWidget);
    expect(vault.documents.first.fields, hasLength(4));
    await _capture(tester, 'edit-document-light');

    final done = find.text('Done');
    await tester.tap(done);
    await tester.tap(done);
    await tester.pump();
    expect(vault.saves, 1);
    expect(done, findsNothing);
    await tester.binding.handlePopRoute();
    expect(find.text('Edit Document'), findsOneWidget);
    vault.saveGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Save interrupted. Try again.'), findsOneWidget);
    expect(find.text('अनन्या शर्मा'), findsOneWidget);
    await _tapText(tester, 'Retry');
    expect(find.text('Name in Hindi'), findsOneWidget);
    expect(find.text('अनन्या शर्मा'), findsOneWidget);
    final savedField = vault.documents.first.fields.last;
    final builtInId = vault.documents.first.fields.first.id;
    expect(savedField.id, isNotEmpty);

    await _tapText(tester, 'Edit');
    await _tapText(tester, 'Name');
    await tester.enterText(_sheetInput(0), 'Full name');
    await _tapText(tester, 'Save');
    await _tapText(tester, 'Name in Hindi');
    await tester.enterText(_sheetInput(0), 'हिंदी नाम');
    await tester.enterText(_sheetInput(1), 'अनन्या');
    await _tapText(tester, 'Save');
    await _tapText(tester, 'Done');
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('हिंदी नाम'), findsOneWidget);
    expect(find.text('अनन्या'), findsOneWidget);
    final document = vault.documents.first;
    expect(document.fields.first.label, 'Full name');
    expect(document.fields.first.id, builtInId);
    expect(document.fields.last.id, savedField.id);
    expect(document.tags, ['test']);
    expect(document.order, ['1', '2', '3', '4']);
    expect(document.attachments, hasLength(4));

    await _tapText(tester, 'Edit');
    await _tapText(tester, 'हिंदी नाम');
    await _tapText(tester, 'Remove Field');
    await _tapText(tester, 'Remove Field');
    await _tapText(tester, 'Done');
    expect(
      vault.documents.first.fields.any((field) => field.id == savedField.id),
      isFalse,
    );

    final editProperties = find.text('Edit Properties');
    await tester.scrollUntilVisible(editProperties, 200);
    await _tapText(tester, 'Edit Properties');
    expect(find.text('Document Properties'), findsOneWidget);
    await tester.enterText(find.byType(CupertinoTextField).last, 'Synthetic note');
    await _tapText(tester, 'Save');
    expect(vault.documents.first.notes, 'Synthetic note');
    expect(vault.documents.first.fields.first.id, builtInId);
  });

  testWidgets(
    'sheet cancellation and discarding a draft preserve saved fields',
    (tester) async {
      final vault = _SyntheticVault();
      await _show(tester, vault);
      await _openEditor(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('Details'), findsOneWidget);

      await _tapText(tester, 'Edit');
      await _tapText(tester, 'Name');
      await tester.enterText(_sheetInput(0), 'Changed name');
      await _tapText(tester, 'Cancel');
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Changed name'), findsNothing);
      await _tapText(tester, 'Add field');
      await tester.enterText(_sheetInput(0), 'Draft field');
      await tester.enterText(_sheetInput(1), 'Draft value');
      await _tapText(tester, 'Add');
      await _tapText(tester, 'Draft field');
      await _tapText(tester, 'Remove Field');
      expect(find.text('Remove field?'), findsOneWidget);
      await _tapText(tester, 'Cancel');
      expect(find.text('Edit Field'), findsOneWidget);
      await _tapText(tester, 'Remove Field');
      await _tapText(tester, 'Remove Field');
      expect(find.text('Draft field'), findsNothing);
      await tester.enterText(find.byType(CupertinoTextField), 'Draft title');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await _tapText(tester, 'Cancel');
      expect(find.text('Draft title'), findsOneWidget);
      await _tapText(tester, 'Cancel');
      await _tapText(tester, 'Discard Changes');
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Aadhaar Card'), findsOneWidget);
      expect(vault.saves, 0);

      await _tapText(tester, 'Edit');
      await _tapText(tester, 'Name');
      await _tapText(tester, 'Remove Field');
      await _tapText(tester, 'Remove Field');
      await _tapText(tester, 'Done');
      expect(
        vault.documents.first.fields.map((field) => field.label),
        isNot(contains('Name')),
      );
    },
  );

  testWidgets(
    'date input, distinct reveal targets, and privacy on background',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final vault = _SyntheticVault();
      await _show(tester, vault);
      await _openEditor(tester);
      expect(find.bySemanticsLabel(RegExp(r'1234')), findsNothing);
      await tester.tap(
        find.bySemanticsLabel('Reveal Aadhaar number').hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(find.text('0000 0000 1234'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.text('0000 0000 1234'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await _tapText(tester, 'Aadhaar number');
      expect(
        tester.widget<CupertinoTextField>(_sheetInput(1)).obscureText,
        isTrue,
      );
      await tester.tap(find.bySemanticsLabel('Reveal value').hitTestable());
      await tester.pumpAndSettle();
      expect(
        tester.widget<CupertinoTextField>(_sheetInput(1)).obscureText,
        isFalse,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(
        tester.widget<CupertinoTextField>(_sheetInput(1)).obscureText,
        isTrue,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _tapText(tester, 'Cancel');

      await _tapText(tester, 'Date of birth');
      await _tapText(tester, '14 Apr 2002');
      expect(
        tester
            .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
            .initialDateTime,
        DateTime(2002, 4, 14),
      );
      await _tapText(tester, 'Cancel');
      await _tapText(tester, 'Cancel');
      await _tapText(tester, 'Add field');
      await tester.enterText(_sheetInput(0), 'Renewal date');
      await _tapText(tester, 'Field type');
      await _tapText(tester, 'Date');
      await _tapText(tester, 'Add');
      expect(find.text('Choose a valid date.'), findsOneWidget);
      await _tapText(tester, 'Choose date');
      await _tapText(tester, 'Done');
      await _tapText(tester, 'Add');
      await _tapText(tester, 'Add field');
      await tester.enterText(_sheetInput(0), 'Backup identifier');
      await _tapText(tester, 'Field type');
      await _tapText(tester, 'Masked Text');
      await tester.enterText(_sheetInput(1), '000123');
      await _tapText(tester, 'Add');
      expect(find.text('000123'), findsNothing);
      await _tapText(tester, 'Done');
      final fields = vault.documents.first.fields;
      expect(fields[4].kind, FieldKind.date);
      expect(fields[4].value, isNotEmpty);
      expect(fields[5].kind, FieldKind.masked);
      expect(fields[5].value, '000123');
      semantics.dispose();
    },
  );

  testWidgets(
    'empty editor and field sheet fit a narrow display and keyboard',
    (tester) async {
      final vault = _SyntheticVault()..appearance = Appearance.dark;
      await _show(tester, vault, size: const Size(320, 600));
      await tester.ensureVisible(find.text('PAN Card'));
      await tester.pumpAndSettle();
      await _openEditor(tester, 'PAN Card');
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('Edit Document').hitTestable(), findsOneWidget);
      await _tapText(tester, 'Add field');
      await tester.enterText(_sheetInput(0), 'हिंदी नाम');
      await tester.enterText(_sheetInput(1), 'अनन्या शर्मा');
      tester.view.viewInsets = const FakeViewPadding(bottom: 265);
      await tester.pumpAndSettle();
      expect(tester.getRect(_sheetInput(1)).bottom, lessThanOrEqualTo(335));
      expect(tester.takeException(), isNull);
      await _capture(tester, 'add-field-dark-large-text');
      tester.view.resetViewInsets();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add'));
      await _tapText(tester, 'Add');
      await _tapText(tester, 'Done');
      expect(vault.documents[1].fields.single.value, 'अनन्या शर्मा');
    },
  );

  testWidgets(
    'reviewing a conflicting revision keeps the draft and remote metadata',
    (tester) async {
      final vault = _SyntheticVault()
        ..nextSaveError = const VaultException(
          'This item changed on another device.',
          code: 'revision_conflict',
        );
      final original = vault.documents.first;
      vault.remoteDocument = VaultDocument(
        id: original.id,
        title: 'Aadhaar on other device',
        category: original.category,
        style: original.style,
        icon: DocumentIcon.briefcase,
        fields: original.fields,
        notes: 'Note from other device',
        tags: const ['remote tag'],
        attachments: original.attachments,
        order: original.order.reversed.toList(),
        revision: 2,
      );
      await _show(tester, vault);
      await _openEditor(tester);
      await tester.enterText(
        find.byType(CupertinoTextField),
        'My revised Aadhaar',
      );
      await _tapText(tester, 'Done');
      await _tapText(tester, 'Review latest version');
      expect(
        find.text('Latest version: Aadhaar on other device'),
        findsOneWidget,
      );
      expect(find.textContaining('Aadhaar number: Hidden'), findsOneWidget);
      expect(find.textContaining('0000 0000 1234'), findsNothing);
      await _tapText(tester, 'Keep My Draft');
      await _tapText(tester, 'Done');
      final saved = vault.documents.first;
      expect(saved.title, 'My revised Aadhaar');
      expect(saved.notes, 'Note from other device');
      expect(saved.icon, DocumentIcon.briefcase);
      expect(saved.tags, ['remote tag']);
      expect(saved.order, ['4', '3', '2', '1']);
      expect(saved.revision, 3);
    },
  );

  testWidgets(
    'Inbox entry stays outside filters, and selection uses stable IDs',
    (tester) async {
      final vault = _ImportVault();
      final semantics = tester.ensureSemantics();
      await _show(tester, vault);
      await _tapText(tester, 'Filter');
      await _tapText(tester, 'Forms');
      await _tapText(tester, 'Apply');
      expect(find.text('Application Form'), findsOneWidget);
      expect(find.text('Aadhaar Card'), findsNothing);
      expect(find.text('3 files to organize'), findsOneWidget);
      await _tapText(tester, '3 files to organize');
      expect(find.text('3 files · Encrypted & uploaded'), findsOneWidget);
      expect(find.textContaining('2480 × 3508'), findsOneWidget);
      expect(find.text('Vault').hitTestable(), findsWidgets);
      await tester.longPress(find.text('Electricity bill.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await _tapText(tester, 'Scan_001.jpg');
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.bySemanticsLabel('2 selected'), findsOneWidget);
      final actions = find.byKey(const Key('inbox-actions'));
      await tester.tap(actions);
      await tester.pumpAndSettle();
      expect(find.text('Select All'), findsOneWidget);
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await _tapText(tester, 'Clear Selection');
      expect(find.text('0 selected'), findsOneWidget);
      await _tapText(tester, 'Cancel');
      await _tapText(tester, 'Organize');
      expect(find.text('0 selected'), findsOneWidget);
      semantics.dispose();
    },
  );

  testWidgets('Inbox entrance and file reveal respect reduced motion', (
    tester,
  ) async {
    final dispatcher = tester.binding.platformDispatcher;
    addTearDown(dispatcher.clearAccessibilityFeaturesTestValue);
    await _show(tester, _ImportVault());
    final tab = find.byKey(const Key('vault-tab-1'));
    final scroll = find.byKey(const Key('inbox-scroll'));

    SlideTransition entrance() => tester.widget(
      find.ancestor(of: scroll, matching: find.byType(SlideTransition)).first,
    );
    SliverFadeTransition files() => tester.widget(
      find.descendant(of: scroll, matching: find.byType(SliverFadeTransition)),
    );

    await tester.tap(tab);
    await tester.pump();
    expect(entrance().position.value.dy, greaterThan(0));
    expect(files().opacity.value, lessThan(1));

    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    await tester.pump();
    expect(entrance().position.value, Offset.zero);
    expect(files().opacity.value, 1);

    await tester.tap(find.byKey(const Key('vault-tab-0')));
    await tester.pump();
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    await tester.pump();
    await tester.tap(tab);
    await tester.pump();
    expect(entrance().position.value, Offset.zero);
    expect(files().opacity.value, 1);
  });

  testWidgets('Inbox loads the next page while scrolling', (tester) async {
    final vault = _PagedImportVault();
    await _show(tester, vault);
    await _tapText(tester, 'Inbox');
    expect(vault.pageRequests, 0);
    expect(find.text('Load more'), findsNothing);
    final scrollable = find.descendant(
      of: find.byKey(const Key('inbox-scroll')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(find.text('Inbox file 27'), 250, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(vault.pageRequests, 1);
    expect(find.text('Inbox file 27').hitTestable(), findsOneWidget);
  });

  testWidgets('Inbox shows loading, empty, and Android-only settings states', (
    tester,
  ) async {
    final vault = _ImportVault(supportsAutoImport: false, populated: false);
    await _show(tester, vault);
    await _tapText(tester, 'No files to organize');
    vault.inboxLoading = true;
    vault.notifyListeners();
    await tester.pump();
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    vault.inboxLoading = false;
    vault.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('You’re all caught up'), findsOneWidget);
    expect(find.text('Organize'), findsNothing);
    await _tapText(tester, 'Manage Auto Import');
    expect(
      find.text('Folder monitoring is available on Android'),
      findsOneWidget,
    );
  });

  testWidgets(
    'organizes through the document form and existing picker after cancellation and retry',
    (tester) async {
      final vault = _ImportVault();
      await _show(tester, vault);
      await _tapText(tester, '3 files to organize');
      await _tapText(tester, 'Organize');
      await _tapText(tester, 'Electricity bill.pdf');
      await _tapText(tester, 'Scan_001.jpg');
      await _tapText(tester, 'Organize');
      expect(find.text('Organize 2 files'), findsOneWidget);
      await _tapText(tester, 'Create new document');
      expect(find.text('Inbox attachments'), findsOneWidget);
      expect(find.text('Scan_001.jpg'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(vault.inboxCount, 3);
      expect(find.text('2 selected'), findsOneWidget);
      await _tapText(tester, 'Organize');
      await _tapText(tester, 'Create new document');
      await tester.enterText(
        find.widgetWithText(CupertinoTextField, 'Document title'),
        'Utilities',
      );
      await _tapText(tester, 'Save');
      expect(find.text('2 files added to Utilities'), findsOneWidget);
      expect(vault.inboxCount, 1);
      await _tapText(tester, 'Organize');
      await _tapText(tester, 'Insurance.pdf');
      await _tapText(tester, 'Organize');
      await _tapText(tester, 'Attach to existing document');
      await tester.enterText(
        find.byType(CupertinoSearchTextField).last,
        'Aadhaar',
      );
      await _tapText(tester, 'Aadhaar Card');
      vault.failOrganization = true;
      await _tapText(tester, 'Attach');
      expect(find.text('Upload interrupted. Try again.'), findsOneWidget);
      expect(vault.inboxCount, 1);
      await _tapText(tester, 'Aadhaar Card');
      await _tapText(tester, 'Attach');
      expect(find.text('1 file added to Aadhaar Card'), findsOneWidget);
      expect(vault.inboxCount, 0);
      expect(
        vault.documents
            .firstWhere((doc) => doc.id == 'aadhaar')
            .attachments
            .length,
        5,
      );
    },
  );

  testWidgets('Auto Import permission recovery, opt-in and paused state', (
    tester,
  ) async {
    final vault = _ImportVault()
      ..autoImport = const AutoImportStatus(
        folders: [WatchedFolder('folder', 'Documents/Kagaz', false, true)],
        activity: 'permission',
      );
    final semantics = tester.ensureSemantics();
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await _tapText(tester, 'Auto Import');
    await tester.tap(find.bySemanticsLabel('Reconnect folder'));
    await tester.pumpAndSettle();
    expect(find.text('Folder access is required.'), findsOneWidget);
    await tester.tap(find.byType(CupertinoSwitch).hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('Enable automatic uploads?'), findsOneWidget);
    await _tapText(tester, 'Enable');
    expect(vault.autoImport.enabled, isTrue);
    await tester.tap(find.byType(CupertinoSwitch).hitTestable().first);
    await tester.pumpAndSettle();
    expect(vault.autoImport.enabled, isFalse);
    semantics.dispose();
  });

  testWidgets('Sync Now works with automatic uploads off and a watched folder', (tester) async {
    final vault = _ImportVault()
      ..autoImport = const AutoImportStatus(
        activity: 'paused',
        folders: [WatchedFolder('folder', 'Documents/Kagaz', false, false)],
      );
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await _tapText(tester, 'Auto Import');
    final paused = find.text('Automatic uploads are paused. You can still sync manually.');
    await tester.scrollUntilVisible(
      paused,
      90,
      scrollable: find.descendant(
        of: find.byKey(const Key('auto-import-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(paused, findsOneWidget);
    await _tapText(tester, 'Sync Now');
    expect(vault.requests, ['sync']);
    expect(vault.autoImport.enabled, isFalse);

    vault.autoImport = const AutoImportStatus(
      activity: 'paused',
      folders: [WatchedFolder('folder', 'Documents/Kagaz', true, false)],
    );
    vault.notifyListeners();
    await tester.pumpAndSettle();
    final sync = find.ancestor(of: find.text('Sync Now'), matching: find.byType(CupertinoButton));
    expect(tester.widget<CupertinoButton>(sync).onPressed, isNull);
  });

  testWidgets('skipped files can be imported explicitly and the manual upload remains visible', (
    tester,
  ) async {
    final vault = _ImportVault();
    await _show(tester, vault);
    await _tapText(tester, 'Settings');
    await _tapText(tester, 'Auto Import');
    await tester.scrollUntilVisible(
      find.text('Import diagnostics'),
      110,
      scrollable: find.descendant(
        of: find.byKey(const Key('auto-import-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await _tapText(tester, 'Import diagnostics');
    expect(vault.requests, ['diagnostics']);
  });

  for (final (width, height) in [(390, 844), (360, 800), (320, 600)]) {
    for (final theme in [Appearance.light, Appearance.dark]) {
      testWidgets(
        'auto import reference screens ${theme.name} ${width}x$height',
        (tester) async {
          final vault = _ImportVault()..appearance = theme;
          if (width == 320) {
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
          }
          await _show(
            tester,
            vault,
            size: Size(width.toDouble(), height.toDouble()),
          );
          final tag = '${theme.name}-${width}x$height';
          await _capture(tester, 'import-vault-$tag');
          if (width == 320) {
            await tester.scrollUntilVisible(
              find.text('3 files to organize'),
              90,
              scrollable: find.descendant(
                of: find.byKey(const Key('vault-scroll')),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
                ),
              ),
            );
            await tester.pumpAndSettle();
          }
          await _tapText(tester, '3 files to organize');
          await _capture(tester, 'import-inbox-$tag');
          await _tapText(tester, 'Organize');
          if (width == 320) {
            await tester.scrollUntilVisible(
              find.text('Electricity bill.pdf'),
              85,
              scrollable: find.descendant(
                of: find.byKey(const Key('inbox-scroll')),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
                ),
              ),
            );
            await tester.pumpAndSettle();
          }
          await _tapText(tester, 'Electricity bill.pdf');
          if (width != 320) {
            await _tapText(tester, 'Scan_001.jpg');
          }
          await _tapText(tester, 'Organize');
          expect(
            find.textContaining(
              'Organize ${width == 320 ? '1 file' : '2 files'}',
            ),
            findsOneWidget,
          );
          await _capture(tester, 'import-organize-$tag');
          await tester.tapAt(const Offset(8, 55));
          await tester.pumpAndSettle();
          await _tapText(tester, 'Settings');
          if (width == 320) {
            await tester.scrollUntilVisible(
              find.text('Auto Import'),
              85,
              scrollable: find.descendant(
                of: find.byKey(const Key('settings-scroll')),
                matching: find.byWidgetPredicate(
                  (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
                ),
              ),
            );
            await tester.pumpAndSettle();
          }
          await _tapText(tester, 'Auto Import');
          expect(find.text('Automatic uploads'), findsOneWidget);
          await _capture(tester, 'import-settings-$tag');
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
