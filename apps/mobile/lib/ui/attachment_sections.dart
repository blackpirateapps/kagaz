import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import '../vault/models.dart';
import 'anchored_menu.dart';
import 'design.dart';

Future<({String? name})?> pickAttachmentSection(
  BuildContext context,
  String title,
  Map<String?, int> counts, {
  ({String? name})? current,
}) => showVaultPopup<({String? name})>(
  context: context,
  semanticsDismissible: true,
  builder: (context) {
    final p = Palette(context);
    return CupertinoActionSheet(
      title: Text(title),
      actions: [
        for (final entry in counts.entries)
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(context, (name: entry.key)),
            child: Semantics(
              selected: current == null ? null : current.name == entry.key,
              child: Row(
                children: [
                  Icon(
                    entry.key == null
                        ? CupertinoIcons.tray
                        : CupertinoIcons.folder,
                    color: p.blue,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.key ?? 'Unfiled'),
                        Text(
                          fileCount(entry.value),
                          style: TextStyle(fontSize: 14, color: p.secondary),
                        ),
                      ],
                    ),
                  ),
                  if (current != null && current.name == entry.key) ...[
                    const SizedBox(width: 8),
                    Icon(CupertinoIcons.checkmark, color: p.blue, size: 18),
                  ],
                ],
              ),
            ),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    );
  },
);

enum _SectionAction { rename, remove }

class AttachmentSectionsPage extends StatefulWidget {
  const AttachmentSectionsPage({
    super.key,
    required this.driver,
    required this.document,
  });

  final VaultDriver driver;
  final VaultDocument document;

  @override
  State<AttachmentSectionsPage> createState() => _AttachmentSectionsPageState();
}

class _AttachmentSectionsPageState extends State<AttachmentSectionsPage> {
  late final _sections = widget.document.attachmentSections.toList();
  late final _assignments = Map.of(widget.document.attachmentSectionById);
  bool _saving = false;
  bool _conflict = false;
  String? _error;

  Map<String?, int> get _fileCounts {
    final counts = <String?, int>{
      null: 0,
      for (final name in _sections) name: 0,
    };
    for (final file in widget.document.attachments) {
      final section = _assignments[file.id];
      counts.update(counts.containsKey(section) ? section : null, (n) => n + 1);
    }
    return counts;
  }

  Future<void> _nameSection([String? previous]) async {
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (_) => _SectionNameDialog(
        previous: previous,
        usedNames: {
          'unfiled',
          ..._sections
              .where((name) => name != previous)
              .map((name) => name.toLowerCase()),
        },
      ),
    );
    if (!mounted || name == null || name == previous) return;
    setState(() {
      if (previous == null) {
        _sections.add(name);
      } else {
        _sections[_sections.indexOf(previous)] = name;
        _assignments.updateAll(
          (_, section) => section == previous ? name : section,
        );
      }
    });
  }

  Future<void> _editSection(BuildContext anchor, String section) async {
    final action = await showAnchoredMenu<_SectionAction>(
      anchor,
      label: 'Actions for $section',
      groups: const [
        [
          AnchoredMenuAction(
            value: _SectionAction.rename,
            label: 'Rename',
            icon: CupertinoIcons.pencil,
          ),
        ],
        [
          AnchoredMenuAction(
            value: _SectionAction.remove,
            label: 'Remove Section',
            icon: CupertinoIcons.trash,
            destructive: true,
          ),
        ],
      ],
    );
    if (!mounted || action == null) return;
    if (action == _SectionAction.rename) {
      await _nameSection(section);
      return;
    }
    final remove = await confirm(
      context,
      'Remove section?',
      'Its attachments will move to Unfiled.',
      'Remove Section',
    );
    if (!mounted || !remove) return;
    setState(() {
      _sections.remove(section);
      _assignments.removeWhere((_, name) => name == section);
    });
  }

  Future<void> _move(Attachment file) async {
    final target = await pickAttachmentSection(
      context,
      'Move ${file.label}',
      _fileCounts,
      current: (name: _assignments[file.id]),
    );
    if (!mounted || target == null) return;
    setState(() {
      if (target.name case final name?) {
        _assignments[file.id] = name;
      } else {
        _assignments.remove(file.id);
      }
    });
  }

  Future<void> _save() async {
    final doc = widget.document;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.driver.save(
        VaultDocument(
          id: doc.id,
          title: doc.title,
          category: doc.category,
          style: doc.style,
          icon: doc.icon,
          fields: doc.fields,
          tags: doc.tags,
          notes: doc.notes,
          order: doc.order,
          attachments: doc.attachments,
          attachmentSections: List.of(_sections),
          attachmentSectionById: Map.of(_assignments),
          revision: doc.revision,
        ),
      );
      if (mounted && widget.driver.stage == VaultStage.open) {
        Navigator.pop(context);
      }
    } on VaultException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _conflict = error.code == 'revision_conflict';
        _error = _conflict
            ? 'This document changed. Go back to review the latest sections.'
            : error.message;
      });
      if (_conflict) await widget.driver.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final counts = _fileCounts;
    final editable = !_saving && !_conflict;
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: p.canvas,
        border: null,
        previousPageTitle: 'Details',
        trailing: CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size.square(44),
          onPressed: editable ? _save : null,
          child: const Text('Save'),
        ),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Semantics(
                header: true,
                child: Text(
                  'Attachment Sections',
                  style: TextStyle(
                    color: p.label,
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (_error case final message?) ErrorText(message),
              if (_saving)
                Semantics(
                  label: 'Saving attachment sections',
                  liveRegion: true,
                  child: const CupertinoActivityIndicator(),
                ),
              const SizedBox(height: 20),
              const SectionTitle('Sections'),
              const SizedBox(height: 8),
              Group(
                indent: 48,
                children: [
                  for (final section in _sections)
                    Builder(
                      builder: (anchor) => VaultRow(
                        title: section,
                        subtitle: fileCount(counts[section]!),
                        leading: Icon(CupertinoIcons.folder, color: p.blue),
                        trailing: Icon(
                          CupertinoIcons.ellipsis,
                          color: p.secondary,
                          size: 20,
                        ),
                        onTap: editable
                            ? () => _editSection(anchor, section)
                            : null,
                      ),
                    ),
                  VaultRow(
                    title: 'Add Section',
                    leading: Icon(CupertinoIcons.plus_circle, color: p.blue),
                    onTap: editable ? _nameSection : null,
                  ),
                ],
              ),
              if (_sections.isNotEmpty &&
                  widget.document.attachments.isNotEmpty) ...[
                const SizedBox(height: 22),
                const SectionTitle('Assign Attachments'),
                const SizedBox(height: 8),
                Group(
                  indent: 48,
                  children: [
                    for (final file in widget.document.attachments)
                      VaultRow(
                        title: file.label,
                        subtitle: _assignments[file.id] ?? 'Unfiled',
                        leading: Icon(switch (file.kind) {
                          FileKind.pdf => CupertinoIcons.doc_text,
                          FileKind.other => CupertinoIcons.doc,
                          _ => CupertinoIcons.photo,
                        }, color: p.secondary),
                        onTap: editable ? () => _move(file) : null,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionNameDialog extends StatefulWidget {
  const _SectionNameDialog({required this.previous, required this.usedNames});

  final String? previous;
  final Set<String> usedNames;

  @override
  State<_SectionNameDialog> createState() => _SectionNameDialogState();
}

class _SectionNameDialogState extends State<_SectionNameDialog> {
  late final _name = TextEditingController(text: widget.previous);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final duplicate = widget.usedNames.contains(name.toLowerCase());
    final enabled = name.isNotEmpty && !duplicate;
    return CupertinoAlertDialog(
      title: Text(widget.previous == null ? 'Add Section' : 'Rename Section'),
      content: Column(
        children: [
          const SizedBox(height: 12),
          CupertinoTextField(
            controller: _name,
            autofocus: true,
            placeholder: 'Section name',
            maxLength: 80,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (enabled) Navigator.pop(context, name);
            },
          ),
          if (duplicate) const Text('Choose a different section name.'),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: enabled ? () => Navigator.pop(context, name) : null,
          child: const Text('Done'),
        ),
      ],
    );
  }
}
