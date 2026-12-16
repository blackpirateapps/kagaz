import 'package:cupertino_ui/cupertino_ui.dart';

import '../vault/driver.dart';
import 'design.dart';

/// Keeps only screen constructors and opaque IDs across an automatic lock.
/// Factories must not capture a mounted widget, document, or decrypted draft.
class VaultScreen extends RouteSettings {
  const VaultScreen(this.page, {this.sheet = false}) : resume = null;
  const VaultScreen.action(this.resume) : page = null, sheet = false;
  final VoidCallback? resume;
  final Widget? Function(VaultDriver)? page;
  final bool sheet;

  bool reopen(NavigatorState navigator, VaultDriver driver) {
    if (resume case final action?) {
      action();
      return true;
    }
    final screen = page!(driver);
    if (screen == null) return false;
    if (sheet) {
      showVaultPopup<void>(
        context: navigator.overlay!.context,
        settings: this,
        barrierDismissible: false,
        builder: (_) => screen,
      );
    } else {
      navigator.push(
        CupertinoPageRoute<dynamic>(settings: this, builder: (_) => screen),
      );
    }
    return true;
  }
}

/// Re-enters a flow through the rebuilt parent, preserving its result handler.
VaultScreen? resumeFrom<S extends State>(S parent, void Function(S) open) {
  final key = parent.widget.key;
  if (key is! GlobalKey) return null;
  return VaultScreen.action(() {
    final current = key.currentState;
    if (current is S) open(current);
  });
}

/// Bind only the route arguments here. A closure created alongside a page
/// builder can otherwise share its captured document or preview file.
VaultScreen? resumeWith<S extends State, A>(
  S parent,
  A arguments,
  void Function(S, A) open,
) => resumeFrom(parent, (current) => open(current, arguments));

class ScreenHistory extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];

  List<VaultScreen> snapshot() => [
    for (final route in _routes)
      if (route.settings case final VaultScreen screen) screen,
  ];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
  }
}

class PreviewLocation {
  bool renaming = false;
}

class DocumentLocation {
  final key = GlobalKey();
  final rows = <String, GlobalKey>{};
}

class VaultHomeLocation {
  final listKey = GlobalKey();
  final inboxKey = GlobalKey();
  var pane = DocumentLocation();
  int tab = 0;
  bool autoImport = false, inboxFromVault = false;
  String? documentId;
}
