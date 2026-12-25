import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../vault/driver.dart';
import '../vault/models.dart';
import '../vault/import_models.dart';
import '../vault/platform.dart';
import 'anchored_menu.dart';
import 'attachment_actions.dart';
import 'attachment_sections.dart';
import 'design.dart';
import 'document_editor.dart';
import 'screen_history.dart';

enum _FileFilter {
  pdf('PDF', CupertinoIcons.doc_text),
  images('Images', CupertinoIcons.photo),
  other('Other', CupertinoIcons.doc);

  const _FileFilter(this.label, this.icon);
  final String label;
  final IconData icon;

  static _FileFilter fromKind(FileKind kind) => switch (kind) {
    FileKind.pdf => pdf,
    FileKind.other => other,
    _ => images,
  };
}

enum _DocumentSort {
  titleAscending('Title A–Z'),
  titleDescending('Title Z–A'),
  category('Category'),
  attachmentCount('Most attachments');

  const _DocumentSort(this.label);
  final String label;

  int compare(VaultDocument a, VaultDocument b) {
    final titleOrder = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    final primary = switch (this) {
      titleAscending => titleOrder,
      titleDescending => -titleOrder,
      category => a.category.label.compareTo(b.category.label),
      attachmentCount => b.attachments.length.compareTo(a.attachments.length),
    };
    if (primary != 0) return primary;
    return titleOrder == 0 ? a.id.compareTo(b.id) : titleOrder;
  }
}

enum _AttachmentFilter {
  any('Any attachment count'),
  withFiles('With attachments'),
  withoutFiles('Without attachments');

  const _AttachmentFilter(this.label);
  final String label;
}

typedef _DocumentFilters = ({
  Category? category,
  String? tag,
  _AttachmentFilter attachments,
});

const _DocumentFilters _allDocuments = (
  category: null,
  tag: null,
  attachments: _AttachmentFilter.any,
);

bool _matchesDocument(
  VaultDocument doc,
  _DocumentFilters filters,
  String query,
) {
  if (filters.category case final category? when doc.category != category) {
    return false;
  }
  if (filters.tag case final tag? when !doc.tags.contains(tag)) return false;
  if (filters.attachments == _AttachmentFilter.withFiles &&
      doc.attachments.isEmpty) {
    return false;
  }
  if (filters.attachments == _AttachmentFilter.withoutFiles &&
      doc.attachments.isNotEmpty) {
    return false;
  }
  return query.isEmpty ||
      [
        doc.title,
        doc.category.label,
        ...doc.tags,
        ...doc.attachments.map((attachment) => attachment.label),
      ].any((value) => value.toLowerCase().contains(query));
}

class VaultList extends StatefulWidget {
  const VaultList({
    super.key,
    required this.driver,
    this.openInbox,
    this.location,
    this.active = true,
  });
  final VaultHomeLocation? location;
  final VoidCallback? openInbox;
  final bool active;
  final VaultDriver driver;
  @override
  State<VaultList> createState() => _VaultListState();
}

class _VaultListState extends State<VaultList> {
  final _search = TextEditingController();
  _DocumentFilters _filters = _allDocuments;
  _DocumentSort _sort = _DocumentSort.titleAscending;
  late final _location = widget.location ?? VaultHomeLocation();

  bool _usesDetailPane(double width) =>
      width >= (MediaQuery.textScalerOf(context).scale(16) > 22 ? 980 : 810);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void details(String id) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_usesDetailPane(context.size!.width)) {
      setState(() {
        if (_location.documentId != id) _location.pane = DocumentLocation();
        _location.documentId = id;
      });
    } else {
      Navigator.of(context).push(documentRoute(widget.driver, id));
    }
  }

  Future<void> _refresh() async {
    try {
      await widget.driver.refresh();
    } on VaultException {
      // The Vault list displays the sync error.
    }
  }

  Future<void> add() async {
    final id = await Navigator.of(context).push<String>(
      CupertinoPageRoute(
        settings: resumeFrom(this, (s) => s.add()),
        builder: (_) => DocumentForm(driver: widget.driver),
      ),
    );
    if (mounted && id != null) details(id);
  }

  Future<void> _sortDocuments() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final selected = await choices(
      context,
      'Sort Documents',
      _DocumentSort.values,
      (option) => option.label,
    );
    if (mounted && selected != null) setState(() => _sort = selected);
  }

  Future<void> _filterDocuments(List<VaultDocument> documents) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final tags = {
      for (final doc in documents) ...doc.tags,
      ?_filters.tag,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selected = await Navigator.of(context).push<_DocumentFilters>(
      CupertinoPageRoute(
        settings: resumeFrom(
          this,
          (s) => s._filterDocuments(s.widget.driver.documents),
        ),
        builder: (_) => _DocumentFilterPage(
          _filters,
          tags,
          widget.driver,
          _search.text.trim().toLowerCase(),
        ),
      ),
    );
    if (mounted && selected != null) setState(() => _filters = selected);
  }

  Widget _searchField(Palette p, {required bool desktop}) =>
      CupertinoSearchTextField(
        controller: _search,
        placeholder: 'Search documents',
        backgroundColor: desktop ? p.sidebar : p.input,
        borderRadius: BorderRadius.circular(desktop ? 8 : 13),
        placeholderStyle: TextStyle(color: p.secondary),
        itemColor: p.secondary,
        style: TextStyle(fontSize: desktop ? 14 : 17, color: p.label),
        padding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: desktop ? 8 : 11,
        ),
        onChanged: (_) => setState(() {}),
      );

  Widget _desktopListHeader(
    Palette p,
    List<VaultDocument> documents,
    int activeFilters,
  ) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: p.separator)),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 11),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Documents',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: p.label,
                    ),
                  ),
                ),
              ),
              DesktopToolbarButton(
                'Refresh vault',
                CupertinoIcons.arrow_clockwise,
                _refresh,
              ),
              DesktopToolbarButton(
                'New document',
                CupertinoIcons.add,
                add,
                active: true,
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(child: _searchField(p, desktop: true)),
              const SizedBox(width: 4),
              DesktopToolbarButton(
                activeFilters == 0 ? 'Filter' : 'Filter ($activeFilters)',
                CupertinoIcons.line_horizontal_3_decrease,
                () => _filterDocuments(documents),
                active: activeFilters > 0,
              ),
              DesktopToolbarButton(
                'Sort · ${_sort.label}',
                CupertinoIcons.arrow_up_arrow_down,
                _sortDocuments,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _compactListHeader(
    Palette p,
    List<VaultDocument> documents,
    int activeFilters,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _RoundAction('Lock vault', CupertinoIcons.lock, widget.driver.lock),
          _RoundAction('New document', CupertinoIcons.add, add),
        ],
      ),
      const SizedBox(height: 8),
      Semantics(
        header: true,
        child: Text(
          'Vault',
          style: TextStyle(
            fontSize: 40,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.6,
            color: p.label,
          ),
        ),
      ),
      const SizedBox(height: 14),
      _searchField(p, desktop: false),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          _DocumentListAction(
            activeFilters == 0 ? 'Filter' : 'Filter ($activeFilters)',
            CupertinoIcons.line_horizontal_3_decrease,
            () => _filterDocuments(documents),
            active: activeFilters > 0,
          ),
          _DocumentListAction(
            'Sort',
            CupertinoIcons.arrow_up_arrow_down,
            _sortDocuments,
            value: _sort.label,
          ),
        ],
      ),
      const SizedBox(height: 18),
    ],
  );

  Widget _documentRow(
    VaultDocument doc,
    String? selected, {
    required bool desktop,
  }) {
    final (icon, tone) = recordIcon(doc.style, doc.icon);
    final count = doc.attachments.length;
    return VaultRow(
      key: ValueKey(doc.id),
      selected: selected == null ? null : selected == doc.id,
      compact: desktop,
      title: doc.title,
      titleSize: desktop ? 15 : 18,
      padding: desktop ? 8 : 13,
      subtitle: '$count ${count == 1 ? 'attachment' : 'attachments'}',
      leading: IconTile(icon, tone, size: desktop ? 34 : 52),
      onTap: () => details(doc.id),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.driver,
    builder: (context, _) {
      final driver = widget.driver;
      final p = Palette(context);
      final query = _search.text.trim().toLowerCase();
      final documents = driver.documents;
      final activeFilters = [
        _filters.category,
        _filters.tag,
        if (_filters.attachments != _AttachmentFilter.any) _filters.attachments,
      ].nonNulls.length;
      final visible =
          documents
              .where((doc) => _matchesDocument(doc, _filters, query))
              .toList()
            ..sort(_sort.compare);
      return LayoutBuilder(
        builder: (context, constraints) {
          final split = _usesDetailPane(constraints.maxWidth);
          final desktop = MediaQuery.sizeOf(context).width >= wideWindowWidth;
          final selected =
              split &&
                  widget.active &&
                  documents.any((doc) => doc.id == _location.documentId)
              ? _location.documentId
              : null;
          return Row(
            children: [
              SizedBox(
                width: split
                    ? (constraints.maxWidth * .28).clamp(280, 340)
                    : constraints.maxWidth,
                child: ColoredBox(
                  color: desktop ? p.listBackground : p.canvas,
                  child: ReadableWidth(
                    maxWidth: 840,
                    child: SafeArea(
                      bottom: false,
                      child: Column(
                        children: [
                          if (desktop)
                            _desktopListHeader(p, documents, activeFilters),
                          Expanded(
                            key: const ValueKey('vault-list-body'),
                            child: CustomScrollView(
                              key: const Key('vault-scroll'),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              slivers: [
                                CupertinoSliverRefreshControl(
                                  onRefresh: _refresh,
                                ),
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(
                                    desktop ? 8 : 16,
                                    8,
                                    desktop ? 8 : 16,
                                    0,
                                  ),
                                  sliver: SliverList.list(
                                    children: [
                                      if (!desktop)
                                        _compactListHeader(
                                          p,
                                          documents,
                                          activeFilters,
                                        ),
                                      if (driver.syncError
                                          case final message?) ...[
                                        ErrorText(message),
                                        CupertinoButton(
                                          onPressed: _refresh,
                                          child: const Text('Retry sync'),
                                        ),
                                      ],
                                      if (widget.openInbox
                                          case final openInbox?) ...[
                                        InboxEntry(
                                          count: driver.inboxCount,
                                          onTap: openInbox,
                                        ),
                                        const SizedBox(height: 5),
                                      ],
                                      if (visible.isNotEmpty && !desktop)
                                        Group(
                                          indent: 70,
                                          children: [
                                            for (final doc in visible)
                                              _documentRow(
                                                doc,
                                                selected,
                                                desktop: false,
                                              ),
                                          ],
                                        )
                                      else if (visible.isEmpty)
                                        if (driver.loading)
                                          const Padding(
                                            padding: EdgeInsets.all(24),
                                            child: CupertinoActivityIndicator(),
                                          )
                                        else if (query.isNotEmpty ||
                                            activeFilters > 0)
                                          const Notice(
                                            'No matching documents',
                                            'Try a different search or clear a filter.',
                                            icon: CupertinoIcons.search,
                                          )
                                        else if (driver.syncError == null)
                                          Group(
                                            children: [
                                              const Notice(
                                                'Your vault is empty',
                                                'Add a document to start organizing your files.',
                                                icon:
                                                    CupertinoIcons.lock_shield,
                                              ),
                                              CupertinoButton(
                                                onPressed: add,
                                                child: const Text(
                                                  'New Document',
                                                ),
                                              ),
                                            ],
                                          ),
                                    ],
                                  ),
                                ),
                                if (desktop)
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      0,
                                      8,
                                      16,
                                    ),
                                    sliver: SliverList.builder(
                                      itemCount: visible.length,
                                      itemBuilder: (context, index) =>
                                          _documentRow(
                                            visible[index],
                                            selected,
                                            desktop: true,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (split) ...[
                ColoredBox(
                  color: p.separator,
                  child: const SizedBox(width: 1, height: double.infinity),
                ),
                Expanded(
                  child: selected == null
                      ? ColoredBox(
                          color: p.documentBackground,
                          child: const Center(
                            child: ReadableWidth(
                              maxWidth: 380,
                              child: SingleChildScrollView(
                                child: Notice(
                                  'Select a document',
                                  'Choose a document to view its details and attachments.',
                                  icon: CupertinoIcons.doc_text,
                                ),
                              ),
                            ),
                          ),
                        )
                      : DocumentDetails(
                          key: _location.pane.key,
                          location: _location.pane,
                          driver: driver,
                          documentId: selected,
                          onClose: () =>
                              setState(() => _location.documentId = null),
                        ),
                ),
              ],
            ],
          );
        },
      );
    },
  );
}

class _DocumentListAction extends StatelessWidget {
  const _DocumentListAction(
    this.label,
    this.icon,
    this.onTap, {
    this.active = false,
    this.value,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return Semantics(
      value: value,
      child: CupertinoButton(
        minimumSize: const Size(0, 44),
        borderRadius: BorderRadius.circular(22),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        color: active ? p.blueTint : p.input,
        onPressed: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: active ? p.blue : p.secondary),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: active ? p.blue : p.label)),
          ],
        ),
      ),
    );
  }
}

class _DocumentFilterPage extends StatefulWidget {
  const _DocumentFilterPage(this.initial, this.tags, this.driver, this.query);

  final _DocumentFilters initial;
  final List<String> tags;
  final VaultDriver driver;
  final String query;

  @override
  State<_DocumentFilterPage> createState() => _DocumentFilterPageState();
}

class _DocumentFilterPageState extends State<_DocumentFilterPage> {
  late _DocumentFilters _draft = widget.initial;

  IconData _categoryIcon(Category? category) => switch (category) {
    null => CupertinoIcons.square_grid_2x2,
    Category.identity => CupertinoIcons.person_crop_circle,
    Category.forms => CupertinoIcons.doc_text,
    Category.signatures => CupertinoIcons.pencil,
    Category.other => CupertinoIcons.folder,
  };

  IconData _attachmentIcon(_AttachmentFilter filter) => switch (filter) {
    _AttachmentFilter.any => CupertinoIcons.doc_on_doc,
    _AttachmentFilter.withFiles => CupertinoIcons.paperclip,
    _AttachmentFilter.withoutFiles => CupertinoIcons.doc,
  };

  Widget _pill(String label, IconData icon, bool selected, VoidCallback onTap) {
    final p = Palette(context);
    final color = selected ? p.blue : p.label;
    return Semantics(
      selected: selected,
      child: CupertinoButton(
        borderRadius: BorderRadius.circular(30),
        minimumSize: const Size.square(44),
        color: selected ? p.blueTint : p.surface,
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        onPressed: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(selected ? CupertinoIcons.check_mark : icon, size: 17),
            const SizedBox(width: 7),
            Flexible(child: Text(label, style: const TextStyle(fontSize: 15))),
          ],
        ),
      ),
    );
  }

  Widget _attachmentOption(_AttachmentFilter option) {
    final p = Palette(context);
    final selected = _draft.attachments == option;
    return Semantics(
      selected: selected,
      child: VaultRow(
        title: option.label,
        titleSize: 16,
        leading: IconTile(_attachmentIcon(option), TileTone.blue, size: 34),
        trailing: Icon(
          selected
              ? CupertinoIcons.check_mark_circled_solid
              : CupertinoIcons.circle,
          color: selected ? p.blue : p.chevron,
          size: 22,
        ),
        onTap: () => setState(
          () => _draft = (
            category: _draft.category,
            tag: _draft.tag,
            attachments: option,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      child: ReadableWidth(
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  CupertinoSliverNavigationBar(
                    largeTitle: const Text('Filters'),
                    backgroundColor: p.canvas.withValues(alpha: .87),
                    border: null,
                    trailing: CupertinoButton(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      minimumSize: const Size.square(44),
                      onPressed: _draft == _allDocuments
                          ? null
                          : () => setState(() => _draft = _allDocuments),
                      child: const Text('Clear'),
                    ),
                  ),
                  SliverSafeArea(
                    top: false,
                    bottom: false,
                    sliver: SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      sliver: SliverList.list(
                        children: [
                          const SectionTitle('Category'),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final category in <Category?>[
                                null,
                                ...Category.values,
                              ])
                                _pill(
                                  category?.label ?? 'All categories',
                                  _categoryIcon(category),
                                  _draft.category == category,
                                  () => setState(
                                    () => _draft = (
                                      category: category,
                                      tag: _draft.tag,
                                      attachments: _draft.attachments,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          const SectionTitle('Attachments'),
                          const SizedBox(height: 10),
                          Group(
                            indent: 61,
                            children: [
                              for (final option in _AttachmentFilter.values)
                                _attachmentOption(option),
                            ],
                          ),
                          if (widget.tags.isNotEmpty) ...[
                            const SizedBox(height: 24),
                            const SectionTitle('Tag'),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final tag in <String?>[
                                  null,
                                  ...widget.tags,
                                ])
                                  _pill(
                                    tag ?? 'All tags',
                                    CupertinoIcons.tag,
                                    _draft.tag == tag,
                                    () => setState(
                                      () => _draft = (
                                        category: _draft.category,
                                        tag: tag,
                                        attachments: _draft.attachments,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: p.surface,
                border: Border(
                  top: BorderSide(
                    width: 1 / MediaQuery.devicePixelRatioOf(context),
                    color: p.separator,
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 9, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListenableBuilder(
                      listenable: widget.driver,
                      builder: (context, _) {
                        final count = widget.driver.documents
                            .where(
                              (doc) =>
                                  _matchesDocument(doc, _draft, widget.query),
                            )
                            .length;
                        return Semantics(
                          liveRegion: true,
                          child: Text(
                            '$count matching ${count == 1 ? 'document' : 'documents'}',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 14, color: p.secondary),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    CupertinoButton.filled(
                      foregroundColor: p.dark
                          ? p.canvas
                          : CupertinoColors.white,
                      borderRadius: BorderRadius.circular(28),
                      minimumSize: const Size.fromHeight(48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      onPressed: () => Navigator.pop(context, _draft),
                      child: const Text(
                        'Apply',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction(this.label, this.icon, this.onPressed);
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return Semantics(
      label: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size.square(44),
        onPressed: onPressed,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: p.blueTint, shape: BoxShape.circle),
          child: Icon(icon, color: p.blue, size: 24),
        ),
      ),
    );
  }
}

Route<void> documentRoute(VaultDriver driver, String id) {
  final location = DocumentLocation();
  Widget page(VaultDriver driver) => DocumentDetails(
    key: location.key,
    location: location,
    driver: driver,
    documentId: id,
  );
  return CupertinoPageRoute(
    settings: VaultScreen(page),
    builder: (_) => page(driver),
  );
}

VaultScreen _addScreen(String id) => VaultScreen(
  (driver) => AddAttachment(driver: driver, documentId: id),
  sheet: true,
);

VaultScreen _recordScreen(
  String id,
  Widget Function(VaultDriver, VaultDocument) build,
) => VaultScreen((driver) {
  final doc = driver.documents.where((doc) => doc.id == id).firstOrNull;
  return doc == null ? null : build(driver, doc);
});

VaultScreen _editorScreen(String id, GlobalKey key) => _recordScreen(
  id,
  (driver, doc) => DocumentEditor(key: key, driver: driver, document: doc),
);

class DocumentDetails extends StatefulWidget {
  const DocumentDetails({
    super.key,
    required this.driver,
    required this.documentId,
    this.onClose,
    this.location,
  });
  final VaultDriver driver;
  final String documentId;
  final VoidCallback? onClose;
  final DocumentLocation? location;
  @override
  State<DocumentDetails> createState() => _DocumentDetailsState();
}

typedef _SectionMove = ({
  Map<String, String?> previous,
  String? destination,
  bool createdSection,
});

class _DocumentDetailsState extends State<DocumentDetails>
    with WidgetsBindingObserver {
  final _revealed = <int>{};
  _FileFilter? _fileFilter;
  final _sectionAnchors = <String?, GlobalKey>{};
  String? _error;
  String? _copyStatus;
  Timer? _copyTimer;
  bool _working = false;
  final _selectedAttachments = <String>{};
  bool _selectingAttachments = false;
  bool _draggingAttachments = false;
  bool _savingSections = false;
  _SectionMove? _lastSectionMove;
  String? _sectionError;

  VaultDriver get driver => widget.driver;
  VaultDocument? get _document =>
      driver.documents.where((doc) => doc.id == widget.documentId).firstOrNull;

  bool get _supportsAttachmentDrag => switch (defaultTargetPlatform) {
    TargetPlatform.linux ||
    TargetPlatform.macOS ||
    TargetPlatform.windows => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _copyTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _revealed.isNotEmpty) {
      setState(_revealed.clear);
    }
  }

  void _close() {
    if (widget.onClose case final close?) {
      close();
    } else {
      Navigator.pop(context);
    }
  }

  void hideFields() {
    if (_revealed.isNotEmpty) setState(_revealed.clear);
  }

  Future<void> copyValue(String value) async {
    var message = 'Copied to clipboard';
    try {
      if (await DeviceServices.copyDocumentValue(value)) return;
    } on PlatformException {
      message = 'Could not copy to clipboard';
    }
    if (!mounted) return;
    _copyTimer?.cancel();
    setState(() => _copyStatus = message);
    _copyTimer = Timer(const Duration(seconds: 2), () {
      setState(() => _copyStatus = null);
    });
  }

  Future<void> act(Future<void> Function() operation) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await operation();
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _manageSections(VaultDocument doc) async {
    hideFields();
    await Navigator.of(context).push<void>(
      CupertinoPageRoute(
        settings: _recordScreen(
          doc.id,
          (d, item) => AttachmentSectionsPage(driver: d, document: item),
        ),
        builder: (_) => AttachmentSectionsPage(driver: driver, document: doc),
      ),
    );
  }

  Future<void> _jumpToSection(Map<String?, List<Attachment>> groups) async {
    final target = await pickAttachmentSection(
      context,
      'Jump to Section',
      groups.map((name, files) => MapEntry(name, files.length)),
    );
    if (!mounted || target == null) return;
    final anchor = _sectionAnchors[target.name]?.currentContext;
    if (anchor != null && anchor.mounted) {
      await Scrollable.ensureVisible(
        anchor,
        alignment: .04,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        curve: Curves.easeInOut,
      );
    }
  }

  Set<String> _selectedIn(VaultDocument doc) => {
    for (final file in doc.attachments)
      if (_selectedAttachments.contains(file.id)) file.id,
  };

  void _cancelAttachmentSelection() => setState(() {
    _selectingAttachments = false;
    _selectedAttachments.clear();
    _sectionError = null;
  });

  Future<void> _pickSectionForSelection(VaultDocument doc) async {
    final selected = _selectedIn(doc);
    if (selected.isEmpty) return;
    hideFields();
    final counts =
        attachmentSectionCounts(
          doc.attachments,
          doc.attachmentSections,
          doc.attachmentSectionById,
        )..removeWhere(
          (section, _) =>
              selected.every((id) => doc.attachmentSectionById[id] == section),
        );
    final destination = await pickAttachmentSection(
      context,
      'Move ${fileCount(selected.length)} to Section',
      counts,
      allowNewSection: true,
    );
    if (!mounted || destination == null) return;
    if (destination.create) {
      final name = await promptAttachmentSectionName(
        context,
        _document?.attachmentSections ?? doc.attachmentSections,
      );
      if (mounted && name != null) {
        await _moveAttachments(selected, name, createSection: true);
      }
    } else {
      await _moveAttachments(selected, destination.name);
    }
  }

  Future<void> _moveAttachments(
    Iterable<String> ids,
    String? destination, {
    bool createSection = false,
  }) async {
    final doc = _document;
    if (doc == null || _working) return;
    final sections = doc.attachmentSections.toList();
    if (createSection && destination != null) {
      if (sections.any(
        (name) => name.toLowerCase() == destination.toLowerCase(),
      )) {
        setState(
          () => _sectionError = 'A section with that name already exists.',
        );
        return;
      }
      sections.add(destination);
    } else if (destination != null && !sections.contains(destination)) {
      setState(() => _sectionError = 'That section is no longer available.');
      return;
    }
    final available = doc.attachments.map((file) => file.id).toSet();
    if (!available.containsAll(ids)) {
      setState(
        () => _sectionError =
            'Some files are no longer available. Review your selection.',
      );
      return;
    }
    final previous = {
      for (final id in ids)
        if (doc.attachmentSectionById[id] != destination)
          id: doc.attachmentSectionById[id],
    };
    if (previous.isEmpty) return;
    final assignments = Map.of(doc.attachmentSectionById);
    for (final id in previous.keys) {
      if (destination == null) {
        assignments.remove(id);
      } else {
        assignments[id] = destination;
      }
    }
    await _saveSectionChange(
      doc.withAttachmentSections(sections, assignments),
      () {
        _lastSectionMove = (
          previous: previous,
          destination: destination,
          createdSection: createSection,
        );
        _selectedAttachments.removeAll(ids);
        _selectingAttachments = _selectedAttachments.isNotEmpty;
      },
    );
  }

  Future<void> _undoSectionMove(_SectionMove move) async {
    final doc = _document;
    if (doc == null || _working) return;
    final available = doc.attachments.map((file) => file.id).toSet();
    final sections = doc.attachmentSections.toList();
    final assignments = Map.of(doc.attachmentSectionById);
    for (final entry in move.previous.entries) {
      final previous = entry.value;
      if (!available.contains(entry.key) ||
          assignments[entry.key] != move.destination ||
          (previous != null && !sections.contains(previous))) {
        setState(() {
          _lastSectionMove = null;
          _sectionError = 'These files or sections changed. The move can no longer be undone.';
        });
        return;
      }
      if (previous == null) {
        assignments.remove(entry.key);
      } else {
        assignments[entry.key] = previous;
      }
    }
    if (move.createdSection && !assignments.containsValue(move.destination)) {
      sections.remove(move.destination);
    }
    await _saveSectionChange(
      doc.withAttachmentSections(sections, assignments),
      () => _lastSectionMove = null,
    );
  }

  Future<void> _saveSectionChange(VaultDocument update, VoidCallback onSaved) =>
      act(() async {
        setState(() {
          _sectionError = null;
          _savingSections = true;
        });
        try {
          await driver.save(update);
          if (mounted && driver.stage == VaultStage.open) setState(onSaved);
        } on VaultException catch (error) {
          if (!mounted) return;
          if (error.code == 'revision_conflict') {
            setState(
              () => _sectionError =
                  'This document changed. Review the sections and try again.',
            );
            try {
              await driver.refresh();
            } on VaultException catch (refreshError) {
              if (mounted) setState(() => _sectionError = refreshError.message);
            }
          } else {
            setState(() => _sectionError = error.message);
          }
        } finally {
          if (mounted) setState(() => _savingSections = false);
        }
      });

  Widget _attachmentDragHandle(
    Attachment file,
    Set<String> selected,
    Palette p,
  ) {
    final ids = selected.contains(file.id) ? selected.toList() : [file.id];
    void finishDrag() {
      if (mounted) setState(() => _draggingAttachments = false);
    }

    return Draggable<List<String>>(
      data: ids,
      allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
      hitTestBehavior: HitTestBehavior.opaque,
      maxSimultaneousDrags: _working || _draggingAttachments ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _draggingAttachments = true),
      onDragCompleted: finishDrag,
      onDraggableCanceled: (_, _) => finishDrag(),
      feedback: Transform.translate(
        offset: const Offset(12, 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.blueTint,
            border: Border.all(color: p.separator),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              fileCount(ids.length),
              style: TextStyle(color: p.label, fontSize: 14),
            ),
          ),
        ),
      ),
      child: MouseRegion(
        cursor: _working ? MouseCursor.defer : SystemMouseCursors.grab,
        child: SizedBox.square(
          dimension: 36,
          child: Icon(
            CupertinoIcons.line_horizontal_3,
            size: 16,
            color: p.secondary,
            semanticLabel: 'Drag ${file.label}',
          ),
        ),
      ),
    );
  }

  Widget _sectionDropTarget(
    VaultDocument doc,
    String? section,
    Widget child, {
    bool chip = false,
  }) {
    final p = Palette(context);
    return DragTarget<List<String>>(
      onWillAcceptWithDetails: (details) =>
          !_working &&
          details.data.any((id) => doc.attachmentSectionById[id] != section),
      onAcceptWithDetails: (details) => _moveAttachments(details.data, section),
      builder: (context, candidates, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isNotEmpty
              ? p.blueTint
              : chip
              ? p.listBackground
              : null,
          borderRadius: BorderRadius.circular(8),
          border: chip || candidates.isNotEmpty
              ? Border.all(color: candidates.isNotEmpty ? p.blue : p.separator)
              : null,
        ),
        child: child,
      ),
    );
  }

  Widget? _attachmentMoveBar(VaultDocument doc, Palette p) {
    final move = _lastSectionMove;
    final error = _sectionError;
    if (!_draggingAttachments &&
        !_selectingAttachments &&
        !_savingSections &&
        move == null &&
        error == null) {
      return null;
    }

    final selected = _selectedIn(doc);
    final content = _draggingAttachments
        ? Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Text('Drop files into a section'),
              for (final section in [...doc.attachmentSections, null])
                _sectionDropTarget(
                  doc,
                  section,
                  Padding(
                    key: ValueKey(('sectionDrop', section)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Text(section ?? 'Unfiled'),
                  ),
                  chip: true,
                ),
            ],
          )
        : Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              if (error != null) ErrorText(error),
              if (_savingSections)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: const Text('Saving sections…'),
                  ),
                )
              else if (_selectingAttachments) ...[
                Semantics(
                  liveRegion: true,
                  child: Text('${selected.length} selected'),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 44),
                  onPressed: _working ? null : _cancelAttachmentSelection,
                  child: const Text('Cancel'),
                ),
                CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 44),
                  onPressed: _working || selected.isEmpty
                      ? null
                      : () => _pickSectionForSelection(doc),
                  child: const Text('Move to Section'),
                ),
              ] else ...[
                if (move != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      'Moved ${fileCount(move.previous.length)} to ${move.destination ?? 'Unfiled'}',
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 44),
                    onPressed: _working ? null : () => _undoSectionMove(move),
                    child: const Text('Undo'),
                  ),
                ],
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size.square(44),
                  onPressed: _working
                      ? null
                      : () => setState(() {
                          _lastSectionMove = null;
                          _sectionError = null;
                        }),
                  child: const Icon(
                    CupertinoIcons.xmark,
                    size: 16,
                    semanticLabel: 'Dismiss move message',
                  ),
                ),
              ],
            ],
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.separator)),
      ),
      child: ReadableWidth(
        maxWidth: 1040,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .32,
          ),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontSize: 15, color: p.label),
              child: content,
            ),
          ),
        ),
      ),
    );
  }

  Widget _attachmentControls(
    VaultDocument doc,
    Set<_FileFilter> fileTypes,
    _FileFilter? filter,
    Map<String?, List<Attachment>> groups, {
    required bool desktop,
  }) {
    final canSelect = !_selectingAttachments && doc.attachments.isNotEmpty;
    if (desktop && fileTypes.length < 2 && !canSelect) {
      return const SizedBox.shrink();
    }
    final p = Palette(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Group(
        color: desktop ? p.documentBackground : null,
        children: [
          if (fileTypes.length > 1 || canSelect)
            Padding(
              padding: desktop ? EdgeInsets.zero : const EdgeInsets.all(8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (canSelect)
                      CupertinoButton(
                        minimumSize: Size(0, desktop ? 34 : 44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        onPressed: _working
                            ? null
                            : () => setState(() {
                                _sectionError = null;
                                _selectingAttachments = true;
                              }),
                        child: _attachmentControlLabel(
                          'Select Files',
                          CupertinoIcons.check_mark_circled,
                        ),
                      ),
                    for (final type in _FileFilter.values)
                      if (fileTypes.length > 1 && fileTypes.contains(type))
                        Semantics(
                          selected: filter == type,
                          child: CupertinoButton(
                            minimumSize: Size.square(desktop ? 34 : 44),
                            borderRadius: BorderRadius.circular(
                              desktop ? 8 : 22,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            color: filter == type
                                ? p.blueTint
                                : (desktop ? p.listBackground : p.input),
                            foregroundColor: p.label,
                            onPressed: () => setState(() {
                              _fileFilter = filter == type ? null : type;
                            }),
                            child: _attachmentControlLabel(
                              type.label,
                              filter == type
                                  ? CupertinoIcons.checkmark
                                  : type.icon,
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          if (!desktop)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Wrap(
                  spacing: 4,
                  children: [
                    if (groups.length > 1)
                      CupertinoButton(
                        minimumSize: const Size.square(44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onPressed: () => _jumpToSection(groups),
                        child: _attachmentControlLabel(
                          'Jump to Section',
                          CupertinoIcons.list_bullet,
                        ),
                      ),
                    CupertinoButton(
                      minimumSize: const Size.square(44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      onPressed: _working ? null : () => _manageSections(doc),
                      child: _attachmentControlLabel(
                        'Manage Sections',
                        CupertinoIcons.folder,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _attachmentControlLabel(String label, IconData icon) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16),
      const SizedBox(width: 6),
      Flexible(child: Text(label, style: const TextStyle(fontSize: 15))),
    ],
  );

  Future<void> addAttachment(VaultDocument doc) async {
    hideFields();
    await showVaultPopup<void>(
      context: context,
      barrierDismissible: false,
      settings: _addScreen(doc.id),
      builder: (_) => AddAttachment(driver: driver, documentId: doc.id),
    );
  }

  Future<void> deleteDocument(VaultDocument doc) async {
    hideFields();
    final remove = await confirm(
      context,
      'Delete document?',
      'This also removes every attachment in this document.',
      'Delete',
    );
    if (!remove || !mounted) return;
    await act(() async {
      await driver.deleteDocument(doc.id);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        _close();
      }
    });
  }

  Future<void> openAttachment(
    VaultDocument doc,
    Attachment attachment, [
    PreviewLocation? restored,
  ]) async {
    final location = restored ?? PreviewLocation();
    hideFields();
    await act(() async {
      final file = await driver.preview(doc.id, attachment);
      try {
        if (!mounted || driver.stage != VaultStage.open) return;
        await Navigator.of(context).push(
          CupertinoPageRoute<void>(
            settings: resumeWith(this, (
              attachment.id,
              location,
            ), (s, args) => s._reopenAttachment(args.$1, args.$2)),
            builder: (_) => AttachmentPreview(
              driver,
              doc.id,
              attachment,
              file,
              location: location,
            ),
          ),
        );
      } finally {
        await driver.discardPreview(file);
      }
    });
  }

  void _reopenAttachment(String id, PreviewLocation location) {
    final doc = driver.documents
        .where((item) => item.id == widget.documentId)
        .firstOrNull;
    final file = doc?.attachments.where((item) => item.id == id).firstOrNull;
    if (doc != null && file != null) openAttachment(doc, file, location);
  }

  Future<void> reorder(VaultDocument doc) async {
    hideFields();
    final items = doc.attachments.toList();
    final result = await showVaultPopup<List<String>>(
      context: context,
      settings: resumeWith(this, doc.id, (s, id) {
        final current = s.driver.documents
            .where((doc) => doc.id == id)
            .firstOrNull;
        if (current != null) s.reorder(current);
      }),
      builder: (context) => VaultSheet(
        title: 'Reorder Attachments',
        action: CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          onPressed: () =>
              Navigator.pop(context, items.map((item) => item.id).toList()),
          child: const Text('Save'),
        ),
        body: StatefulBuilder(
          builder: (context, update) => Group(
            children: [
              for (var i = 0; i < items.length; i++)
                VaultRow(
                  title: items[i].label,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        label: 'Move ${items[i].label} up',
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: i == 0
                              ? null
                              : () => update(
                                  () => items.insert(i - 1, items.removeAt(i)),
                                ),
                          child: const Icon(CupertinoIcons.arrow_up),
                        ),
                      ),
                      Semantics(
                        label: 'Move ${items[i].label} down',
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: i == items.length - 1
                              ? null
                              : () => update(
                                  () => items.insert(i + 1, items.removeAt(i)),
                                ),
                          child: const Icon(CupertinoIcons.arrow_down),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    await act(
      () => driver.save(
        VaultDocument(
          id: doc.id,
          title: doc.title,
          category: doc.category,
          style: doc.style,
          icon: doc.icon,
          fields: doc.fields,
          notes: doc.notes,
          tags: doc.tags,
          order: result,
          attachmentSections: doc.attachmentSections,
          attachmentSectionById: doc.attachmentSectionById,
          revision: doc.revision,
          attachments: doc.attachments,
        ),
      ),
    );
  }

  Future<void> _edit(VaultDocument doc) async {
    hideFields();
    final key = GlobalKey();
    await Navigator.of(context).push<void>(
      CupertinoPageRoute(
        settings: _editorScreen(doc.id, key),
        builder: (_) => DocumentEditor(key: key, driver: driver, document: doc),
      ),
    );
  }

  void _editProperties(VaultDocument doc) {
    hideFields();
    Navigator.of(context).push<String>(
      CupertinoPageRoute(
        settings: _recordScreen(
          doc.id,
          (driver, item) => DocumentForm(driver: driver, document: item),
        ),
        builder: (_) => DocumentForm(driver: driver, document: doc),
      ),
    );
  }

  Widget _documentHeading(
    VaultDocument doc,
    Palette p, {
    required bool desktop,
  }) {
    final (icon, tone) = recordIcon(doc.style, doc.icon);
    final tile = IconTile(icon, tone, size: desktop ? 40 : 73);
    final title = Semantics(
      header: true,
      child: Text(
        doc.title,
        maxLines: desktop ? 2 : null,
        overflow: desktop ? TextOverflow.ellipsis : null,
        style: TextStyle(
          fontSize: desktop ? 23 : 31,
          fontWeight: desktop ? FontWeight.w700 : FontWeight.w800,
          letterSpacing: desktop ? -.55 : -1,
          color: p.label,
        ),
      ),
    );
    if (!desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [tile, const SizedBox(height: 7), title],
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.separator)),
      ),
      child: ReadableWidth(
        maxWidth: 1040,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              tile,
              const SizedBox(width: 11),
              Expanded(child: title),
              const SizedBox(width: 8),
              CupertinoButton(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                borderRadius: BorderRadius.circular(8),
                color: p.listBackground,
                foregroundColor: p.label,
                onPressed: _working ? null : () => _edit(doc),
                child: const Text('Edit', style: TextStyle(fontSize: 14)),
              ),
              const SizedBox(width: 4),
              OverflowMenuButton<VoidCallback>(
                label: 'Document actions',
                enabled: !_working,
                compact: true,
                groups: [
                  [
                    AnchoredMenuAction(
                      value: () => _editProperties(doc),
                      label: 'Edit Properties',
                      icon: CupertinoIcons.slider_horizontal_3,
                    ),
                    AnchoredMenuAction(
                      value: _close,
                      label: 'Close Document',
                      icon: CupertinoIcons.xmark,
                    ),
                  ],
                  [
                    AnchoredMenuAction(
                      value: () => deleteDocument(doc),
                      label: 'Delete Document',
                      icon: CupertinoIcons.trash,
                      destructive: true,
                    ),
                  ],
                ],
                onSelected: (action) => action(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailsSection(
    VaultDocument doc,
    Palette p, {
    required bool desktop,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _sectionHeader('Details', p, desktop: desktop),
      const SizedBox(height: 8),
      Group(
        color: desktop ? p.listBackground : null,
        children: [
          if (doc.fields.isEmpty && doc.notes.isEmpty)
            VaultRow(title: 'No details added', compact: desktop),
          for (var i = 0; i < doc.fields.length; i++)
            _FieldRow(
              field: doc.fields[i],
              revealed: _revealed.contains(i),
              compact: desktop,
              toggle: () => setState(() {
                if (!_revealed.remove(i)) _revealed.add(i);
              }),
              copy: () => copyValue(doc.fields[i].value),
            ),
          if (doc.notes.isNotEmpty)
            Semantics(
              hint: 'Copy notes',
              child: VaultRow(
                title: 'Notes',
                subtitle: doc.notes,
                compact: desktop,
                onTap: () => copyValue(doc.notes),
                trailing: Icon(
                  CupertinoIcons.doc_on_doc,
                  color: p.blue,
                  size: 16,
                ),
              ),
            ),
        ],
      ),
    ],
  );

  Widget _sectionHeader(
    String title,
    Palette p, {
    required bool desktop,
    Widget? actions,
  }) {
    if (!desktop) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: SectionTitle(title, action: actions),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: p.label,
                ),
              ),
            ),
          ),
          ?actions,
        ],
      ),
    );
  }

  Widget _attachmentActions(
    VaultDocument doc,
    Map<String?, List<Attachment>> groups,
    Palette p, {
    required bool desktop,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (desktop)
        OverflowMenuButton<VoidCallback>(
          label: 'Attachment options',
          enabled: !_working,
          compact: true,
          groups: [
            [
              AnchoredMenuAction(
                value: () => _manageSections(doc),
                label: 'Manage Sections',
                icon: CupertinoIcons.folder,
              ),
              if (groups.length > 1)
                AnchoredMenuAction(
                  value: () => _jumpToSection(groups),
                  label: 'Jump to Section',
                  icon: CupertinoIcons.list_bullet,
                ),
              if (doc.attachments.length > 1)
                AnchoredMenuAction(
                  value: () => reorder(doc),
                  label: 'Reorder Attachments',
                  icon: CupertinoIcons.arrow_up_arrow_down,
                ),
            ],
          ],
          onSelected: (action) => action(),
        )
      else if (doc.attachments.length > 1)
        Semantics(
          label: 'Reorder attachments',
          child: CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            onPressed: _working ? null : () => reorder(doc),
            child: const Icon(CupertinoIcons.arrow_up_arrow_down, size: 17),
          ),
        ),
      if (desktop) const SizedBox(width: 4),
      CupertinoButton(
        minimumSize: desktop ? const Size(0, 36) : null,
        padding: EdgeInsets.symmetric(
          horizontal: desktop ? 11 : 6,
          vertical: desktop ? 5 : 0,
        ),
        borderRadius: BorderRadius.circular(8),
        color: desktop ? p.blueTint : null,
        onPressed: _working ? null : () => addAttachment(doc),
        child: Text(
          '+ Add',
          style: desktop ? const TextStyle(fontSize: 14) : null,
        ),
      ),
    ],
  );

  Widget _attachmentsSection(
    VaultDocument doc,
    Palette p,
    Set<_FileFilter> fileTypes,
    _FileFilter? filter,
    Map<String?, List<Attachment>> groups, {
    required bool desktop,
  }) {
    final selected = _selectedIn(doc);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeader(
          'Attachments',
          p,
          desktop: desktop,
          actions: _attachmentActions(doc, groups, p, desktop: desktop),
        ),
        if (desktop) const SizedBox(height: 8),
        if (_error case final message?) ErrorText(message),
        if (_working)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: CupertinoActivityIndicator(),
          ),
        _attachmentControls(doc, fileTypes, filter, groups, desktop: desktop),
        if (groups.isEmpty)
          Group(
            color: desktop ? p.listBackground : null,
            children: const [
              Notice(
                'No attachments yet',
                'Use Add to choose a file.',
                icon: CupertinoIcons.paperclip,
              ),
            ],
          ),
        for (final entry in groups.entries) ...[
          if (doc.attachmentSections.isNotEmpty)
            Padding(
              key: _sectionAnchors.putIfAbsent(entry.key, GlobalKey.new),
              padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
              child: _supportsAttachmentDrag
                  ? _sectionDropTarget(
                      doc,
                      entry.key,
                      SectionTitle(entry.key ?? 'Unfiled'),
                    )
                  : SectionTitle(entry.key ?? 'Unfiled'),
            ),
          Group(
            color: desktop ? p.listBackground : null,
            indent: desktop ? 63 : 65,
            children: [
              if (entry.value.isEmpty)
                VaultRow(
                  title: filter == null
                      ? 'No attachments in this section'
                      : 'No matching attachments',
                  compact: desktop,
                ),
              for (final attachment in entry.value)
                AttachmentActionRow(
                  key:
                      widget.location?.rows.putIfAbsent(
                        attachment.id,
                        GlobalKey.new,
                      ) ??
                      ValueKey(attachment.id),
                  driver: driver,
                  document: doc,
                  attachment: attachment,
                  enabled: !_working,
                  compact: desktop,
                  selected: _selectingAttachments
                      ? selected.contains(attachment.id)
                      : null,
                  onSelect: () => setState(() {
                    if (!_selectedAttachments.remove(attachment.id)) {
                      _selectedAttachments.add(attachment.id);
                    }
                  }),
                  dragHandle:
                      _supportsAttachmentDrag &&
                          doc.attachmentSections.isNotEmpty
                      ? _attachmentDragHandle(attachment, selected, p)
                      : null,
                  onView: () => openAttachment(doc, attachment),
                ),
            ],
          ),
        ],
        if (!desktop) ...[
          const SizedBox(height: 16),
          CupertinoButton(
            onPressed: _working ? null : () => _editProperties(doc),
            child: const Text('Edit Properties'),
          ),
          CupertinoButton(
            onPressed: _working ? null : () => deleteDocument(doc),
            child: Text('Delete Document', style: TextStyle(color: p.danger)),
          ),
        ],
      ],
    );
  }

  Widget _desktopSections(Widget details, Widget attachments) => LayoutBuilder(
    builder: (context, constraints) {
      final largeText = MediaQuery.textScalerOf(context).scale(16) > 22;
      if (constraints.maxWidth < (largeText ? 900 : 700)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [details, const SizedBox(height: 20), attachments],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: attachments),
          const SizedBox(width: 24),
          Expanded(child: details),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: driver,
    builder: (context, _) {
      final doc = _document;
      final p = Palette(context);
      final desktop = widget.onClose != null;
      final fileTypes = {
        for (final file in doc?.attachments ?? const <Attachment>[])
          _FileFilter.fromKind(file.kind),
      };
      final filter = fileTypes.length > 1 && fileTypes.contains(_fileFilter)
          ? _fileFilter
          : null;
      final groups = <String?, List<Attachment>>{
        for (final section in doc?.attachmentSections ?? const <String>[])
          section: [],
      };
      for (final file in doc?.attachments ?? const <Attachment>[]) {
        if (filter == null || _FileFilter.fromKind(file.kind) == filter) {
          final section = doc!.attachmentSectionById[file.id];
          (groups[groups.containsKey(section) ? section : null] ??= []).add(
            file,
          );
        }
      }
      _sectionAnchors.removeWhere((section, _) => !groups.containsKey(section));
      final details = doc == null
          ? null
          : _detailsSection(doc, p, desktop: desktop);
      final attachments = doc == null
          ? null
          : _attachmentsSection(
              doc,
              p,
              fileTypes,
              filter,
              groups,
              desktop: desktop,
            );
      return CupertinoPageScaffold(
        backgroundColor: desktop ? p.documentBackground : p.canvas,
        navigationBar: desktop
            ? null
            : CupertinoNavigationBar(
                backgroundColor: p.canvas,
                border: null,
                previousPageTitle: 'Vault',
                trailing: doc == null
                    ? null
                    : CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: _working ? null : () => _edit(doc),
                        child: const Text('Edit'),
                      ),
              ),
        child: SafeArea(
          child: doc == null
              ? const SizedBox.shrink()
              : Column(
                  children: [
                    if (desktop) _documentHeading(doc, p, desktop: true),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ReadableWidth(
                            maxWidth: desktop ? 1040 : 1120,
                            child: SingleChildScrollView(
                              key: const Key('document-details-scroll'),
                              primary: desktop ? false : null,
                              padding: desktop
                                  ? const EdgeInsets.fromLTRB(20, 16, 20, 28)
                                  : const EdgeInsets.fromLTRB(16, 15, 16, 25),
                              child: desktop
                                  ? _desktopSections(details!, attachments!)
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _documentHeading(
                                          doc,
                                          p,
                                          desktop: false,
                                        ),
                                        const SizedBox(height: 17),
                                        AdaptiveColumns(
                                          first: details!,
                                          second: attachments!,
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                          if (_copyStatus case final status?)
                            Positioned(
                              left: 16,
                              right: 16,
                              bottom: 14,
                              child: IgnorePointer(
                                child: Center(
                                  child: Semantics(
                                    liveRegion: true,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: p.input,
                                        border: Border.all(color: p.separator),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 10,
                                        ),
                                        child: Text(
                                          status,
                                          textAlign: TextAlign.center,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    ?_attachmentMoveBar(doc, p),
                  ],
                ),
        ),
      );
    },
  );
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.field,
    required this.revealed,
    required this.toggle,
    required this.copy,
    required this.compact,
  });
  final VaultField field;
  final bool compact;
  final bool revealed;
  final VoidCallback toggle;
  final VoidCallback copy;
  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final hidden = field.kind == FieldKind.masked && !revealed;
    final maskedNumber =
        hidden &&
        field.label.toLowerCase().contains('number') &&
        field.value.length >= 8;
    final value = hidden
        ? (maskedNumber
              ? '••••  ••••  ${field.value.substring(field.value.length - 4)}'
              : 'Reveal')
        : (field.value.isEmpty ? '—' : field.value);
    final valueText = Text(
      value,
      textAlign: TextAlign.right,
      style: TextStyle(
        fontSize: compact ? 14 : 16,
        color: hidden && !maskedNumber ? p.blue : p.label,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Text(
                  field.label,
                  style: TextStyle(fontSize: compact ? 14 : 16, color: p.label),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: hidden
                    ? Semantics(
                        label: 'Reveal ${field.label}',
                        excludeSemantics: true,
                        button: true,
                        onTap: toggle,
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size.square(44),
                          onPressed: toggle,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(child: valueText),
                              if (maskedNumber) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  CupertinoIcons.eye,
                                  color: p.blue,
                                  size: 21,
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: field.value.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    child: valueText,
                                  )
                                : Semantics(
                                    hint: 'Copy ${field.label}',
                                    child: CupertinoButton(
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size.square(44),
                                      onPressed: copy,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          Flexible(child: valueText),
                                          const SizedBox(width: 6),
                                          Icon(
                                            CupertinoIcons.doc_on_doc,
                                            color: p.blue,
                                            size: 16,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                          if (revealed)
                            Semantics(
                              label: 'Hide ${field.label}',
                              child: CupertinoButton(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size.square(44),
                                onPressed: toggle,
                                child: Icon(
                                  CupertinoIcons.eye_slash,
                                  color: p.blue,
                                  size: 21,
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AddAttachment extends StatefulWidget {
  const AddAttachment({
    super.key,
    required this.driver,
    required this.documentId,
  });
  final VaultDriver driver;
  final String documentId;
  @override
  State<AddAttachment> createState() => _AddAttachmentState();
}

class _AddAttachmentState extends State<AddAttachment> {
  final _label = TextEditingController();
  final _pending = <SelectedAttachment>[];
  bool _batch = false;

  void _release(SelectedAttachment file) {
    unawaited(file.release?.call().catchError((Object _) {}));
  }

  TransferControl? _control, _failedControl;
  TransferPhase? _phase;
  String? _error;
  bool _picking = false;

  @override
  void dispose() {
    _control?.interrupt();
    _pending.forEach(_release);
    _label.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final selected = await widget.driver.pickFiles();
      if (!mounted) {
        selected.forEach(_release);
        return;
      }
      if (selected.isEmpty) return;
      setState(() {
        final useFilename =
            _pending.isEmpty || _batch || _label.text == _pending.first.name;
        _failedControl?.cancel();
        _failedControl = null;
        _pending.forEach(_release);
        _pending
          ..clear()
          ..addAll(selected);
        _batch = selected.length > 1;
        if (useFilename || _batch) _label.text = selected.first.name;
      });
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> submit() async {
    if (_pending.isEmpty || _control != null || _label.text.trim().isEmpty)
      return;
    late TransferControl control;
    try {
      while (_pending.isNotEmpty) {
        final selection = _pending.first;
        control = TransferControl();
        setState(() {
          _control = control;
          _error = null;
          _phase = TransferPhase.encrypting;
        });
        await widget.driver.attach(
          widget.documentId,
          selection,
          _batch ? selection.name : _label.text.trim(),
          control,
          (phase) {
            if (mounted) setState(() => _phase = phase);
          },
        );
        if (!mounted || control.cancelled) return;
        _release(_pending.removeAt(0));
      }
      _control = null;
      _failedControl = null;
      if (mounted) Navigator.pop(context);
    } on VaultException catch (error) {
      if (mounted)
        setState(() {
          _failedControl = control;
          _control = null;
          _phase = null;
          _error = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final selection = _pending.firstOrNull;
    return VaultSheet(
      title: 'Add Attachment',
      onCancel: () {
        _control?.cancel();
        _failedControl?.cancel();
        Navigator.pop(context);
      },
      action: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        onPressed:
            selection == null ||
                _label.text.trim().isEmpty ||
                _picking ||
                _control != null
            ? null
            : submit,
        child: Text(
          _error != null && selection != null ? 'Retry' : 'Add',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: p.separator),
              borderRadius: BorderRadius.circular(13),
            ),
            child: selection == null
                ? CupertinoButton(
                    onPressed: _picking ? null : pick,
                    child: Text(
                      Platform.isAndroid ? 'Choose Files' : 'Choose File',
                    ),
                  )
                : VaultRow(
                    title: _batch ? fileCount(_pending.length) : selection.name,
                    subtitle: _batch
                        ? _pending.map((file) => file.name).join(', ')
                        : selection.subtitle,
                    leading: fileIcon(selection.kind, selection: true),
                    trailing: CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: _picking || _control != null ? null : pick,
                      child: const Text(
                        'Change',
                        style: TextStyle(fontSize: 15),
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 15),
          if (!_batch) ...[
            const SectionTitle('Label'),
            const SizedBox(height: 6),
            CupertinoTextField(
              controller: _label,
              placeholder: 'Attachment label',
              enabled:
                  selection != null &&
                  _control == null &&
                  _failedControl == null,
              maxLength: 180,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: p.separator),
                borderRadius: BorderRadius.circular(12),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => submit(),
            ),
          ],
          if (_phase case final phase?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    const CupertinoActivityIndicator(),
                    const SizedBox(width: 9),
                    Text(phase.label),
                  ],
                ),
              ),
            ),
          if (_error case final message?) ErrorText(message),
        ],
      ),
    );
  }
}

class DocumentForm extends StatefulWidget {
  const DocumentForm({
    super.key,
    required this.driver,
    this.document,
    this.imports = const [],
  });
  final List<InboxFile> imports;
  final VaultDriver driver;
  final VaultDocument? document;

  @override
  State<DocumentForm> createState() => _DocumentFormState();
}

class _FieldInput {
  _FieldInput(VaultField field)
    : label = TextEditingController(text: field.label),
      value = TextEditingController(text: field.value),
      kind = field.kind;
  final TextEditingController label, value;
  FieldKind kind;
  void dispose() {
    label.dispose();
    value.dispose();
  }
}

class _DocumentFormState extends State<DocumentForm> {
  static const templates = <RecordStyle, (String, Category, List<VaultField>)>{
    RecordStyle.blank: ('Blank', Category.other, []),
    RecordStyle.aadhaar: (
      'Aadhaar Card',
      Category.identity,
      [
        VaultField('Name', ''),
        VaultField('Aadhaar number', '', FieldKind.masked),
        VaultField('Date of birth', '', FieldKind.date),
        VaultField('Address', '', FieldKind.masked),
      ],
    ),
    RecordStyle.pan: (
      'PAN Card',
      Category.identity,
      [
        VaultField('Name', ''),
        VaultField('PAN number', '', FieldKind.masked),
        VaultField('Date of birth', '', FieldKind.date),
      ],
    ),
    RecordStyle.form: (
      'Application Form',
      Category.forms,
      [
        VaultField('Application number', ''),
        VaultField('Date submitted', '', FieldKind.date),
      ],
    ),
    RecordStyle.signature: (
      'Scanned Signature',
      Category.signatures,
      [VaultField('Name', '')],
    ),
  };

  late final TextEditingController _title, _tags, _notes;
  late final List<_FieldInput> _fields;
  final _removedFields = <_FieldInput>[];
  late final _imports = widget.imports.toList();
  late RecordStyle _style;
  DocumentIcon _icon = DocumentIcon.automatic;
  late Category _category;
  late VaultDocument? _version;
  String? _error;
  bool _busy = false, _conflict = false;

  bool get _creating => widget.document == null;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController();
    _version = widget.document;
    _tags = TextEditingController(text: _version?.tags.join(', '));
    _notes = TextEditingController(text: _version?.notes);
    _fields = [];
    _style = RecordStyle.blank;
    _category = _version?.category ?? Category.other;
  }

  @override
  void dispose() {
    _title.dispose();
    _tags.dispose();
    _notes.dispose();
    for (final field in [..._fields, ..._removedFields]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> template() async {
    final choice = await showVaultPopup<RecordStyle>(
      context: context,
      builder: (context) => CupertinoActionSheet(
        title: const Text('Choose a template'),
        actions: [
          for (final item in templates.entries)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(context, item.key),
              child: Text(item.value.$1),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if ((_title.text.isNotEmpty ||
            _fields.any((field) => field.value.text.isNotEmpty)) &&
        !await confirm(
          context,
          'Use this template?',
          'The template will replace the current title and fields.',
          'Use Template',
        ))
      return;
    if (!mounted) return;
    final selected = templates[choice]!;
    setState(() {
      _style = choice;
      _category = selected.$2;
      _title.text = choice == RecordStyle.blank ? '' : selected.$1;
      _removedFields.addAll(_fields);
      _fields
        ..clear()
        ..addAll(selected.$3.map(_FieldInput.new));
    });
  }

  Future<void> persist() async {
    if (_busy || _conflict) return;
    final doc = _version;
    if (_creating &&
        (_title.text.trim().isEmpty ||
            _fields.any((f) => f.label.text.trim().isEmpty))) {
      setState(
        () => _error = 'Enter a document title and a label for every field.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final existing = _creating
          ? widget.driver.documents.map((doc) => doc.id).toSet()
          : const <String>{};
      final draft = VaultDocument(
        id: doc?.id ?? '',
        title: doc?.title ?? _title.text.trim(),
        category: _category,
        style: doc?.style ?? _style,
        icon: doc?.icon ?? _icon,
        fields:
            doc?.fields ??
            _fields
                .map(
                  (field) => VaultField(
                    field.label.text.trim(),
                    field.value.text,
                    field.kind,
                  ),
                )
                .toList(),
        tags: _tags.text
            .split(',')
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toSet()
            .toList(),
        notes: _notes.text,
        attachments: doc?.attachments ?? [],
        order: doc?.order ?? [],
        attachmentSections: doc?.attachmentSections ?? [],
        attachmentSectionById: doc?.attachmentSectionById ?? {},
        revision: doc?.revision ?? 0,
      );
      final organized = _imports.isEmpty
          ? null
          : await widget.driver.organizeInbox(_imports, draft);
      if (organized == null) await widget.driver.save(draft);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(
          context,
          organized?.id ??
              doc?.id ??
              widget.driver.documents
                  .firstWhere((doc) => !existing.contains(doc.id))
                  .id,
        );
      }
    } on VaultException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _conflict = error.code == 'revision_conflict' && !_creating;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> reviewProperties() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.driver.refresh();
      if (!mounted || widget.driver.stage != VaultStage.open) return;
      final latest = widget.driver.documents
          .where((doc) => doc.id == _version?.id)
          .firstOrNull;
      if (latest == null) {
        setState(() => _error = 'This document was removed on another device.');
        return;
      }
      setState(() => _busy = false);
      final keep = await confirm(
        context,
        'Latest properties',
        [
          latest.category.label,
          latest.tags.join(', '),
          latest.notes,
        ].where((text) => text.isNotEmpty).join('\n'),
        'Keep My Draft',
        destructive: false,
      );
      if (keep && mounted) {
        setState(() {
          _version = latest;
          _conflict = false;
          _error = null;
        });
      }
    } on VaultException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: p.canvas,
        border: null,
        middle: Text(_creating ? 'New Document' : 'Document Properties'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _busy || _conflict ? null : persist,
          child: const Text('Save'),
        ),
      ),
      child: SafeArea(
        child: ReadableWidth(
          child: ListView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              if (_error case final error?) ErrorText(error),
              if (_conflict)
                CupertinoButton(
                  onPressed: _busy ? null : reviewProperties,
                  child: const Text('Review latest version'),
                ),
              if (_busy) const CupertinoActivityIndicator(),
              Group(
                children: [
                  if (_creating) ...[
                    VaultRow(
                      title: 'Template',
                      subtitle: templates[_style]!.$1,
                      onTap: template,
                    ),
                    _text(_title, 'Document title', maxLength: 160),
                    VaultRow(
                      title: 'Icon',
                      subtitle: _icon.label,
                      onTap: _busy
                          ? null
                          : () async {
                              FocusManager.instance.primaryFocus?.unfocus();
                              final choice = await chooseDocumentIcon(
                                context,
                                _style,
                                _icon,
                              );
                              if (mounted && choice != null) {
                                setState(() => _icon = choice);
                              }
                            },
                    ),
                  ],
                  VaultRow(
                    title: 'Category',
                    subtitle: _category.label,
                    onTap: _busy
                        ? null
                        : () async {
                            final choice = await choices(
                              context,
                              'Category',
                              Category.values,
                              (c) => c.label,
                            );
                            if (mounted && choice != null)
                              setState(() => _category = choice);
                          },
                  ),
                  _text(_tags, 'Tags, separated by commas', maxLength: 240),
                  _text(_notes, 'Notes', maxLines: 3, maxLength: 3000),
                ],
              ),
              if (_imports.isNotEmpty) ...[
                const SectionTitle('Inbox attachments'),
                const SizedBox(height: 7),
                Group(
                  children: [
                    for (final item in _imports)
                      VaultRow(
                        title: item.attachment.label,
                        subtitle: item.attachment.subtitle,
                        leading: fileIcon(item.attachment.kind),
                        trailing: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size.square(48),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _imports.remove(item)),
                          child: const Icon(
                            CupertinoIcons.minus_circle,
                            semanticLabel: 'Remove from draft',
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
              ],
              if (_creating) ...[
                SectionTitle(
                  'Fields',
                  action: CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    onPressed: _fields.length >= 40
                        ? null
                        : () => setState(
                            () => _fields.add(
                              _FieldInput(const VaultField('', '')),
                            ),
                          ),
                    child: const Text('+ Add Field'),
                  ),
                ),
                if (_fields.isEmpty)
                  const Group(children: [VaultRow(title: 'No fields added')]),
                for (var i = 0; i < _fields.length; i++)
                  Padding(
                    key: ObjectKey(_fields[i]),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Group(
                      children: [
                        _text(_fields[i].label, 'Field label', maxLength: 100),
                        _text(
                          _fields[i].value,
                          'Field value',
                          maxLength: 800,
                          obscure: _fields[i].kind == FieldKind.masked,
                        ),
                        VaultRow(
                          title: 'Field type',
                          subtitle: _fields[i].kind.label,
                          onTap: () async {
                            final field = _fields[i];
                            final kind = await choices(
                              context,
                              'Field type',
                              FieldKind.values,
                              (f) => f.label,
                            );
                            if (mounted && kind != null)
                              setState(() => field.kind = kind);
                          },
                        ),
                        if (_fields[i].kind == FieldKind.date)
                          CupertinoButton(
                            onPressed: () => chooseDate(_fields[i]),
                            child: const Text('Choose date'),
                          ),
                        Wrap(
                          alignment: WrapAlignment.center,
                          children: [
                            CupertinoButton(
                              onPressed: i == 0
                                  ? null
                                  : () => setState(
                                      () => _fields.insert(
                                        i - 1,
                                        _fields.removeAt(i),
                                      ),
                                    ),
                              child: const Text('Move up'),
                            ),
                            CupertinoButton(
                              onPressed: i == _fields.length - 1
                                  ? null
                                  : () => setState(
                                      () => _fields.insert(
                                        i + 1,
                                        _fields.removeAt(i),
                                      ),
                                    ),
                              child: const Text('Move down'),
                            ),
                            CupertinoButton(
                              onPressed: () => setState(
                                () => _removedFields.add(_fields.removeAt(i)),
                              ),
                              child: Text(
                                'Remove',
                                style: TextStyle(color: p.danger),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> chooseDate(_FieldInput field) async {
    var date = DateTime.tryParse(field.value.text) ?? DateTime.now();
    final result = await showVaultPopup<DateTime>(
      context: context,
      builder: (context) => VaultSheet(
        title: 'Choose Date',
        action: CupertinoButton(
          onPressed: () => Navigator.pop(context, date),
          child: const Text('Done'),
        ),
        body: SizedBox(
          height: 205,
          child: CupertinoDatePicker(
            mode: CupertinoDatePickerMode.date,
            initialDateTime: date,
            onDateTimeChanged: (value) => date = value,
          ),
        ),
      ),
    );
    if (mounted && result != null) {
      final localizations = CupertinoLocalizations.of(context);
      field.value.text =
          '${result.day} ${localizations.datePickerMonth(result.month)} ${result.year}';
    }
  }

  Widget _text(
    TextEditingController controller,
    String label, {
    int maxLines = 1,
    int? maxLength,
    bool obscure = false,
  }) => Semantics(
    label: label,
    child: CupertinoTextField(
      controller: controller,
      placeholder: label,
      maxLines: maxLines,
      maxLength: maxLength,
      obscureText: obscure,
      autocorrect: !obscure,
      enableSuggestions: !obscure,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: null,
      enabled: !_busy,
    ),
  );
}

class AttachmentPreview extends StatefulWidget {
  const AttachmentPreview(
    this.driver,
    this.documentId,
    this.attachment,
    this.preview, {
    super.key,
    required this.location,
  }) : inbox = null;
  AttachmentPreview.inbox(
    this.driver,
    InboxFile source,
    this.preview, {
    super.key,
    required this.location,
  }) : inbox = source,
       attachment = source.attachment,
       documentId = null;
  final PreviewLocation location;
  final VaultDriver driver;
  final String? documentId;
  final InboxFile? inbox;
  final Attachment attachment;
  final VaultPreview preview;
  @override
  State<AttachmentPreview> createState() => _AttachmentPreviewState();
}

class _AttachmentPreviewState extends State<AttachmentPreview> {
  late Attachment _attachment = widget.attachment;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.location.renaming) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runAction('Rename');
      });
    }
  }

  Future<void> menu() async {
    final action = await choices(context, _attachment.label, [
      'Rename',
      if (widget.inbox != null) 'Organize',
      'Export',
      widget.inbox == null ? 'Remove' : 'Delete',
    ], (item) => item);
    if (!mounted || action == null) return;
    await _runAction(action);
  }

  Future<void> _runAction(String action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (action) {
        case 'Rename':
          widget.location.renaming = true;
          final label = await Navigator.of(context).push<String>(
            CupertinoPageRoute(builder: (_) => RenameAttachmentPage(_attachment.label)),
          );
          if (!mounted || widget.driver.stage != VaultStage.open) return;
          widget.location.renaming = false;
          if (label == null) return;
          final driver = widget.driver;
          if (widget.inbox case final item?) {
            final current = driver.inbox.firstWhere(
              (file) => file.id == item.id,
            );
            await driver.renameInbox(current, label);
            if (mounted)
              setState(
                () => _attachment = driver.inbox
                    .firstWhere((file) => file.id == item.id)
                    .attachment,
              );
          } else {
            await driver.rename(widget.documentId!, _attachment, label);
            if (mounted) {
              final doc = driver.documents.firstWhere(
                (doc) => doc.id == widget.documentId,
              );
              setState(
                () => _attachment = doc.attachments.firstWhere(
                  (item) => item.id == _attachment.id,
                ),
              );
            }
          }
        case 'Organize':
          Navigator.pop(context, true);
        case 'Export':
          if (await confirm(
                context,
                'Export readable copy?',
                'The destination will receive a readable copy outside the vault.',
                'Export',
                destructive: false,
              ) &&
              mounted) {
            final box = context.findRenderObject() as RenderBox?;
            final origin = box != null && box.hasSize && !box.size.isEmpty
                ? box.localToGlobal(Offset.zero) & box.size
                : null;
            await widget.driver.export(
              widget.preview,
              _attachment,
              origin: origin,
            );
          }
        case 'Remove' || 'Delete':
          if (await confirm(
                context,
                widget.inbox == null
                    ? 'Remove attachment?'
                    : 'Delete Inbox file?',
                'This permanently removes the stored copy.',
                action,
              ) &&
              mounted) {
            if (widget.inbox case final item?) {
              final file = widget.driver.inbox.firstWhere(
                (file) => file.id == item.id,
              );
              await widget.driver.deleteInbox(file);
            } else {
              await widget.driver.remove(widget.documentId!, _attachment.id);
            }
            if (mounted) Navigator.pop(context);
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
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: p.canvas,
        middle: Text(
          _attachment.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Semantics(
          label: 'Attachment actions',
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: _busy ? null : menu,
            child: const Icon(CupertinoIcons.ellipsis_circle),
          ),
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            if (_busy) const CupertinoActivityIndicator(),
            if (_error case final error?)
              Padding(padding: pagePadding, child: ErrorText(error)),
            if (_attachment.dimensions != null || widget.inbox != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _attachment.subtitle,
                  style: TextStyle(color: p.secondary),
                ),
              ),
            Expanded(
              child: _attachment.kind == FileKind.pdf
                  ? PdfViewer.data(
                      widget.preview.bytes,
                      sourceName: widget.preview.id,
                      maxSizeToCacheOnMemory: widget.preview.bytes.length,
                      params: PdfViewerParams(
                        backgroundColor: p.canvas,
                        errorBannerBuilder:
                            (
                              context,
                              error,
                              stackTrace,
                              documentRef,
                            ) => const Center(
                              child: Notice(
                                'Preview unavailable',
                                'The PDF may be damaged or password protected.',
                              ),
                            ),
                      ),
                      passwordProvider: () async => null,
                    )
                  : !_attachment.kind.isImage
                  ? const Center(
                      child: Notice(
                        'Preview unavailable',
                        'Use the attachment actions to export this file.',
                      ),
                    )
                  : InteractiveViewer(
                      child: Center(
                        child: Image.memory(
                          widget.preview.bytes,
                          semanticLabel: _attachment.label,
                          errorBuilder: (context, error, stackTrace) =>
                              const Notice(
                                'Preview unavailable',
                                'This image could not be opened.',
                              ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
