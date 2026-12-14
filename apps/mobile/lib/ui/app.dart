import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../vault/driver.dart';
import '../vault/invitation.dart';
import 'account.dart';
import 'auto_import.dart';
import 'design.dart';
import 'documents.dart';
import 'inbox.dart';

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
  bool _obscured = false;
  StreamSubscription<Uri>? _links;
  String? _invite;
  int _invitationVersion = 0;

  @override
  void initState() {
    super.initState();
    if (widget.observeLifecycle) WidgetsBinding.instance.addObserver(this);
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
        _stage = widget.driver.stage;
        if (_stage != VaultStage.starting && _stage != VaultStage.signedOut) {
          _invite = null;
        }
        _navigation = GlobalKey<NavigatorState>();
      }
    });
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
              ExcludeSemantics(excluding: _obscured, child: child!),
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
          ? _VaultHome(driver)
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
  const _VaultHome(this.driver);
  final VaultDriver driver;

  @override
  State<_VaultHome> createState() => _VaultHomeState();
}

class _VaultHomeState extends State<_VaultHome> {
  final _navigationFocus = FocusNode(debugLabel: 'Vault navigation');
  int _tab = 0;
  bool _autoImport = false, _inboxFromVault = false;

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
    _autoImport = true;
    _tab = 2;
  });

  void _switchTab(int tab, {bool fromVault = false}) {
    _navigationFocus.requestFocus();
    setState(() {
      _tab = tab;
      _inboxFromVault = tab == 1 && fromVault;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    final wide = MediaQuery.sizeOf(context).width >= wideWindowWidth;
    return PopScope(
      canPop: !(_tab == 2 && _autoImport) && !(_tab == 1 && _inboxFromVault),
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_tab == 2 && _autoImport) {
          setState(() => _autoImport = false);
        } else if (_tab == 1 && _inboxFromVault) {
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
                          index: _tab,
                          children: [
                            ExcludeFocus(
                              excluding: _tab != 0,
                              child: VaultList(
                                active: _tab == 0,
                                driver: widget.driver,
                                openInbox: wide
                                    ? null
                                    : () => _switchTab(1, fromVault: true),
                              ),
                            ),
                            ExcludeFocus(
                              excluding: _tab != 1,
                              child: InboxScreen(
                                driver: widget.driver,
                                active: _tab == 1,
                                openSettings: _openAutoImport,
                                backToVault: !wide && _inboxFromVault
                                    ? () => _switchTab(0)
                                    : null,
                              ),
                            ),
                            ExcludeFocus(
                              excluding: _tab != 2,
                              child: IndexedStack(
                                index: _autoImport ? 1 : 0,
                                children: [
                                  ExcludeFocus(
                                    excluding: _autoImport,
                                    child: Settings(
                                      driver: widget.driver,
                                      openAutoImport: _openAutoImport,
                                    ),
                                  ),
                                  ExcludeFocus(
                                    excluding: !_autoImport,
                                    child: AutoImportScreen(
                                      driver: widget.driver,
                                      active: _tab == 2 && _autoImport,
                                      back: () =>
                                          setState(() => _autoImport = false),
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
                selected: _tab == index,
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
                      color: _tab == index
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
                              _tab == index ? selectedIcon : icon,
                              size: 25,
                              color: _tab == index ? p.blue : p.secondary,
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
                            fontWeight: _tab == index
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: _tab == index ? p.blue : p.secondary,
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
      color: p.tab,
      border: BorderDirectional(end: BorderSide(color: p.separator)),
    ),
    child: SafeArea(
      child: SizedBox(
        width: 204,
        child: ListView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
              child: Row(
                children: [
                  const IconTile(
                    CupertinoIcons.lock_shield,
                    TileTone.blue,
                    size: 34,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      'Kagaz',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: p.label,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final (index, icon, selectedIcon, label) in _destinations)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Semantics(
                  selected: _tab == index,
                  child: CupertinoButton(
                    key: ValueKey('vault-tab-$index'),
                    borderRadius: BorderRadius.circular(10),
                    color: _tab == index ? p.blueTint : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    onPressed: () => _switchTab(index),
                    child: Row(
                      children: [
                        Icon(
                          _tab == index ? selectedIcon : icon,
                          size: 20,
                          color: _tab == index ? p.blue : p.secondary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: _tab == index ? p.blue : p.label,
                              fontWeight: _tab == index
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
    ),
  );
}
