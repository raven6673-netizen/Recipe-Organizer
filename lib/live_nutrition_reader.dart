import 'package:flutter/foundation.dart';

import 'live_text_engine.dart';

/// Reads a Nutrition Facts table from live frames by voting on values,
/// not on text.
///
/// On a curved can every frame cuts a table row in a different place
/// ("15mg", "6%35mg 12%", "15mg 6%35mg 12%"), so the raw text never agrees
/// from one frame to the next. Inside one frame the geometry is consistent:
/// each value is paired with the nutrient name on its row, and the pairs
/// (nutrient, amount, % Daily Value) are voted on across frames.
class LiveNutritionReader {
  static const nutrients = [
    'Calories', 'Total Fat', 'Saturated Fat', 'Trans Fat', 'Cholesterol', 'Sodium',
    'Total Carbohydrate', 'Dietary Fiber', 'Total Sugars', 'Added Sugars', 'Protein',
    'Vitamin D', 'Calcium', 'Iron', 'Potassium',
  ];
  static final _keys = [for (final name in nutrients) name.toLowerCase()];
  static final _value = RegExp(r'(\d+(?:[.,]\d+)?)\s*(mcg|mg|g)\b|(\d{1,3})\s*%', caseSensitive: false);
  static final _calories = RegExp(r'\b(\d{1,4})\b');

  final _amounts = <String, Map<String, int>>{};
  final _percents = <String, Map<String, int>>{};
  int frames = 0;

  /// The nutrient a line starts with, allowing for misreads ("Tdtal Fat").
  static String? nutrientOf(String text) {
    final clean = text.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    String? best;
    var score = 0.72;
    for (final name in _keys) {
      for (var length = name.length - 2; length <= name.length + 2; length++) {
        if (length < 4 || length > clean.length) continue;
        final similarity = LiveText.similarity(clean.substring(0, length), name);
        if (similarity >= score) {
          score = similarity;
          best = name;
        }
      }
    }
    return best;
  }

  void add(LiveFrame frame) {
    final names = <(String, LiveLine)>[];
    final values = <LiveLine>[];
    for (final line in frame.lines) {
      final name = nutrientOf(line.text);
      if (name != null) {
        names.add((name, line));
      } else if (_value.hasMatch(line.text)) {
        values.add(line);
      }
    }
    if (names.length < 3) return;
    frames++;
    final heights = [for (final (_, line) in names) line.box.height]..sort();
    final height = heights[heights.length ~/ 2];
    // A tilted or curved table moves the value column up or down against
    // the names: try offsets and keep the one that pairs the most values.
    LiveLine? owner(LiveLine value, double offset) {
      LiveLine? best;
      var gap = 0.35 * height;
      for (final (_, line) in names) {
        final distance = (line.box.centerY - (value.box.centerY + offset)).abs();
        if (line.box.left < value.box.left && distance <= gap) {
          gap = distance;
          best = line;
        }
      }
      return best;
    }
    var offset = 0.0, paired = -1;
    for (var step = -12; step <= 12; step++) {
      final d = step * height / 8;
      final count = values.where((value) => owner(value, d) != null).length;
      if (count > paired || (count == paired && d.abs() < offset.abs())) {
        paired = count;
        offset = d;
      }
    }
    for (final (name, line) in names) {
      final parts = [line, for (final value in values) if (identical(owner(value, offset), line)) value]
        ..sort((a, b) => a.box.left.compareTo(b.box.left));
      final row = parts.map((part) => part.text).join(' ').replaceAll('|', ' ');
      if (name == 'calories') {
        final number = _calories.firstMatch(row)?.group(1);
        if (number != null) _vote(_amounts, name, number);
        continue;
      }
      final matches = _value.allMatches(row).toList();
      final percent = matches.where((match) => match[3] != null).firstOrNull;
      // The per-serving amount comes before the first percent; an amount
      // after it is the per-container column of a two-column label.
      final amount = matches.where((match) => match[1] != null && (percent == null || match.end <= percent.start)).lastOrNull;
      if (amount != null && _plausible(name, amount[1]!, amount[2]!)) {
        _vote(_amounts, name, '${amount[1]!.replaceAll(',', '.')}${amount[2]!.toLowerCase()}');
      }
      // US labels give no % Daily Value for these: a percent here is a
      // neighbouring row's.
      if (percent != null && !_noPercent.contains(name) && !percent[3]!.startsWith(RegExp(r'0\d'))) {
        _vote(_percents, name, '${percent[3]}%');
      }
    }
  }

  /// US labels give no % Daily Value for these (protein only rarely): a
  /// percent read beside them is a neighbouring row's.
  static const _noPercent = {'trans fat', 'total sugars', 'protein'};

  /// FDA Daily Values, to check an amount against its percent.
  static const _daily = {
    'total fat': (78.0, 'g'), 'saturated fat': (20.0, 'g'), 'cholesterol': (300.0, 'mg'),
    'sodium': (2300.0, 'mg'), 'total carbohydrate': (275.0, 'g'), 'dietary fiber': (28.0, 'g'),
    'added sugars': (50.0, 'g'), 'vitamin d': (20.0, 'mcg'), 'calcium': (1300.0, 'mg'),
    'iron': (18.0, 'mg'), 'potassium': (4700.0, 'mg'),
  };

  static const _wholeMilligrams = {'cholesterol', 'sodium', 'calcium', 'potassium'};

  static const _grams = {'total fat', 'saturated fat', 'trans fat', 'total carbohydrate', 'dietary fiber',
    'total sugars', 'added sugars', 'protein'};

  /// The unit each nutrient is printed in, and amounts a serving can hold:
  /// "67635mg" is "6%35mg" misread, "04mg" a smudged "0.4mg".
  static bool _plausible(String name, String number, String unit) {
    final text = number.replaceAll(',', '.');
    if (RegExp(r'^0\d').hasMatch(text)) return false;
    final value = double.tryParse(text);
    if (value == null) return false;
    final lower = unit.toLowerCase();
    final expected = _grams.contains(name) ? 'g' : (name == 'vitamin d' ? 'mcg' : 'mg');
    if (lower != expected && !(name == 'vitamin d' && lower == 'mg')) return false;
    // US labels print these in whole milligrams: "Calcium 0.4mg" is the
    // Iron row's amount read beside the wrong name.
    if (_wholeMilligrams.contains(name) && value != value.roundToDouble()) return false;
    return switch (lower) {
      'g' => value <= 100,
      'mg' => value <= 5000,
      _ => value <= 2000,
    };
  }

  /// Whether an amount and its percent agree (labels round both).
  static bool _consistent(String name, String amount, String percent) {
    final daily = _daily[name];
    final value = double.tryParse(amount.replaceAll(RegExp(r'[a-z]'), ''));
    final shown = double.tryParse(percent.replaceAll('%', ''));
    if (daily == null || value == null || shown == null) return true;
    final expected = value / daily.$1 * 100;
    return (expected - shown).abs() <= 2 + shown * 0.25;
  }

  @visibleForTesting
  Map<String, Map<String, int>> get debugVotes => {
        for (final e in _amounts.entries) '${e.key} amount': e.value,
        for (final e in _percents.entries) '${e.key} %': e.value,
      };

  static void _vote(Map<String, Map<String, int>> votes, String name, String value) =>
      votes.putIfAbsent(name, () => {}).update(value, (count) => count + 1, ifAbsent: () => 1);

  /// The winning value per nutrient. A value that won for a neighbouring
  /// row with more votes is that row's (a reading that straddled two rows),
  /// and a winner must beat the runner-up.
  Map<String, String> _winners(Map<String, Map<String, int>> votes) {
    final ranked = {
      for (final entry in votes.entries)
        entry.key: (entry.value.entries.toList()..sort((a, b) => b.value.compareTo(a.value))),
    };
    final winners = <String, String>{};
    for (final name in _keys) {
      final options = ranked[name];
      if (options == null) continue;
      final index = _keys.indexOf(name);
      final neighbours = [if (index > 0) _keys[index - 1], if (index + 1 < _keys.length) _keys[index + 1]];
      final kept = [
        for (final option in options)
          if (!neighbours.any((other) {
            final top = ranked[other]?.first;
            // Neighbouring rows can print the same value (Total Fat 5%,
            // Saturated Fat 5%): only a much weaker reading is the
            // neighbour's.
            return top != null && top.key == option.key && top.value > 2 * option.value;
          }))
            option,
      ];
      if (kept.isEmpty) continue;
      final best = kept.first;
      final runnerUp = kept.length > 1 ? kept[1].value : 0;
      final total = options.fold(0, (sum, option) => sum + option.value);
      // A rare misread must not win just because the right value was
      // another row's.
      if (best.value > runnerUp && best.value >= 2 && best.value * 3 >= total) winners[name] = best.key;
    }
    return winners;
  }

  /// Rows in label order ("Total Fat 3g 4%"; "Total Fat 4%" when only the
  /// percent was read clearly), or empty if too little was read.
  String get text {
    final amounts = _winners(_amounts), percents = _winners(_percents);
    // An amount that disagrees with its percent ("Dietary Fiber 15g 3%")
    // came from another row; the percent is the better-read of the two.
    amounts.removeWhere((key, amount) => percents[key] != null && !_consistent(key, amount, percents[key]!));
    // A row whose small amount was never read clearly still shows its
    // percent, for the person to add the amount from the package.
    final rows = [
      for (final (index, key) in _keys.indexed)
        if (amounts[key] != null || (key != 'calories' && percents[key] != null))
          [
            nutrients[index],
            if (amounts[key] case final amount?) amount,
            if (key != 'calories') if (percents[key] case final percent?) percent,
          ].join(' '),
    ];
    return rows.length < 2 ? '' : ['Nutrition Facts', ...rows].join('\n');
  }
}
