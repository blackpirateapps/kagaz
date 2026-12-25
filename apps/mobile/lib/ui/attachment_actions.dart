import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import '../vault/models.dart';
import 'anchored_menu.dart';
import 'attachment_thumbnail.dart';
import 'design.dart';
import 'screen_history.dart';

enum _Action { view, move, copy, rename, export, properties, delete }

const _groups = [
  [
    AnchoredMenuAction(value: _Action.view, label: 'View', icon: CupertinoIcons.eye),
    AnchoredMenuAction(value: _Action.properties, label: 'Properties', icon: CupertinoIcons.info_circle),
  ],
  [
    AnchoredMenuAction(value: _Action.move, label: 'Move…', icon: CupertinoIcons.folder),
    AnchoredMenuAction(value: _Action.copy, label: 'Copy…', icon: CupertinoIcons.doc_on_doc),
    AnchoredMenuAction(value: _Action.rename, label: 'Rename…', icon: CupertinoIcons.pencil),
    AnchoredMenuAction(value: _Action.export, label: 'Export…', icon: CupertinoIcons.share),
  ],
  [
    AnchoredMenuAction(value: _Action.delete, label: 'Delete…', icon: CupertinoIcons.trash, destructive: true),
  ],
];

class AttachmentActionRow extends StatefulWidget {
  const AttachmentActionRow({
    super.key,
    required this.driver,
    required this.document,
    required this.attachment,
    required this.onView,
    this.enabled = true,
    this.compact = false,
    this.selected,
    this.onSelect,
    this.dragHandle,
  });

  final VaultDriver driver;
  final VaultDocument document;
  final Attachment attachment;
  final VoidCallback onView;
  final bool enabled;
  final bool compact;
  final bool? selected;
  final VoidCallback? onSelect;
  final Widget? dragHandle;

  @override
  State<AttachmentActionRow> createState() => _AttachmentActionRowState();
}

class _AttachmentActionRowState extends State<AttachmentActionRow> {
  bool _busy = false;
  String? _error;

  String get _menuLabel => 'Actions for ${widget.attachment.label}';
  bool get _enabled => widget.enabled && !_busy;

  Future<void> _openMenu() async {
    if (!_enabled) return;
    final action = await showAnchoredMenu(context, label: _menuLabel, groups: _groups);
    if (mounted && action != null) await _run(action);
  }

  Future<void> _run(_Action action, {GlobalKey? destinationKey}) async {
    if (!_enabled) return;
    if (action == _Action.view) {
      widget.onView();
      return;
    }
    final driver = widget.driver;
    final document = widget.document;
    final attachment = widget.attachment;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (action) {
        case _Action.view:
          break;
        case _Action.properties:
          await Navigator.of(context).push<void>(
            CupertinoPageRoute(
              settings: resumeFrom(this, (s) => s._run(_Action.properties)),
              builder: (_) => _PropertiesPage(attachment),
            ),
          );
        case _Action.move || _Action.copy:
          final copy = action == _Action.copy;
          final key = destinationKey ?? GlobalKey();
          final target = await Navigator.of(context).push<_Target>(
            CupertinoPageRoute(
              settings: resumeWith(this, (
                action,
                key,
              ), (s, args) => s._run(args.$1, destinationKey: args.$2)),
              builder: (_) => _DestinationPage(
                key: key,
                driver: driver,
                source: document,
                attachment: attachment,
                copy: copy,
              ),
            ),
          );
          if (target != null && mounted) {
            await driver.transferAttachment(
              document, attachment, target.document, copy: copy, section: target.section,
            );
          }
        case _Action.rename:
          final label = await Navigator.of(context).push<String>(
            CupertinoPageRoute(
              settings: resumeFrom(this, (s) => s._run(_Action.rename)),
              builder: (_) => RenameAttachmentPage(attachment.label),
            ),
          );
          if (label != null && label != attachment.label && mounted) {
            await driver.rename(document.id, attachment, label);
          }
        case _Action.export:
          if (!await confirm(
            context,
            'Export readable copy?',
            'The destination will receive a readable copy outside the vault.',
            'Export',
            destructive: false,
          ) || !mounted) return;
          final file = await driver.preview(document.id, attachment);
          try {
            if (!mounted) return;
            final box = context.findRenderObject();
            final origin = box is RenderBox && box.hasSize && !box.size.isEmpty
                ? box.localToGlobal(Offset.zero) & box.size
                : null;
            await driver.export(file, attachment, origin: origin);
          } finally {
            await driver.discardPreview(file);
          }
        case _Action.delete:
          if (await confirm(
            context,
            'Delete attachment?',
            'This permanently removes the stored copy.',
            'Delete',
          ) && mounted) {
            await driver.remove(document.id, attachment.id);
          }
      }
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final attachment = widget.attachment;
    final controlSize = widget.compact ? 36.0 : 48.0;
    final selecting = widget.selected != null;
    final p = Palette(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onLongPress: _enabled && !selecting ? _openMenu : null,
                onSecondaryTap: _enabled && !selecting ? _openMenu : null,
                child: VaultRow(
                  title: attachment.label,
                  subtitle: attachment.subtitle,
                  compact: widget.compact,
                  titleSize: widget.compact ? 15 : 17,
                  padding: 6,
                  selected: widget.selected,
                  trailing: selecting
                      ? Icon(
                          widget.selected!
                              ? CupertinoIcons.check_mark_circled_solid
                              : CupertinoIcons.circle,
                          size: 22,
                          color: widget.selected! ? p.blue : p.secondary,
                        )
                      : null,
                  leading: AttachmentThumbnail(
                    key: ValueKey(attachment.id),
                    driver: widget.driver,
                    file: attachment,
                    documentId: widget.document.id,
                    fallback: fileIcon(attachment.kind),
                  ),
                  onTap: _enabled
                      ? (selecting ? widget.onSelect : widget.onView)
                      : null,
                ),
              ),
            ),
            if (_busy)
              SizedBox(
                width: controlSize,
                height: controlSize,
                child: const CupertinoActivityIndicator(),
              )
            else if (!selecting)
              OverflowMenuButton(
                label: _menuLabel,
                enabled: _enabled,
                groups: _groups,
                onSelected: _run,
                compact: widget.compact,
              ),
            ?widget.dragHandle,
            const SizedBox(width: 4),
          ],
        ),
        if (_error case final message?)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: ErrorText(message),
          ),
      ],
    );
  }
}

class _PropertiesPage extends StatelessWidget {
  const _PropertiesPage(this.attachment);

  final Attachment attachment;

  @override
  Widget build(BuildContext context) {
    final time = attachment.uploadedAt?.toLocal();
    final timestamp = time?.toIso8601String();
    return CupertinoPageScaffold(
      backgroundColor: Palette(context).canvas,
      navigationBar: const CupertinoNavigationBar(middle: Text('Properties')),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Group(
                children: [
                  VaultRow(title: 'Label', subtitle: attachment.label),
                  VaultRow(title: 'Filename', subtitle: attachment.filename),
                  VaultRow(title: 'File type', subtitle: attachment.mime),
                  VaultRow(
                    title: 'Size',
                    subtitle: formatBytes(attachment.size),
                  ),
                  if (attachment.dimensions case final dimensions?)
                    VaultRow(
                      title: 'Dimensions',
                      subtitle: '${dimensions.width} × ${dimensions.height} px',
                    ),
                  VaultRow(
                    title: 'Upload time',
                    subtitle: timestamp == null
                        ? 'Unknown'
                        : '${timestamp.substring(0, 10)} · ${timestamp.substring(11, 16)}',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Target = ({VaultDocument document, String? section});

class _DestinationPage extends StatelessWidget {
  const _DestinationPage({
    super.key,
    required this.driver,
    required this.source,
    required this.attachment,
    required this.copy,
  });

  final VaultDriver driver;
  final VaultDocument source;
  final Attachment attachment;
  final bool copy;

  Future<void> _choose(BuildContext context, VaultDocument? document) async {
    final result = await Navigator.of(context).push<_Target>(
      CupertinoPageRoute(
        settings: _destinationSection(key as GlobalKey, document?.id),
        builder: (_) => _DestinationSectionPage(
          document: document,
          verb: copy ? 'Copy' : 'Move',
          sameLocation: !copy && document?.id == source.id,
          originalSection: source.attachmentSectionById[attachment.id],
        ),
      ),
    );
    if (context.mounted && result != null) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: Palette(context).canvas,
    navigationBar: CupertinoNavigationBar(
      middle: Text(copy ? 'Copy Attachment' : 'Move Attachment'),
    ),
    child: SafeArea(
      child: ListenableBuilder(
        listenable: driver,
        builder: (context, _) {
          final documents = driver.documents.toList()
            ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
          return ReadableWidth(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Group(
                  children: [
                    VaultRow(
                      title: 'New Document',
                      leading: const Icon(CupertinoIcons.add),
                      onTap: () => _choose(context, null),
                    ),
                  ],
                ),
                if (documents.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const SectionTitle('Existing Documents'),
                  Group(
                    children: [
                      for (final document in documents)
                        VaultRow(
                          title: document.title,
                          subtitle: document.id == source.id
                              ? 'Current document'
                              : document.category.label,
                          onTap: () => _choose(context, document),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ),
  );
}

VaultScreen _destinationSection(GlobalKey key, String? id) =>
    VaultScreen.action(() {
      final context = key.currentContext;
      if (context == null) return;
      final page = context.widget as _DestinationPage;
      final document = page.driver.documents
          .where((item) => item.id == id)
          .firstOrNull;
      if (id == null || document != null) page._choose(context, document);
    });

class _DestinationSectionPage extends StatefulWidget {
  const _DestinationSectionPage({
    required this.document,
    required this.verb,
    required this.sameLocation,
    required this.originalSection,
  });

  final VaultDocument? document;
  final String verb;
  final bool sameLocation;
  final String? originalSection;

  @override
  State<_DestinationSectionPage> createState() => _DestinationSectionPageState();
}

class _DestinationSectionPageState extends State<_DestinationSectionPage> {
  final _title = TextEditingController();
  final _sectionName = TextEditingController();
  String? _section;
  bool _newSection = false;

  @override
  void initState() {
    super.initState();
    if (widget.sameLocation) _section = widget.originalSection;
  }

  @override
  void dispose() {
    _title.dispose();
    _sectionName.dispose();
    super.dispose();
  }

  void _submit(String? section) {
    final document = widget.document;
    final target = VaultDocument(
      id: document?.id ?? '',
      title: document?.title ?? _title.text.trim(),
      category: document?.category ?? Category.other,
      style: document?.style ?? RecordStyle.blank,
      icon: document?.icon ?? DocumentIcon.automatic,
      fields: document?.fields ?? const [],
      tags: document?.tags ?? const [],
      notes: document?.notes ?? '',
      attachments: document?.attachments ?? const [],
      order: document?.order ?? const [],
      attachmentSections: [
        ...?document?.attachmentSections,
        if (_newSection && section != null) section,
      ],
      attachmentSectionById: document?.attachmentSectionById ?? const {},
      revision: document?.revision ?? 0,
    );
    Navigator.pop<_Target>(context, (document: target, section: section));
  }

  @override
  Widget build(BuildContext context) {
    final document = widget.document;
    final sections = document?.attachmentSections ?? const <String>[];
    final name = _sectionName.text.trim();
    final duplicate = sections.any((section) => section.toLowerCase() == name.toLowerCase());
    final selected = _newSection ? name : _section;
    final canSubmit = (document != null || _title.text.trim().isNotEmpty) &&
        (!_newSection || (name.isNotEmpty && !duplicate)) &&
        (!widget.sameLocation || selected != widget.originalSection);
    return CupertinoPageScaffold(
      backgroundColor: Palette(context).canvas,
      navigationBar: CupertinoNavigationBar(
        middle: Text(document == null ? 'New Document' : 'Choose Section'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: canSubmit ? () => _submit(selected) : null,
          child: Text(widget.verb),
        ),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (document == null) ...[
                CupertinoTextField(
                  controller: _title,
                  placeholder: 'Document title',
                  maxLength: 160,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
              ] else
                SectionTitle(document.title),
              Group(
                children: [
                  for (final section in <String?>[null, ...sections])
                    _option(
                      section ?? 'Unfiled',
                      !_newSection && _section == section,
                      () {
                        _section = section;
                        _newSection = false;
                      },
                    ),
                  _option('New Section', _newSection, () => _newSection = true),
                ],
              ),
              if (_newSection) ...[
                const SizedBox(height: 12),
                CupertinoTextField(
                  controller: _sectionName,
                  placeholder: 'Section name',
                  maxLength: 80,
                  onChanged: (_) => setState(() {}),
                ),
                if (duplicate)
                  const ErrorText('A section already has that name.'),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(String label, bool selected, VoidCallback onTap) => Semantics(
    selected: selected,
    child: VaultRow(
      title: label,
      trailing: selected ? const Icon(CupertinoIcons.check_mark) : const SizedBox.shrink(),
      onTap: () => setState(onTap),
    ),
  );
}

class RenameAttachmentPage extends StatefulWidget {
  const RenameAttachmentPage(this.initial);
  final String initial;
  @override
  State<RenameAttachmentPage> createState() => _RenameAttachmentPageState();
}

class _RenameAttachmentPageState extends State<RenameAttachmentPage> {
  late final _name = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CupertinoPageScaffold(
    backgroundColor: Palette(context).canvas,
    navigationBar: CupertinoNavigationBar(
      middle: const Text('Rename Attachment'),
      trailing: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: _name.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
        child: const Text('Save'),
      ),
    ),
    child: SafeArea(
      child: ReadableWidth(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            CupertinoTextField(
              controller: _name,
              placeholder: 'Attachment label',
              autofocus: true,
              maxLength: 180,
              onChanged: (_) => setState(() {}),
              padding: const EdgeInsets.all(14),
            ),
          ],
        ),
      ),
    ),
  );
}
