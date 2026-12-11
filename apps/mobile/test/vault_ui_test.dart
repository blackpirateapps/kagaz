import 'dart:async';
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

  int commits = 0;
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
  Future<SelectedAttachment?> pickFile() async => selection;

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
      icon: doc.icon,
      fields: doc.fields,
      attachments: [
        ...doc.attachments,
        Attachment(
          id: '5',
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
    await _tapText(tester, 'Photo');
    expect(vault.documents.first.icon, DocumentIcon.automatic);
    await _tapText(tester, 'Done');
    expect(vault.documents.first.icon, DocumentIcon.photo);
    expect(vault.documents.first.style, RecordStyle.aadhaar);
    expect(
      find
          .byWidgetPredicate(
            (widget) => widget is IconTile &&
                widget.size == 73 &&
                widget.icon == CupertinoIcons.photo,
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
}
