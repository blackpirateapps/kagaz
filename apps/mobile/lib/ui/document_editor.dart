import 'dart:math';

import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/crypto.dart' show encodeBytes;
import '../vault/driver.dart';
import '../vault/models.dart';
import 'design.dart';
import 'screen_history.dart';

class DocumentEditor extends StatefulWidget {
  const DocumentEditor({
    super.key,
    required this.driver,
    required this.document,
  });

  final VaultDriver driver;
  final VaultDocument document;

  @override
  State<DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<DocumentEditor>
    with WidgetsBindingObserver {
  static const _maxFields = 40;

  late final _title = TextEditingController(text: widget.document.title);
  final _scroll = ScrollController();
  late final _initialFields = [
    for (final field in widget.document.fields)
      field.id == null
          ? VaultField(field.label, field.value, field.kind, _newFieldId())
          : field,
  ];
  late final _fields = _initialFields.toList();
  late var _version = widget.document;
  DocumentIcon? _iconDraft;
  final _revealed = <String>{};
  String? _titleError, _saveError;
  bool _busy = false, _conflict = false, _confirmingDiscard = false;

  bool get _dirty {
    if (_title.text != widget.document.title ||
        (_iconDraft ?? widget.document.icon) != widget.document.icon ||
        _fields.length != _initialFields.length) {
      return true;
    }
    for (final (index, field) in _fields.indexed) {
      final original = _initialFields[index];
      if (field.id != original.id ||
          field.label != original.label ||
          field.value != original.value ||
          field.kind != original.kind) {
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _title.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _hideFields();
  }

  void _hideFields() {
    if (_revealed.isNotEmpty) setState(_revealed.clear);
  }

  Future<void> _changeIcon() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _hideFields();
    final choice = await chooseDocumentIcon(
      context,
      _version.style,
      _iconDraft ?? _version.icon,
    );
    if (mounted && choice != null) {
      setState(() => _iconDraft = choice == _version.icon ? null : choice);
    }
  }

  Future<void> _cancel() async {
    if (_busy || _confirmingDiscard) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _hideFields();
    if (_dirty) {
      _confirmingDiscard = true;
      final discard = await confirm(
        context,
        'Discard changes?',
        'Your changes to this document will be lost.',
        'Discard Changes',
      );
      _confirmingDiscard = false;
      if (!discard || !mounted) return;
    }
    if (widget.driver.stage == VaultStage.open) Navigator.pop(context);
  }

  Future<void> _openField([VaultField? field]) async {
    if (_busy || ModalRoute.of(context)?.isCurrent != true) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _hideFields();
    final adding = field == null;
    final id = field?.id;
    final originalIndex = _initialFields.indexWhere((item) => item.id == id);
    final result = await showVaultPopup<_FieldSheetResult>(
      context: context,
      settings: resumeWith(this, (adding, id, originalIndex), (s, arguments) {
        final (adding, id, originalIndex) = arguments;
        if (adding) {
          s._openField();
        } else {
          final saved =
              s._fields.where((f) => f.id == id).firstOrNull ??
              (originalIndex >= 0 &&
                      originalIndex < s.widget.document.fields.length &&
                      s.widget.document.fields[originalIndex].id == null
                  ? s._fields[originalIndex]
                  : null);
          if (saved != null) s._openField(saved);
        }
      }),
      builder: (_) => _FieldSheet(field: field),
    );
    if (!mounted || result == null || widget.driver.stage != VaultStage.open) {
      return;
    }
    setState(() {
      if (field == null) {
        _fields.add(result.replacement!);
      } else if (result.replacement case final replacement?) {
        _fields[_fields.indexOf(field)] = replacement;
      } else {
        _fields.remove(field);
      }
    });
  }

  Future<void> _save() async {
    if (_busy || _conflict) return;
    final title = _title.text.trim();
    FocusManager.instance.primaryFocus?.unfocus();
    _hideFields();
    if (title.isEmpty) {
      setState(() => _titleError = 'Enter a document name.');
      _scroll.jumpTo(0);
      return;
    }

    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      await widget.driver.save(
        VaultDocument(
          id: _version.id,
          title: title,
          category: _version.category,
          style: _version.style,
          icon: _iconDraft ?? _version.icon,
          fields: List.unmodifiable(_fields),
          tags: _version.tags,
          notes: _version.notes,
          attachments: _version.attachments,
          order: _version.order,
          attachmentSections: _version.attachmentSections,
          attachmentSectionById: _version.attachmentSectionById,
          revision: _version.revision,
        ),
      );
      if (mounted && widget.driver.stage == VaultStage.open) {
        Navigator.pop(context);
      }
    } on VaultException catch (error) {
      if (mounted) {
        setState(() {
          _saveError = error.message;
          _conflict = error.code == 'revision_conflict';
        });
        _scroll.jumpTo(0);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewLatest() async {
    if (_busy) return;
    _hideFields();
    setState(() => _busy = true);
    try {
      await widget.driver.refresh();
      if (!mounted || widget.driver.stage != VaultStage.open) return;
      final latest = widget.driver.documents
          .where((doc) => doc.id == _version.id)
          .firstOrNull;
      if (latest == null) {
        setState(
          () => _saveError = 'This document was removed on another device.',
        );
        return;
      }
      setState(() => _busy = false);
      final keep = await confirm(
        context,
        'Latest version: ${latest.title}',
        [
          if (_iconDraft != null) 'Icon: ${latest.icon.label}',
          for (final field in latest.fields)
            '${field.label}: ${field.kind == FieldKind.masked ? 'Hidden' : field.value}',
        ].join('\n'),
        'Keep My Draft',
        destructive: false,
      );
      if (keep && mounted) {
        setState(() {
          _version = latest;
          _conflict = false;
          _saveError = null;
        });
      }
    } on VaultException catch (error) {
      if (mounted) setState(() => _saveError = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final (icon, tone) = recordIcon(
      _version.style,
      _iconDraft ?? _version.icon,
    );
    return PopScope<void>(
      canPop: !_busy && !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _hideFields();
        } else {
          _cancel();
        }
      },
      child: CupertinoPageScaffold(
        backgroundColor: p.canvas,
        navigationBar: CupertinoNavigationBar(
          backgroundColor: p.canvas,
          border: null,
          automaticallyImplyLeading: false,
          leading: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size.square(44),
            onPressed: _busy ? null : _cancel,
            child: const Text('Cancel'),
          ),
          middle: const Text('Edit Document'),
          trailing: _busy
              ? Semantics(
                  label: 'Working',
                  child: const SizedBox.square(
                    dimension: 44,
                    child: CupertinoActivityIndicator(),
                  ),
                )
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size.square(44),
                  onPressed: _conflict ? null : _save,
                  child: const Text(
                    'Done',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
        ),
        child: SafeArea(
          child: ReadableWidth(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (_saveError case final error?) ...[
                  ErrorText(error),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size.square(44),
                      onPressed: _busy
                          ? null
                          : (_conflict ? _reviewLatest : _save),
                      child: Text(
                        _conflict ? 'Review latest version' : 'Retry',
                      ),
                    ),
                  ),
                ],
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: _busy ? null : _changeIcon,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconTile(icon, tone, size: 74),
                          const SizedBox(width: 12),
                          const Flexible(child: Text('Change Icon')),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 17),
                _EditorInput(
                  label: 'Document name',
                  strongLabel: true,
                  error: _titleError,
                  child: _EditorTextField(
                    controller: _title,
                    maxLength: 160,
                    enabled: !_busy,
                    outlined: false,
                    onChanged: (_) => setState(() => _titleError = null),
                  ),
                ),
                const SizedBox(height: 22),
                const Padding(
                  padding: EdgeInsetsDirectional.only(start: 3),
                  child: SectionTitle('Fields'),
                ),
                const SizedBox(height: 10),
                Group(
                  children: [
                    for (final field in _fields)
                      _EditorFieldRow(
                        key: ValueKey(field.id),
                        field: field,
                        showAadhaarSuffix:
                            _version.style == RecordStyle.aadhaar,
                        revealed: _revealed.contains(field.id),
                        edit: _busy ? null : () => _openField(field),
                        toggle: _busy
                            ? null
                            : () => setState(() {
                                final id = field.id!;
                                if (!_revealed.remove(id)) _revealed.add(id);
                              }),
                      ),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      minimumSize: const Size.fromHeight(50),
                      onPressed: _busy || _fields.length >= _maxFields
                          ? null
                          : _openField,
                      child: const Row(
                        children: [
                          Icon(CupertinoIcons.add, size: 21),
                          SizedBox(width: 12),
                          Expanded(child: Text('Add field')),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditorFieldRow extends StatelessWidget {
  const _EditorFieldRow({
    super.key,
    required this.field,
    required this.showAadhaarSuffix,
    required this.revealed,
    required this.edit,
    required this.toggle,
  });

  static final _aadhaarNumber = RegExp(r'^[0-9]{4} ?[0-9]{4} ?[0-9]{4}$');

  final VaultField field;
  final bool showAadhaarSuffix, revealed;
  final VoidCallback? edit, toggle;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final masked = field.kind == FieldKind.masked;
    final hidden = masked && !revealed;
    final showSuffix =
        hidden &&
        showAadhaarSuffix &&
        field.label.toLowerCase() == 'aadhaar number' &&
        _aadhaarNumber.hasMatch(field.value);
    final value = showSuffix
        ? '•••• •••• ${field.value.substring(field.value.length - 4)}'
        : hidden
        ? 'Tap to reveal'
        : field.value.isEmpty
        ? '—'
        : field.value;

    return Row(
      children: [
        Expanded(
          child: CupertinoButton(
            padding: EdgeInsetsDirectional.fromSTEB(15, 9, masked ? 0 : 15, 9),
            minimumSize: const Size.fromHeight(58),
            onPressed: edit,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        field.label,
                        style: TextStyle(fontSize: 14, color: p.secondary),
                      ),
                      const SizedBox(height: 2),
                      Semantics(
                        label: showSuffix ? 'Hidden' : null,
                        excludeSemantics: showSuffix,
                        child: Text(
                          value,
                          style: TextStyle(fontSize: 17, color: p.label),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!masked) ...[
                  const SizedBox(width: 8),
                  Icon(
                    CupertinoIcons.chevron_forward,
                    size: 15,
                    color: p.chevron,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (masked)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 5),
            child: _RevealButton(
              label: field.label,
              revealed: revealed,
              onPressed: toggle,
            ),
          ),
      ],
    );
  }
}

typedef _FieldSheetResult = ({VaultField? replacement});

class _FieldSheet extends StatefulWidget {
  const _FieldSheet({required this.field});

  final VaultField? field;

  @override
  State<_FieldSheet> createState() => _FieldSheetState();
}

class _FieldSheetState extends State<_FieldSheet> with WidgetsBindingObserver {
  late final _label = TextEditingController(text: widget.field?.label);
  late final _value = TextEditingController(text: widget.field?.value);
  late var _kind = widget.field?.kind ?? FieldKind.text;
  final _labelKey = GlobalKey(), _valueKey = GlobalKey();
  String? _labelError, _valueError;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _label.dispose();
    _value.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _hideValue();
  }

  void _hideValue() {
    if (_revealed) setState(() => _revealed = false);
  }

  void _submit() {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final label = _label.text.trim();
    final value = _value.text;
    setState(() {
      _labelError = label.isEmpty ? 'Enter a field label.' : null;
      _valueError = _kind == FieldKind.date
          ? (_parseDate(value) == null ? 'Choose a valid date.' : null)
          : (value.trim().isEmpty ? 'Enter a field value.' : null);
    });
    if (_labelError != null || _valueError != null) {
      final key = _labelError != null ? _labelKey : _valueKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (key.currentContext case final input?) {
          Scrollable.ensureVisible(
            input,
            duration: const Duration(milliseconds: 180),
          );
        }
      });
      return;
    }
    Navigator.pop<_FieldSheetResult>(context, (
      replacement: VaultField(
        label,
        value,
        _kind,
        widget.field?.id ?? _newFieldId(),
      ),
    ));
  }

  Future<void> _chooseType() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _hideValue();
    final kind = await choices(
      context,
      'Field type',
      FieldKind.values,
      (kind) => kind.label,
    );
    if (!mounted || kind == null) return;
    setState(() {
      _kind = kind;
      _valueError = null;
    });
  }

  Future<void> _chooseDate() async {
    FocusManager.instance.primaryFocus?.unfocus();
    var date = _parseDate(_value.text) ?? DateTime.now();
    final selected = await showVaultPopup<DateTime>(
      context: context,
      builder: (context) => VaultSheet(
        title: 'Choose Date',
        action: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(44),
          onPressed: () => Navigator.pop(context, date),
          child: const Text('Done'),
        ),
        body: SizedBox(
          height: 205,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.date,
            initialDateTime: date,
            maximumYear: 9999,
            onDateTimeChanged: (value) => date = value,
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _value.text =
          '${selected.day} ${_months[selected.month - 1].substring(0, 3)} ${selected.year}';
      _valueError = null;
    });
  }

  Future<void> _remove() async {
    FocusManager.instance.primaryFocus?.unfocus();
    _hideValue();
    final remove = await confirm(
      context,
      'Remove field?',
      'This field will be removed from the draft.',
      'Remove Field',
    );
    if (remove && mounted) {
      Navigator.pop<_FieldSheetResult>(context, (replacement: null));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final adding = widget.field == null;
    final masked = _kind == FieldKind.masked;
    return PopScope<_FieldSheetResult>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _hideValue();
      },
      child: VaultSheet(
        title: adding ? 'Add Field' : 'Edit Field',
        heightFactor: .56,
        backgroundColor: p.tab,
        action: CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size.square(44),
          onPressed: _submit,
          child: Text(
            adding ? 'Add' : 'Save',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _EditorInput(
              key: _labelKey,
              label: 'Label',
              error: _labelError,
              child: _EditorTextField(
                controller: _label,
                maxLength: 100,
                onChanged: (_) {
                  if (_labelError != null) setState(() => _labelError = null);
                },
              ),
            ),
            const SizedBox(height: 16),
            _EditorInput(
              key: _valueKey,
              label: 'Value',
              error: _valueError,
              child: _kind == FieldKind.date
                  ? _SheetRow(
                      title: _parseDate(_value.text) != null
                          ? _value.text
                          : 'Choose date',
                      onPressed: _chooseDate,
                    )
                  : _EditorTextField(
                      controller: _value,
                      maxLength: 800,
                      maxLines: masked ? 1 : 4,
                      obscured: masked && !_revealed,
                      sensitive: masked,
                      suffix: masked
                          ? _RevealButton(
                              label: 'value',
                              revealed: _revealed,
                              onPressed: () =>
                                  setState(() => _revealed = !_revealed),
                            )
                          : null,
                      onChanged: (_) {
                        if (_valueError != null) {
                          setState(() => _valueError = null);
                        }
                      },
                    ),
            ),
            const SizedBox(height: 21),
            _SheetRow(
              title: 'Field type',
              value: _kind.label,
              onPressed: _chooseType,
            ),
            if (!adding) ...[
              const SizedBox(height: 16),
              CupertinoButton(
                minimumSize: const Size.square(44),
                onPressed: _remove,
                child: Text('Remove Field', style: TextStyle(color: p.danger)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EditorInput extends StatelessWidget {
  const _EditorInput({
    super.key,
    required this.label,
    required this.child,
    this.error,
    this.strongLabel = false,
  });

  final String label;
  final String? error;
  final Widget child;
  final bool strongLabel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 17,
            fontWeight: strongLabel ? FontWeight.w600 : FontWeight.w400,
            color: Palette(context).secondary,
          ),
        ),
      ),
      const SizedBox(height: 8),
      Semantics(label: label, child: child),
      if (error case final message?) ErrorText(message),
    ],
  );
}

class _EditorTextField extends StatelessWidget {
  const _EditorTextField({
    required this.controller,
    required this.maxLength,
    this.onChanged,
    this.enabled = true,
    this.outlined = true,
    this.maxLines = 1,
    this.obscured = false,
    this.sensitive = false,
    this.suffix,
  });

  final TextEditingController controller;
  final int maxLength, maxLines;
  final ValueChanged<String>? onChanged;
  final bool enabled, outlined, obscured, sensitive;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: CupertinoTextField(
      controller: controller,
      onChanged: onChanged,
      enabled: enabled,
      minLines: 1,
      maxLines: maxLines,
      maxLength: maxLength,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: _inputDecoration(context, outlined: outlined),
      obscureText: obscured,
      autocorrect: !sensitive,
      enableSuggestions: !sensitive,
      enableIMEPersonalizedLearning: false,
      keyboardType: maxLines > 1 ? TextInputType.multiline : TextInputType.text,
      suffix: suffix,
      suffixMode: OverlayVisibilityMode.always,
    ),
  );
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.title, required this.onPressed, this.value});

  final String title;
  final String? value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return DecoratedBox(
      decoration: _inputDecoration(context),
      child: CupertinoButton(
        minimumSize: const Size.fromHeight(44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onPressed: onPressed,
        child: Row(
          children: [
            Expanded(
              child: Text(title, style: TextStyle(color: p.label)),
            ),
            if (value case final text?) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  textAlign: TextAlign.end,
                  style: TextStyle(color: p.secondary),
                ),
              ),
            ],
            const SizedBox(width: 8),
            Icon(CupertinoIcons.chevron_forward, size: 15, color: p.chevron),
          ],
        ),
      ),
    );
  }
}

class _RevealButton extends StatelessWidget {
  const _RevealButton({
    required this.label,
    required this.revealed,
    required this.onPressed,
  });

  final String label;
  final bool revealed;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${revealed ? 'Hide' : 'Reveal'} $label',
    child: CupertinoButton(
      minimumSize: const Size.square(44),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      child: Icon(
        revealed ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
        size: 24,
      ),
    ),
  );
}

BoxDecoration _inputDecoration(BuildContext context, {bool outlined = true}) {
  final p = Palette(context);
  return BoxDecoration(
    color: p.surface,
    borderRadius: BorderRadius.circular(12),
    border: outlined ? Border.all(color: p.separator, width: .8) : null,
  );
}

String _newFieldId() {
  final random = Random.secure();
  return encodeBytes(List.generate(16, (_) => random.nextInt(256)));
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
final _namedDate = RegExp(r'^(\d{1,2}) ([A-Za-z]+) (\d{1,4})$');
final _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _parseDate(String text) {
  final input = text.trim();
  final int year, month, day;
  if (_isoDate.firstMatch(input) case final match?) {
    year = int.parse(match[1]!);
    month = int.parse(match[2]!);
    day = int.parse(match[3]!);
  } else if (_namedDate.firstMatch(input) case final match?) {
    year = int.parse(match[3]!);
    day = int.parse(match[1]!);
    final name = match[2]!.toLowerCase();
    month =
        _months.indexWhere((month) {
          final full = month.toLowerCase();
          return full == name || full.substring(0, 3) == name;
        }) +
        1;
  } else {
    return null;
  }
  final date = DateTime(year, month, day);
  return year > 0 && date.year == year && date.month == month && date.day == day
      ? date
      : null;
}
