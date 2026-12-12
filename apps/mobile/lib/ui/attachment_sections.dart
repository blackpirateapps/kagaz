import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import '../vault/models.dart';
import 'design.dart';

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

  Future<void> _editSection(String section) async {
    final action = await choices(context, section, [
      'Rename',
      'Remove Section',
    ], (item) => item);
    if (!mounted || action == null) return;
    if (action == 'Rename') {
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
    final target = await choices(
      context,
      'Move ${file.label}',
      <({String? name})>[
        const (name: null),
        for (final name in _sections) (name: name),
      ],
      (section) => section.name ?? 'Unfiled',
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
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: p.canvas,
        middle: const Text('Attachment Sections'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _saving || _conflict ? null : _save,
          child: const Text('Save'),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: pagePadding,
          children: [
            if (_error case final message?) ErrorText(message),
            if (_saving) const CupertinoActivityIndicator(),
            const SectionTitle('Sections'),
            const SizedBox(height: 8),
            Group(
              children: [
                for (final section in _sections)
                  VaultRow(
                    title: section,
                    leading: Icon(CupertinoIcons.folder, color: p.blue),
                    trailing: const Icon(CupertinoIcons.ellipsis, size: 18),
                    onTap: _saving ? null : () => _editSection(section),
                  ),
                VaultRow(
                  title: 'Add Section',
                  leading: Icon(CupertinoIcons.plus_circle, color: p.blue),
                  onTap: _saving ? null : _nameSection,
                ),
              ],
            ),
            if (_sections.isNotEmpty &&
                widget.document.attachments.isNotEmpty) ...[
              const SizedBox(height: 22),
              const SectionTitle('Assign Attachments'),
              const SizedBox(height: 8),
              Group(
                children: [
                  for (final file in widget.document.attachments)
                    VaultRow(
                      title: file.label,
                      subtitle: _assignments[file.id] ?? 'Unfiled',
                      onTap: _saving ? null : () => _move(file),
                    ),
                ],
              ),
            ],
          ],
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
