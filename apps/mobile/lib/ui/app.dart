import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../vault/driver.dart';
import 'account.dart';
import 'design.dart';
import 'documents.dart';

class KagazApp extends StatefulWidget {
  const KagazApp({
    super.key,
    required this.driver,
    this.start = true,
    this.observeLifecycle = true,
  });
  final VaultDriver driver;
  final bool start, observeLifecycle;

  @override
  State<KagazApp> createState() => _KagazAppState();
}

class _KagazAppState extends State<KagazApp> with WidgetsBindingObserver {
  late VaultStage _stage = widget.driver.stage;
  var _navigation = GlobalKey<NavigatorState>();
  bool _obscured = false;

  @override
  void initState() {
    super.initState();
    if (widget.observeLifecycle) WidgetsBinding.instance.addObserver(this);
    widget.driver.addListener(_changed);
    if (widget.start) unawaited(widget.driver.start());
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_stage != widget.driver.stage) {
        _stage = widget.driver.stage;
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
          : AccountGate(key: ValueKey(_stage), driver: driver, stage: _stage),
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
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final p = Palette(context);
    return CupertinoPageScaffold(
      backgroundColor: p.canvas,
      child: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                VaultList(driver: widget.driver),
                Settings(driver: widget.driver),
              ],
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.tab,
              border: Border(
                top: BorderSide(
                  color: p.separator,
                  width: 1 / MediaQuery.devicePixelRatioOf(context),
                ),
              ),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
            ),
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(21, 5, 21, 5),
              child: Row(
                children: [
                  for (final (index, icon, selectedIcon, label) in [
                    (0, CupertinoIcons.lock, CupertinoIcons.lock_fill, 'Vault'),
                    (
                      1,
                      CupertinoIcons.gear_alt,
                      CupertinoIcons.gear_alt_fill,
                      'Settings',
                    ),
                  ])
                    Expanded(
                      child: Semantics(
                        selected: _tab == index,
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size.fromHeight(48),
                          onPressed: () {
                            FocusManager.instance.primaryFocus?.unfocus();
                            setState(() => _tab = index);
                          },
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            width: double.infinity,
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
                                Icon(
                                  _tab == index ? selectedIcon : icon,
                                  size: 25,
                                  color: _tab == index ? p.blue : p.secondary,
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
          ),
        ],
      ),
    );
  }
}
