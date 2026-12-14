import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/ui/anchored_menu.dart';

void main() {
  testWidgets('overflow fits above its trigger and dismisses without a choice', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const triggerKey = ValueKey('trigger');
    String? selected;

    await tester.pumpWidget(
      CupertinoApp(
        theme: const CupertinoThemeData(brightness: Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: const EdgeInsets.only(bottom: 20),
            textScaler: TextScaler.linear(2),
          ),
          child: child!,
        ),
        home: CupertinoPageScaffold(
          child: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: OverflowMenuButton<String>(
                key: triggerKey,
                label: 'Folder actions',
                groups: const [
                  [
                    AnchoredMenuAction(
                      value: 'refresh',
                      label: 'Refresh Folder',
                      icon: CupertinoIcons.arrow_clockwise,
                    ),
                  ],
                  [
                    AnchoredMenuAction(
                      value: 'remove',
                      label: 'Remove Folder',
                      icon: CupertinoIcons.trash,
                      destructive: true,
                      enabled: false,
                    ),
                  ],
                ],
                onSelected: (value) => selected = value,
              ),
            ),
          ),
        ),
      ),
    );
    final trigger = find.byKey(triggerKey);
    final refresh = find.text('Refresh Folder');
    final remove = find.text('Remove Folder');

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(tester.getRect(remove).bottom, lessThan(tester.getRect(trigger).top));
    expect(tester.getRect(remove).right, lessThan(320));
    expect(tester.takeException(), isNull);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(refresh, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(refresh, findsNothing);

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(refresh, findsNothing);
    expect(selected, isNull);

    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(selected, 'refresh');
    expect(refresh, findsNothing);
  });
}
