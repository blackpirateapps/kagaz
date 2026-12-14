import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/api.dart';
import 'package:kagaz/vault/crypto.dart';
import 'package:kagaz/vault/driver.dart';
import 'package:kagaz/vault/models.dart';
import 'package:kagaz/vault/platform.dart';
import 'package:kagaz/vault/repository.dart';
import 'package:sodium/sodium_sumo.dart';

class _DocumentApi extends VaultApi {
  _DocumentApi() : super('https://vault.test');

  late Json row;
  late Json patch;
  final attachments = <String, Json>{};

  @override
  Stream<Json> pages(String route) async* {
    if (route == 'documents') yield row;
    if (route == 'documents/${row['id']}/attachments') {
      yield* Stream.fromIterable(attachments.values);
    }
  }

  @override
  Future<Json> json(String method, String route, [Json? payload]) async {
    if (method == 'POST' && route == 'documents') {
      return row = {...payload!, 'revision': 1};
    }
    final attachmentRoute = 'documents/${row['id']}/attachments';
    if (method == 'POST' && route == attachmentRoute) {
      return attachments[payload!['id'] as String] = {
        ...payload,
        'revision': 1,
        'state': 'committed',
      };
    }
    if (method == 'PATCH' && route.startsWith('$attachmentRoute/')) {
      final id = route.split('/').last;
      final previous = attachments[id]!;
      expect(payload!['expectedRevision'], previous['revision']);
      return attachments[id] = {
        ...previous,
        'metadata': payload['metadata'],
        'revision': (previous['revision'] as int) + 1,
      };
    }
    expect((method, route), ('PATCH', 'documents/${row['id']}'));
    patch = payload!;
    expect(patch['expectedRevision'], row['revision']);
    return row = {
      ...row,
      'details': patch['details'],
      'revision': (row['revision'] as int) + 1,
    };
  }
}

class _AttachmentDevice extends DeviceServices {
  _AttachmentDevice(this.directory);

  final Directory directory;

  @override
  Future<Directory> storage() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late VaultCrypto crypto;
  const context = CryptoContext('vault-123', 'document-456', 'attachment-789');
  setUpAll(() async => crypto = VaultCrypto(await SodiumSumoInit.init()));

  test('canonical associated data and encrypted record identity', () {
    final key = crypto.key();
    addTearDown(key.dispose);
    final aad = context.aad('attachment-metadata');
    expect(
      utf8.decode(aad),
      '["kagaz",1,"attachment-metadata","vault-123","document-456","attachment-789"]',
    );
    final fixtureKey = crypto.importKey(
      Uint8List.fromList(List.generate(32, (index) => index)),
    );
    addTearDown(fixtureKey.dispose);
    // Independently generated with libsodium and nonce bytes 0 through 23.
    const fixture =
        'AAECAwQFBgcICQoLDA0ODxAREhMUFRYX5eBjHvK34YwJZmC8pDzcyC81UYiPo3PJAsWfRkt2O3Nd_r7RzQ_K4RQ';
    expect(crypto.openJson(fixtureKey, fixture, aad), {
      'label': 'Front dry-run',
    });
    final data = crypto.sealJson(key, {'label': 'Front scan'}, aad);
    expect(crypto.openJson(key, data, aad), {'label': 'Front scan'});
    expect(
      () => crypto.openJson(
        key,
        data,
        const CryptoContext(
          'vault-123',
          'document-456',
          'swapped',
        ).aad('attachment-metadata'),
      ),
      throwsA(isA<SodiumException>()),
    );
    final corrupt = decodeBytes(data);
    corrupt[corrupt.length - 1] ^= 1;
    expect(
      () => crypto.openJson(key, encodeBytes(corrupt), aad),
      throwsA(isA<SodiumException>()),
    );
  });

  test('encrypted document updates round-trip stable IDs, Unicode, and custom icons', () async {
    final api = _DocumentApi();
    addTearDown(api.dispose);
    final repo = VaultRepository(
      api,
      crypto,
      DeviceServices(),
      'test-vault',
      crypto.key(),
    );
    addTearDown(repo.close);

    final older = await repo.save(
      const VaultDocument(
        id: '',
        title: 'Aadhaar Card',
        category: Category.identity,
        style: RecordStyle.aadhaar,
        fields: [VaultField('Name', 'Ananya Sharma')],
      ),
    );
    expect(older.fields.single.id, isNull);
    expect(older.icon, DocumentIcon.automatic);

    final fieldId = crypto.id();
    await repo.save(
      VaultDocument(
        id: older.id,
        title: older.title,
        category: older.category,
        style: older.style,
        icon: DocumentIcon.stethoscope,
        revision: older.revision,
        fields: [
          ...older.fields,
          VaultField('हिंदी नाम', 'अनन्या शर्मा', FieldKind.text, fieldId),
        ],
      ),
    );

    expect(api.patch.keys, unorderedEquals(['details', 'expectedRevision']));
    expect(api.patch['details'], isNot(contains(fieldId)));
    expect(api.patch['details'], isNot(contains('अनन्या शर्मा')));
    final reopened = (await repo.load()).single;
    expect(reopened.icon, DocumentIcon.stethoscope);
    expect(reopened.style, RecordStyle.aadhaar);
    expect(reopened.fields.first.label, 'Name');
    expect(reopened.fields.last.toJson(), {
      'label': 'हिंदी नाम',
      'value': 'अनन्या शर्मा',
      'kind': 'text',
      'id': fieldId,
    });
  });

  test(
    'image dimensions are read locally and survive encrypted upload and rename',
    () async {
      final api = _DocumentApi();
      addTearDown(api.dispose);
      final directory = await Directory.systemTemp.createTemp(
        'kagaz-dimensions-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final vaultKey = crypto.key();
      final repo = VaultRepository(
        api,
        crypto,
        _AttachmentDevice(directory),
        'test-vault',
        vaultKey,
      );
      addTearDown(repo.close);

      final doc = await repo.save(
        const VaultDocument(
          id: '',
          title: 'Image samples',
          category: Category.other,
          style: RecordStyle.blank,
        ),
      );
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAcAAAAFAQMAAACzVGSbAAAAA1BMVEX/AAAZ4gk3AAAAC0lEQVQI12NggAEAAAoAAef42voAAAAASUVORK5CYII=',
      );
      final jpeg = base64Decode(
        '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/wAALCAADAAsBAREA/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/9oACAEBAAA/AI6H/9k=',
      );
      final uploadDates = <String, DateTime>{};
      for (final (bytes, kind, dimensions) in [
        (png, FileKind.png, (width: 7, height: 5)),
        (jpeg, FileKind.jpeg, (width: 11, height: 3)),
      ]) {
        final selection = await SelectedAttachment.inspect(
          'image.${kind.extension}',
          kind,
          bytes.length,
          () => Stream.value(bytes),
        );
        expect(selection.dimensions, dimensions);
        final uploaded = await repo.attach(
          doc.id,
          selection,
          'Image',
          TransferControl(),
          (_) {},
        );
        expect(uploaded.dimensions, dimensions);
        expect(uploaded.uploadedAt, isNotNull);
        uploadDates[kind.label] = uploaded.uploadedAt!;
        expect(api.attachments[uploaded.id]!.keys, isNot(contains('width')));
        expect(api.attachments[uploaded.id]!.keys, isNot(contains('height')));
        expect(api.attachments[uploaded.id]!.keys, isNot(contains('uploadedAt')));
        final renamed = await repo.rename(doc.id, uploaded, kind.label);
        expect(renamed.dimensions, dimensions);
        expect(renamed.uploadedAt, uploaded.uploadedAt);
      }
      await repo.attach(
        doc.id,
        SelectedAttachment(
          'older.png',
          FileKind.png,
          png.length,
          () => Stream.value(png),
        ),
        'Older image',
        TransferControl(),
        (_) {},
      );
      final reopened = (await repo.load()).single;
      for (final attachment in reopened.attachments) {
        if (uploadDates[attachment.label] case final expected?) {
          expect(attachment.uploadedAt, expected);
        }
      }
      expect(
        {
          for (final attachment in reopened.attachments)
            attachment.label: attachment.dimensions,
        },
        {
          'PNG': (width: 7, height: 5),
          'JPG': (width: 11, height: 3),
          'Older image': null,
        },
      );
    },
  );

  test('moving within a document saves the new section and assignment', () async {
    final api = _DocumentApi();
    addTearDown(api.dispose);
    final directory = await Directory.systemTemp.createTemp('kagaz-section-');
    addTearDown(() => directory.delete(recursive: true));
    final repo = VaultRepository(
      api, crypto, _AttachmentDevice(directory), 'test-vault', crypto.key(),
    );
    addTearDown(repo.close);
    final created = await repo.save(const VaultDocument(
      id: '',
      title: 'Receipt',
      category: Category.other,
      style: RecordStyle.blank,
    ));
    await repo.attach(
      created.id,
      SelectedAttachment('receipt.pdf', FileKind.pdf, 5,
          () => Stream.value(utf8.encode('%PDF-'))),
      'Receipt',
      TransferControl(),
      (_) {},
    );
    final source = (await repo.load()).single;
    final attachment = source.attachments.single;
    final destination = VaultDocument(
      id: source.id,
      title: source.title,
      category: source.category,
      style: source.style,
      attachments: source.attachments,
      revision: source.revision,
      attachmentSections: const ['Archive'],
    );
    final updated = (await repo.transferAttachment(
      source, attachment, destination, copy: false, section: 'Archive',
    )).single;
    expect(updated.attachmentSections, ['Archive']);
    expect(updated.attachmentSectionById, {attachment.id: 'Archive'});
    expect(updated.attachments.single.uploadedAt, attachment.uploadedAt);
    final reopened = (await repo.load()).single;
    expect(reopened.attachmentSectionById, {attachment.id: 'Archive'});
    expect(api.attachments, hasLength(1));
  });

  test('password change and recovery rewrap the same vault key', () async {
    final vault = crypto.key(), recovery = crypto.key();
    addTearDown(vault.dispose);
    addTearDown(recovery.dispose);
    const context = CryptoContext('independent-vault');
    const old = '  old passphrase  ';
    const next = 'correct recovery new passphrase';
    final before = await crypto.passwordEnvelope(old, vault, context, 1);
    final after = await crypto.passwordEnvelope(next, vault, context, 2);
    final envelope = crypto.wrap(recovery, vault, context.aad('recovery-key'));
    final code = crypto.recoveryCode(recovery);
    final unlocked = await crypto.unlockPassword(next, after, context);
    addTearDown(unlocked.dispose);
    final recovered = crypto.unlockRecovery(code, envelope, context);
    addTearDown(recovered.dispose);
    expect(unlocked.extractBytes(), vault.extractBytes());
    expect(recovered.extractBytes(), vault.extractBytes());
    expect(crypto.recoveryCode(recovery), code);
    final wrongCode = code.replaceRange(
      code.length - 1,
      code.length,
      code.endsWith('A') ? 'B' : 'A',
    );
    expect(
      () => crypto.parseRecovery(wrongCode),
      throwsA(isA<VaultException>()),
    );
    await expectLater(
      crypto.unlockPassword(old, after, context),
      throwsA(isA<VaultException>()),
    );
    await expectLater(
      crypto.unlockPassword(old.trim(), before, context),
      throwsA(isA<VaultException>()),
    );
    expect(
      () => PasswordEnvelope.fromJson({...before.toJson(), 'mem': 10000000000}),
      throwsFormatException,
    );
    final changed = PasswordEnvelope.fromJson({
      ...before.toJson(),
      'revision': 2,
    });
    await expectLater(
      crypto.unlockPassword(old, changed, context),
      throwsA(isA<VaultException>()),
    );
  });

  test(
    'secretstream authenticates every frame and rejects incomplete files',
    () async {
      final dir = await Directory.systemTemp.createTemp('kagaz-crypto-');
      addTearDown(() => dir.delete(recursive: true));
      final key = crypto.key(), wrongKey = crypto.key();
      addTearDown(key.dispose);
      addTearDown(wrongKey.dispose);
      final input = Uint8List(VaultCrypto.frameSize + 109)
        ..setRange(0, 5, utf8.encode('%PDF-'));
      final file = File('${dir.path}/cipher');
      final staging = File('${dir.path}/preview.partial');
      final attachment = Attachment(
        id: 'attachment-789',
        label: 'Fixture',
        filename: 'fixture.pdf',
        kind: FileKind.pdf,
        size: input.length,
      );
      await crypto.encryptFile(
        Stream.value(input),
        file,
        key,
        context,
        input.length,
        TransferControl(),
      );
      final ciphertext = await file.readAsBytes();
      expect(ciphertext.sublist(0, 4), VaultCrypto.magic);
      await crypto.decryptFile(
        file.openRead(),
        staging,
        key,
        context,
        attachment,
        () {},
      );
      expect(await staging.readAsBytes(), input);
      await staging.delete();

      final tampered = Uint8List.fromList(ciphertext);
      tampered[40] ^= 1;
      final badLength = Uint8List.fromList(ciphertext)..[28] = 0xff;
      for (final bad in [
        tampered,
        ciphertext.sublist(0, ciphertext.length - 21),
        ciphertext.sublist(0, ciphertext.length - 1),
        Uint8List.fromList([...ciphertext, 0]),
        badLength,
      ]) {
        await expectLater(
          crypto.decryptFile(
            Stream.value(bad),
            staging,
            key,
            context,
            attachment,
            () {},
          ),
          throwsA(
            anyOf(
              isA<SodiumException>(),
              isA<FormatException>(),
              isA<StreamClosedEarlyException>(),
            ),
          ),
        );
        expect(await staging.exists(), false);
      }
      await expectLater(
        crypto.decryptFile(
          file.openRead(),
          staging,
          wrongKey,
          context,
          attachment,
          () {},
        ),
        throwsA(isA<SodiumException>()),
      );
      expect(await staging.exists(), false);
      await expectLater(
        crypto.decryptFile(
          file.openRead(),
          staging,
          key,
          const CryptoContext('wrong'),
          attachment,
          () {},
        ),
        throwsA(isA<SodiumException>()),
      );
      expect(await staging.exists(), false);
    },
  );
}
