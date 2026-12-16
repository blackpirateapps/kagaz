import 'dart:async';

/// Checks elapsed time on resume as Android can suspend Dart timers.
class InactivityLock {
  InactivityLock(this.onTimeout, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const timeout = Duration(minutes: 5);
  final void Function() onTimeout;
  final DateTime Function() _now;
  DateTime? _deadline;
  Timer? _timer;

  void activity() {
    if (checkExpired()) return;
    _deadline = _now().add(timeout);
    _timer ??= Timer(timeout, _checkTimer);
  }

  bool checkExpired() {
    final deadline = _deadline;
    if (deadline == null || _now().isBefore(deadline)) return false;
    stop();
    onTimeout();
    return true;
  }

  void _checkTimer() {
    _timer = null;
    if (!checkExpired() && _deadline != null) {
      _timer = Timer(_deadline!.difference(_now()), _checkTimer);
    }
  }

  void stop() {
    _deadline = null;
    _timer?.cancel();
    _timer = null;
  }
}
