/// Sums explicit durations in recipe instructions. This is not an elapsed
/// recipe time: untimed work, overlap between steps and ambiguous timings are
/// not known.
class RecipeCookEstimate {
  const RecipeCookEstimate._(this.minimumSeconds, this.maximumSeconds,
      this.timedSteps, this.totalSteps);

  final int minimumSeconds, maximumSeconds, timedSteps, totalSteps;

  static final _duration = RegExp(
    r'\b([0-9]+(?:[.,][0-9]+)?)(?:\s*(?:[-–—]|to)\s*([0-9]+(?:[.,][0-9]+)?))?\s*'
    r'(hours?|hrs?|h|minutes?|mins?|seconds?|secs?|s)\b\.?',
    caseSensitive: false,
  );
  static final _relativeBefore = RegExp(
    r'\b(?:at|after|within|by|up to|at most|at least|less than|more than|no more than|no less than)\s*$',
    caseSensitive: false,
  );
  static final _relativeAfter = RegExp(
    r'^\s*(?:less than|more than|before\s+(?:the end|the timer)\b|earlier\b|per\b|on each side\b|each side\b|or so\b)',
    caseSensitive: false,
  );
  static final _sequence = RegExp(r'\b(?:then|followed by)\b', caseSensitive: false);
  static final _alternatives = RegExp(r'\b(?:or|while|simultaneously)\b', caseSensitive: false);

  static RecipeCookEstimate? fromSteps(Iterable<String> steps) {
    var minimum = 0, maximum = 0, timed = 0, count = 0;
    for (final step in steps) {
      if (step.trim().isEmpty) continue;
      count++;
      final timing = _stepTime(step);
      if (timing == null) continue;
      timed++;
      minimum += timing.$1;
      maximum += timing.$2;
    }
    return timed == 0 ? null : RecipeCookEstimate._(minimum, maximum, timed, count);
  }

  static (int, int)? _stepTime(String step) {
    final hits = <({int start, int end, int low, int high, int factor})>[];
    for (final match in _duration.allMatches(step)) {
      final before = step.substring(0, match.start);
      final after = step.substring(match.end);
      if (before.endsWith('/') || _relativeBefore.hasMatch(before) ||
          _relativeAfter.hasMatch(after)) {
        continue;
      }
      double? parse(String? amount) => double.tryParse((amount ?? '').replaceAll(',', '.'));
      final lower = parse(match.group(1));
      final upper = parse(match.group(2)) ?? lower;
      final unit = match.group(3)!.toLowerCase();
      final factor = unit.startsWith('h') ? 3600 : unit.startsWith('m') ? 60 : 1;
      if (lower == null || upper == null || lower <= 0 || upper < lower ||
          upper * factor > 72 * 3600) {
        continue;
      }
      final low = (lower * factor).round();
      final high = (upper * factor).round();
      if (low > 0) {
        hits.add((start: match.start, end: match.end, low: low, high: high, factor: factor));
      }
    }
    if (hits.isEmpty) return null;
    var low = hits.first.low, high = hits.first.high;
    for (var i = 1; i < hits.length; i++) {
      final previous = hits[i - 1], current = hits[i];
      final between = step.substring(previous.end, current.start).trim();
      // Compound durations such as "1 hour 30 minutes", or explicit sequences.
      if ((between.isEmpty && previous.factor > current.factor) ||
          (_sequence.hasMatch(between) && !_alternatives.hasMatch(between))) {
        low += current.low;
        high += current.high;
      } else if (previous.low == current.low && previous.high == current.high &&
          !_alternatives.hasMatch(between)) {
        // A printed timing badge and its instruction often repeat the same time.
        continue;
      } else {
        // Avoid treating competing or overlapping timings as consecutive.
        return null;
      }
    }
    return (low, high);
  }

  String get duration {
    final low = minimumSeconds, high = maximumSeconds;
    if (low == high) return _format(low);
    if (low % 60 == 0 && high % 60 == 0 && high < 3600) {
      return '${low ~/ 60}–${high ~/ 60} min';
    }
    return '${_format(low)}–${_format(high)}';
  }

  String get summary => 'Cook estimate from timed steps: $duration ($timedSteps of $totalSteps steps)';

  static String _format(int seconds) {
    final hours = seconds ~/ 3600, minutes = seconds ~/ 60 % 60, rest = seconds % 60;
    return [
      if (hours > 0) '$hours hr',
      if (minutes > 0) '$minutes min',
      if (rest > 0) '$rest sec',
    ].join(' ');
  }
}
