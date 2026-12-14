import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/ui/attachment_actions.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/models.dart';

class _AttachmentActionsDriver extends VaultDriver {
  _AttachmentActionsDriver(this.document);

  final VaultDocument document;
  ({VaultDocument document, String? section, bool copy})? target;

  @override
  List<VaultDocument> get documents => [document];

  @override
  Future<void> transferAttachment(
    VaultDocument source,
    Attachment attachment,
    VaultDocument destination, {
    required bool copy,
    String? section,
  }) async {
    expect(source.id, document.id);
    expect(attachment.id, document.attachments.single.id);
    target = (document: destination, section: section, copy: copy);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('long press opens properties and overflow moves to a new section', (
    tester,
  ) async {
    final attachment = Attachment(
      id: 'file',
      label: 'Receipt PDF',
      filename: 'receipt.pdf',
      kind: FileKind.pdf,
      size: 1024,
      uploadedAt: DateTime(2031, 5, 6, 12, 34),
    );
    final document = VaultDocument(
      id: 'doc',
      title: 'Receipts',
      category: Category.other,
      style: RecordStyle.blank,
      attachments: [attachment],
      revision: 1,
    );
    final driver = _AttachmentActionsDriver(document);
    addTearDown(driver.dispose);
    await tester.pumpWidget(CupertinoApp(
      home: CupertinoPageScaffold(
        child: Align(
          alignment: Alignment.topCenter,
          child: AttachmentActionRow(
            driver: driver,
            document: document,
            attachment: attachment,
            onView: () {},
          ),
        ),
      ),
    ));

    Future<void> tapText(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tester.longPress(find.text('Receipt PDF'));
    await tester.pumpAndSettle();
    await tapText('Properties');
    expect(find.text('Upload time'), findsOneWidget);
    expect(find.text('2031-05-06 · 12:34'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
    await tester.pumpAndSettle();
    await tapText('Move…');
    await tapText('Receipts');
    await tapText('New Section');
    await tester.enterText(find.byType(CupertinoTextField), 'Archive');
    await tester.pumpAndSettle();
    await tapText('Move');

    final target = driver.target!;
    expect(target.document.id, document.id);
    expect(target.document.attachmentSections, ['Archive']);
    expect(target.section, 'Archive');
    expect(target.copy, isFalse);
    expect(tester.takeException(), isNull);
  });
}
