import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart' show SemanticsActionEvent;

import '../vault/driver.dart';
import '../vault/invitation.dart';
import 'account.dart';
import 'auto_import.dart';
import 'design.dart';
import 'documents.dart';
import 'inbox.dart';
import 'screen_history.dart';

class KagazApp extends StatefulWidget {
  const KagazApp({
    super.key,
    required this.driver,
    this.invitationLinks,
    this.start = true,
    this.observeLifecycle = true,
  });
  final VaultDriver driver;
  final Stream<Uri>? invitationLinks;
  final bool start, observeLifecycle;

  @override
  State<KagazApp> createState() => _KagazAppState();
}

class _KagazAppState extends State<KagazApp> with WidgetsBindingObserver {
  late VaultStage _stage = widget.driver.stage;
  var _navigation = GlobalKey<NavigatorState>();
  var _history = ScreenHistory();
  var _location = VaultHomeLocation();
  List<VaultScreen> _returnTo = [];
  bool _restoring = false;

  TextEditingController? _editing;

  void _watchTextInput() {
    final editable = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final controller = editable?.widget.controller;
    if (identical(controller, _editing)) return;
    _editing?.removeListener(_recordActivity);
    _editing = controller;
    controller?.addListener(_recordActivity);
  }

  void _recordActivity() {
    if (!_obscured) widget.driver.userActivity();
  }

  void _semanticsActivity(SemanticsActionEvent event) => _recordActivity();

  bool _keyboardActivity(KeyEvent event) {
    _recordActivity();
    return false;
  }

  bool _obscured = false;
  StreamSubscription<Uri>? _links;
  String? _invite;
  int _invitationVersion = 0;

  @override
  void initState() {
    super.initState();
    if (widget.observeLifecycle) WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addSemanticsActionListener(_semanticsActivity);
    FocusManager.instance.addListener(_watchTextInput);
    HardwareKeyboard.instance.addHandler(_keyboardActivity);
    widget.driver.addListener(_changed);
    _links = widget.invitationLinks?.listen((uri) {
      if (_stage != VaultStage.signedOut && _stage != VaultStage.starting) {
        return;
      }
      if (uri.scheme != 'kagaz') return;
      if (invitationCode(uri.toString()) case final code?
          when code != _invite) {
        setState(() {
          _invite = code;
          _invitationVersion++;
        });
      }
    }, onError: (Object _) {});
    if (widget.start) unawaited(widget.driver.start());
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_stage != widget.driver.stage) {
        final next = widget.driver.stage;
        if (_stage == VaultStage.open &&
            next == VaultStage.locked &&
            widget.driver.restoreScreenAfterLock) {
          if (!_restoring) _returnTo = _history.snapshot();
        } else if (_stage != VaultStage.locked || next != VaultStage.open) {
          _returnTo = [];
          _location = VaultHomeLocation();
        }
        _restoring = false;
        _history = ScreenHistory();
        _stage = next;
        if (_stage != VaultStage.starting && _stage != VaultStage.signedOut) {
          _invite = null;
        }
        _navigation = GlobalKey<NavigatorState>();
      }
    });
    if (_stage == VaultStage.open &&
        _returnTo.isNotEmpty &&
        !_restoring &&
        !widget.driver.loading &&
        !widget.driver.inboxLoading) {
      _restoring = true;
      final key = _navigation;
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScreens(key));
    }
  }

  Future<void> _restoreScreens(GlobalKey<NavigatorState> key) async {
    for (final screen in _returnTo) {
      if (!mounted || _navigation != key) return;
      final navigator = key.currentState;
      if (navigator == null || !screen.reopen(navigator, widget.driver)) break;
      // Let the parent mount before re-entering a child sheet or page.
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && _navigation == key) {
      setState(() {
        _returnTo = [];
        _restoring = false;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _obscured = state != AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) widget.driver.foreground();
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached)
      widget.driver.background();
  }

  @override
  void dispose() {
    unawaited(_links?.cancel());
    WidgetsBinding.instance.removeSemanticsActionListener(_semanticsActivity);
    FocusManager.instance.removeListener(_watchTextInput);
    _editing?.removeListener(_recordActivity);
    HardwareKeyboard.instance.removeHandler(_keyboardActivity);
    widget.driver.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final driver = widget.driver;
    final brightness = switch (driver.appearance) {
      Appearance.system => null,
      Appearance.light => Brightness.light,
      Appearance.dark => Brightness.dark,
    };
    return CupertinoApp(
      title: 'Kagaz',
      localizationsDelegates: GlobalCupertinoLocalizations.delegates,
      supportedLocales: [
        const Locale('en'),
        for (final language in kCupertinoSupportedLanguages)
          if (language != 'en') Locale(language),
      ],
      navigatorKey: _navigation,
      navigatorObservers: [_history],
      theme: Palette.theme.copyWith(brightness: brightness),
      debugShowCheckedModeBanner: false,
      builder: (context, child) {
        final p = Palette(context);
        final style = p.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: style.copyWith(
            statusBarColor: const Color(0x00000000),
            systemNavigationBarColor: p.tab,
            systemNavigationBarDividerColor: p.tab,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Listener(
                onPointerDown: (_) => driver.userActivity(),
                onPointerMove: (_) => driver.userActivity(),
                onPointerSignal: (_) => driver.userActivity(),
                child: ExcludeSemantics(excluding: _obscured, child: child!),
              ),
              if (_stage == VaultStage.open && _returnTo.isNotEmpty)
                ColoredBox(
                  color: p.canvas,
                  child: const Center(child: CupertinoActivityIndicator()),
                ),
              if (_obscured)
                ColoredBox(
                  color: p.canvas,
                  child: Center(
                    child: Icon(
                      CupertinoIcons.lock_shield,
                      size: 44,
                      color: p.blue,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
      home: _stage == VaultStage.open
          ? _VaultHome(driver, _location)
          : AccountGate(
              key: ValueKey((_stage, _invitationVersion)),
              driver: driver,
              stage: _stage,
              invite: _invite,
            ),
    );
  }
}

class _VaultHome extends StatefulWidget {
  const _VaultHome(this.driver, this.location);
  final VaultHomeLocation location;
  final VaultDriver driver;

  @override
  State<_VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<_VaultHome> {
  final _navigationFocus = FocusNode(debugLabel: 'Vault navigation');

  VaultHomeLocation get location => widget.location;

  static const _destinations = [
    (0, CupertinoIcons.lock, CupertinoIcons.lock_fill, 'Vault'),
    (1, CupertinoIcons.tray, CupertinoIcons.tray_fill, 'Inbox'),
    (2, CupertinoIcons.gear_alt, CupertinoIcons.gear_alt_fill, 'Settings'),
  ];

  @override
  void dispose() {
    _navigationFocus.dispose();
    super.dispose();
  }

  void _openAutoImport() => setState(() {
    location.autoImport = true;
    location.tab = 2;
  });

  void _switchTab(int tab, {bool fromVault = false}) {
    _navigationFocus.requestFocus();
    setState(() {
      location.tab = tab;
      location.inboxFromVault = tab == 1 && fromVault;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final wide = MediaQuery.sizeOf(context).width >= wideWindowWidth;
    return PopScope(
      canPop:
          !(location.tab == 2 && location.autoImport) &&
          !(location.tab == 1 && location.inboxFromVault),
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (location.tab == 2 && location.autoImport) {
          setState(() => location.autoImport = false);
        } else if (location.tab == 1 && location.inboxFromVault) {
          _switchTab(0);
        }
      },
      child: CupertinoPageScaffold(
        backgroundColor: p.canvas,
        child: CallbackShortcuts(
          bindings: {
            if (wide) ...{
              const SingleActivator(
                LogicalKeyboardKey.digit1,
                control: true,
              ): () =>
                  _switchTab(0),
              const SingleActivator(
                LogicalKeyboardKey.digit2,
                control: true,
              ): () =>
                  _switchTab(1),
              const SingleActivator(
                LogicalKeyboardKey.digit3,
                control: true,
              ): () =>
                  _switchTab(2),
              const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                  widget.driver.lock,
            },
          },
          child: Focus(
            focusNode: _navigationFocus,
            autofocus: wide,
            child: Row(
              children: [
                if (wide) _sidebar(context, p),
                Expanded(
                  key: const ValueKey('vault-content'),
                  child: Column(
                    children: [
                      Expanded(
                        child: IndexedStack(
                          index: location.tab,
                          children: [
                            ExcludeFocus(
                              excluding: location.tab != 0,
                              child: VaultList(
                                key: location.listKey,
                                location: widget.location,
                                active: location.tab == 0,
                                driver: widget.driver,
                                openInbox: wide
                                    ? null
                                    : () => _switchTab(1, fromVault: true),
                              ),
                            ),
                            ExcludeFocus(
                              excluding: location.tab != 1,
                              child: InboxScreen(
                                key: location.inboxKey,
                                driver: widget.driver,
                                active: location.tab == 1,
                                openSettings: _openAutoImport,
                                backToVault: !wide && location.inboxFromVault
                                    ? () => _switchTab(0)
                                    : null,
                              ),
                            ),
                            ExcludeFocus(
                              excluding: location.tab != 2,
                              child: IndexedStack(
                                index: location.autoImport ? 1 : 0,
                                children: [
                                  ExcludeFocus(
                                    excluding: location.autoImport,
                                    child: Settings(
                                      driver: widget.driver,
                                      openAutoImport: _openAutoImport,
                                    ),
                                  ),
                                  ExcludeFocus(
                                    excluding: !location.autoImport,
                                    child: AutoImportScreen(
                                      driver: widget.driver,
                                      active:
                                          location.tab == 2 &&
                                          location.autoImport,
                                      back: () => setState(
                                        () => location.autoImport = false,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!wide) _tabBar(context, p),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabBar(BuildContext context, Palette p) => DecoratedBox(
    decoration: BoxDecoration(
      color: p.tab,
      border: Border(
        top: BorderSide(
          color: p.separator,
          width: 1 / MediaQuery.devicePixelRatioOf(context),
        ),
      ),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
    ),
    child: SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(21, 5, 21, 5),
      child: Row(
        children: [
          for (final (index, icon, selectedIcon, label) in _destinations)
            Expanded(
              child: Semantics(
                selected: location.tab == index,
                child: CupertinoButton(
                  key: ValueKey('vault-tab-$index'),
                  padding: EdgeInsets.zero,
                  minimumSize: const Size.fromHeight(48),
                  onPressed: () => _switchTab(index),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    width: MediaQuery.textScalerOf(context).scale(12) > 17
                        ? double.infinity
                        : 82,
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    decoration: BoxDecoration(
                      color: location.tab == index
                          ? p.blueTint
                          : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              location.tab == index ? selectedIcon : icon,
                              size: 25,
                              color: location.tab == index
                                  ? p.blue
                                  : p.secondary,
                            ),
                            if (index == 1 && widget.driver.inboxCount > 0)
                              PositionedDirectional(
                                end: -20,
                                top: -6,
                                child: CountBadge(widget.driver.inboxCount),
                              ),
                          ],
                        ),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: location.tab == index
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: location.tab == index ? p.blue : p.secondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _sidebar(BuildContext context, Palette p) => DecoratedBox(
    decoration: BoxDecoration(
      color: p.sidebar,
      border: BorderDirectional(end: BorderSide(color: p.separator)),
    ),
    child: SafeArea(
      child: SizedBox(
        width: MediaQuery.textScalerOf(context).scale(16) > 22 ? 204 : 176,
        child: CustomScrollView(
          primary: false,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(10, 16, 10, 0),
              sliver: SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(9, 0, 8, 18),
                    child: Row(
                      children: [
                        const IconTile(
                          CupertinoIcons.lock_shield,
                          TileTone.blue,
                          size: 29,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'Kagaz',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: p.label,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final (index, icon, selectedIcon, label)
                      in _destinations)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Semantics(
                        selected: location.tab == index,
                        child: CupertinoButton(
                          key: ValueKey('vault-tab-$index'),
                          borderRadius: BorderRadius.circular(8),
                          color: location.tab == index ? p.blueTint : null,
                          minimumSize: const Size.fromHeight(38),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          onPressed: () => _switchTab(index),
                          child: Row(
                            children: [
                              Icon(
                                location.tab == index ? selectedIcon : icon,
                                size: 17,
                                color: location.tab == index
                                    ? p.blue
                                    : p.secondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: location.tab == index
                                        ? p.blue
                                        : p.label,
                                    fontWeight: location.tab == index
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              if (index == 1 && widget.driver.inboxCount > 0)
                                CountBadge(widget.driver.inboxCount),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Align(
                alignment: AlignmentDirectional.bottomStart,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(15, 16, 12, 14),
                  child: CupertinoButton(
                    onPressed: widget.driver.lock,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 38),
                    foregroundColor: p.secondary,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.lock, size: 17),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Text(
                            'Lock vault',
                            style: TextStyle(fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
