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
  medical('Medical');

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
  png('PNG', 'image/png', 'png');

  const FileKind(this.label, this.mime, this.extension);
  final String label;
  final String mime;
  final String extension;

  static FileKind detect(Uint8List bytes) {
    bool starts(List<int> prefix) =>
        bytes.length >= prefix.length &&
        Iterable<int>.generate(prefix.length)
            .every((i) => bytes[i] == prefix[i]);
    if (starts([37, 80, 68, 70, 45])) return pdf;
    if (starts([255, 216, 255])) return jpeg;
    if (starts([137, 80, 78, 71, 13, 10, 26, 10])) return png;
    throw const VaultException('Choose a PDF, JPEG, or PNG file.');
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
    this.revision = 1,
  });
  final String id;
  final String label;
  final String filename;
  final FileKind kind;
  final int size;
  final ImageDimensions? dimensions;
  final int revision;
  String get subtitle => attachmentSubtitle(kind, size, dimensions);

  Map<String, Object> content() => {
    'label': label,
    'filename': filename,
    'mime': kind.mime,
    'size': size,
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
  final int revision;

  Map<String, Object> content() => {
    'title': title,
    'category': category.name,
    'style': style.name,
    if (icon != DocumentIcon.automatic) 'icon': icon.name,
    'fields': fields.map((f) => f.toJson()).toList(),
    'tags': tags,
    'notes': notes,
    'order': order,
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
