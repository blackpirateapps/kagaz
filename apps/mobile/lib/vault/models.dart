import 'dart:typed_data';

enum Category {
  identity('Identity'),
  forms('Forms'),
  signatures('Signatures'),
  other('Other');

  const Category(this.label);
  final String label;
}

enum RecordStyle { aadhaar, pan, form, signature, blank }

enum DocumentIcon {
  automatic('Template default'),
  document('Document'),
  idCard('ID card'),
  form('Form'),
  signature('Signature'),
  photo('Photo'),
  certificate('Certificate'),
  briefcase('Briefcase'),
  medical('Medical'),
  archive('Archive'),
  award('Award'),
  badgeCheck('Verified badge'),
  banknote('Banknote'),
  scan('Scan'),
  bookOpen('Book'),
  bookmark('Bookmark'),
  building2('Office building'),
  calendarDays('Calendar'),
  camera('Camera'),
  car('Car'),
  checkSquare('Checklist'),
  clipboardList('Clipboard'),
  clock('Clock'),
  cloud('Cloud'),
  code('Code'),
  coins('Coins'),
  contact('Contact card'),
  creditCard('Credit card'),
  database('Database'),
  dollarSign('Dollar'),
  fileCheck('Approved file'),
  fileKey('Key file'),
  fileLock('Locked file'),
  fileSpreadsheet('Spreadsheet'),
  files('Files'),
  fingerprint('Fingerprint'),
  flag('Flag'),
  folder('Folder'),
  gift('Gift'),
  globe('Globe'),
  graduationCap('Graduation'),
  hammer('Hammer'),
  headphones('Headphones'),
  home('Home'),
  key('Key'),
  landmark('Bank'),
  laptop('Laptop'),
  library('Library'),
  lock('Lock'),
  mail('Mail'),
  map('Map'),
  mapPin('Location pin'),
  mic('Microphone'),
  music('Music'),
  package('Package'),
  paperclip('Paperclip'),
  penTool('Pen'),
  phone('Phone'),
  pill('Medication'),
  plane('Plane'),
  printer('Printer'),
  qrCode('QR code'),
  receipt('Receipt'),
  scale('Legal scales'),
  shieldCheck('Shield'),
  shoppingBag('Shopping bag'),
  smartphone('Mobile phone'),
  stamp('Stamp'),
  star('Star'),
  stethoscope('Stethoscope'),
  sun('Sun'),
  ticket('Ticket'),
  train('Train'),
  truck('Truck'),
  umbrella('Insurance'),
  upload('Upload'),
  user('User'),
  users('People'),
  wallet('Wallet'),
  wrench('Tools');

  const DocumentIcon(this.label);
  final String label;
}

enum FieldKind {
  text('Text'),
  date('Date'),
  masked('Masked Text');

  const FieldKind(this.label);
  final String label;
}

class VaultField {
  const VaultField(
    this.label,
    this.value, [
    this.kind = FieldKind.text,
    this.id,
  ]);
  final String label;
  final String value;
  final FieldKind kind;
  final String? id;

  Map<String, Object> toJson() => {
    'label': label,
    'value': value,
    'kind': kind.name,
    'id': ?id,
  };

  factory VaultField.fromJson(Map<String, dynamic> json) => VaultField(
    json['label'] as String,
    json['value'] as String,
    FieldKind.values.byName(json['kind'] as String),
    json['id'] as String?,
  );
}

enum FileKind {
  pdf('PDF', 'application/pdf', 'pdf'),
  jpeg('JPG', 'image/jpeg', 'jpg'),
  png('PNG', 'image/png', 'png'),
  image('Image', 'image/unknown', 'img'),
  other('File', 'application/octet-stream', 'bin');

  const FileKind(this.label, this.mime, this.extension);
  final String label;
  final String mime;
  final String extension;

  bool get isImage => mime.startsWith('image/');
  bool get hasKnownSignature => this == pdf || this == jpeg || this == png;

  static FileKind fromMime(String mime) {
    final type = mime.split(';').first.trim().toLowerCase();
    for (final kind in values) {
      if (kind.mime == type) return kind;
    }
    return type.startsWith('image/') ? image : other;
  }

  static FileKind? detect(Uint8List bytes) {
    bool starts(List<int> prefix) =>
        bytes.length >= prefix.length &&
        Iterable<int>.generate(prefix.length)
            .every((i) => bytes[i] == prefix[i]);
    if (starts([37, 80, 68, 70, 45])) return pdf;
    if (starts([255, 216, 255])) return jpeg;
    if (starts([137, 80, 78, 71, 13, 10, 26, 10])) return png;
    return null;
  }
}

String formatBytes(int size) {
  if (size >= 1024 * 1024) {
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (size >= 1024) return '${(size / 1024).round()} KB';
  return '$size B';
}

typedef ImageDimensions = ({int width, int height});

String attachmentSubtitle(
  FileKind kind,
  int size,
  ImageDimensions? dimensions,
) => [
  kind.label,
  formatBytes(size),
  if (dimensions != null) '${dimensions.width} × ${dimensions.height} px',
].join(' · ');

class Attachment {
  const Attachment({
    required this.id,
    required this.label,
    required this.filename,
    required this.kind,
    required this.size,
    this.dimensions,
    this.uploadedAt,
    String? mime,
    this.revision = 1,
  }) : _mime = mime;
  final String id;
  final String label;
  final String filename;
  final FileKind kind;
  final int size;
  final ImageDimensions? dimensions;
  final DateTime? uploadedAt;
  final int revision;
  final String? _mime;
  String get mime => _mime ?? kind.mime;
  String get subtitle => attachmentSubtitle(kind, size, dimensions);

  Map<String, Object> content() => {
    'label': label,
    'filename': filename,
    'mime': mime,
    'size': size,
    if (uploadedAt case final time?) 'uploadedAt': time.millisecondsSinceEpoch,
    if (dimensions case final image?) ...{
      'width': image.width,
      'height': image.height,
    },
  };
}

class VaultDocument {
  const VaultDocument({
    required this.id,
    required this.title,
    required this.category,
    required this.style,
    this.icon = DocumentIcon.automatic,
    this.fields = const [],
    this.tags = const [],
    this.notes = '',
    this.attachments = const [],
    this.order = const [],
    this.attachmentSections = const [],
    this.attachmentSectionById = const {},
    this.revision = 0,
  });
  final String id;
  final String title;
  final Category category;
  final RecordStyle style;
  final DocumentIcon icon;
  final List<VaultField> fields;
  final List<String> tags;
  final String notes;
  final List<Attachment> attachments;
  final List<String> order;
  final List<String> attachmentSections;
  final Map<String, String> attachmentSectionById;
  final int revision;

  VaultDocument withAttachmentSections(
    List<String> sections,
    Map<String, String> assignments,
  ) => VaultDocument(
    id: id,
    title: title,
    category: category,
    style: style,
    icon: icon,
    fields: fields,
    tags: tags,
    notes: notes,
    attachments: attachments,
    order: order,
    attachmentSections: sections,
    attachmentSectionById: assignments,
    revision: revision,
  );

  Map<String, Object> content() => {
    'title': title,
    'category': category.name,
    'style': style.name,
    if (icon != DocumentIcon.automatic) 'icon': icon.name,
    'fields': fields.map((f) => f.toJson()).toList(),
    'tags': tags,
    'notes': notes,
    'order': order,
    if (attachmentSections.isNotEmpty) 'attachmentSections': attachmentSections,
    if (attachmentSectionById.isNotEmpty)
      'attachmentSectionById': attachmentSectionById,
  };
}

class VaultException implements Exception {
  const VaultException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

class TransferControl {
  bool _cancelled = false;
  bool _interrupted = false;
  bool get cancelled => _cancelled;
  Future<void> Function()? _abort;
  Future<void> Function()? _onCancel;
  void onAbort(Future<void> Function()? abort) {
    _abort = abort;
    if ((_cancelled || _interrupted) && abort != null) unawaitedAbort(abort);
  }

  void onCancel(Future<void> Function()? cancel) {
    _onCancel = cancel;
    if (_cancelled && cancel != null) unawaitedAbort(cancel);
  }

  void interrupt() {
    _interrupted = true;
    final abort = _abort;
    if (abort != null) unawaitedAbort(abort);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    interrupt();
    final cancel = _onCancel;
    if (cancel != null) unawaitedAbort(cancel);
  }

  void check() {
    if (_cancelled)
      throw const VaultException('Transfer cancelled.', code: 'cancelled');
    if (_interrupted)
      throw const VaultException(
        'Transfer paused. Unlock to resume.',
        code: 'locked',
      );
  }

  static void unawaitedAbort(Future<void> Function() abort) {
    abort().catchError((Object _) {});
  }
}

enum TransferPhase {
  encrypting('Encrypting…'),
  uploading('Uploading…'),
  finishing('Finishing…');

  const TransferPhase(this.label);
  final String label;
}
