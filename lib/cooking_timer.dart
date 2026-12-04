enum CookingTimerPhase { idle, running, paused, finished }

typedef CookingTimerReading = ({
  CookingTimerPhase phase,
  int seconds,
});

/// Elapsed time comes from a monotonic clock, not the system wall clock.
class CookingCountdown {
  CookingCountdown(this._nowMicros);

  static const limit = Duration(hours: 24);
  final int Function() _nowMicros;
  bool _active = false;
  int _remainingMicros = 0;
  int? _startedAt;

  int get _left {
    final start = _startedAt;
    if (start == null) return _remainingMicros;
    final spent = _nowMicros() - start;
    if (spent <= 0) return _remainingMicros;
    return spent >= _remainingMicros ? 0 : _remainingMicros - spent;
  }

  CookingTimerReading get reading {
    final micros = _left;
    final phase = !_active ? CookingTimerPhase.idle
        : micros == 0 ? CookingTimerPhase.finished
        : _startedAt == null ? CookingTimerPhase.paused
        : CookingTimerPhase.running;
    return (
      phase: phase,
      seconds: (micros + Duration.microsecondsPerSecond - 1) ~/
          Duration.microsecondsPerSecond,
    );
  }

  void start(Duration duration) {
    if (duration <= Duration.zero || duration > limit) {
      throw ArgumentError.value(duration, 'duration', 'Choose up to 24 hours.');
    }
    _active = true;
    _remainingMicros = duration.inMicroseconds;
    _startedAt = _nowMicros();
  }

  void pause() {
    if (!_active || _startedAt == null) return;
    _remainingMicros = _left;
    _startedAt = null;
  }

  void resume() {
    if (reading.phase == CookingTimerPhase.paused) _startedAt = _nowMicros();
  }

  void clear() {
    _active = false;
    _remainingMicros = 0;
    _startedAt = null;
  }

  static String display(int seconds) {
    String two(int value) => value.toString().padLeft(2, '0');
    final hours = seconds ~/ 3600;
    final minutes = two(seconds ~/ 60 % 60);
    final remainder = two(seconds % 60);
    return hours == 0 ? '$minutes:$remainder' : '$hours:$minutes:$remainder';
  }
}
