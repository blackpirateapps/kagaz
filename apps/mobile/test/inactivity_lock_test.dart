import 'package:flutter_test/flutter_test.dart';
import 'package:kagaz/vault/inactivity_lock.dart';

void main() {
  testWidgets('input extends the deadline and background time counts', (
    tester,
  ) async {
    var locks = 0;
    final idle = InactivityLock(() => locks++, now: tester.binding.clock.now);
    addTearDown(idle.stop);
    idle.activity();
    await tester.pump(const Duration(minutes: 4));
    idle.activity();
    await tester.pump(const Duration(minutes: 1));
    expect(idle.checkExpired(), isFalse);
    await tester.pump(const Duration(minutes: 4));
    expect(locks, 1);
    expect(idle.checkExpired(), isFalse);
  });

  test('resume checks the deadline even when the timer has been suspended', () {
    var now = DateTime.utc(2026), locks = 0;
    final idle = InactivityLock(() => locks++, now: () => now);
    idle.activity();
    now = now.add(const Duration(minutes: 5));
    expect(idle.checkExpired(), isTrue);
    expect(locks, 1);
  });
}
