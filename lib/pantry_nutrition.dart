class PantryNutritionRow {
  const PantryNutritionRow(this.nutrient, this.amount, this.dailyValue);
  final String nutrient, amount;
  final String? dailyValue;
}

class PantryNutritionLine {
  const PantryNutritionLine(this.text, this.left, this.top, this.bottom);

  final String text;
  final double left, top, bottom;
  double get center => (top + bottom) / 2;
  double get height => bottom - top;
}

class PantryNutritionTable {
  const PantryNutritionTable._(this.rows, this.unmatchedPercent);

  final List<PantryNutritionRow> rows;
  final bool unmatchedPercent;
  int get matchedCount => rows.where((row) => row.dailyValue != null).length;

  static const _amount = r'[0-9]+(?:[.,][0-9]+)?\s*(?:mcg|µg|μg|mg|g)';
  static const _value = r'[0-9]{1,4}(?:[.,][0-9]+)?\s*%';
  static const _nutrient =
      r'total fat|saturated fat|trans fat|cholesterol|sodium|total carbohydrate|'
      r'dietary fiber|soluble fiber|insoluble fiber|total sugars|added sugars|'
      r'sugar alcohol|protein|vitamin [a-k][0-9]*|calcium|iron|potassium|'
      r'magnesium|zinc|phosphorus|iodine|selenium|copper|manganese|chromium|'
      r'molybdenum|chloride|thiamin|riboflavin|niacin|folate|biotin|choline';
  static final _standard = RegExp(
    '^(\\s*(?:$_nutrient))\\s+((?:<\\s*)?$_amount)(?:\\s+($_value))?\$',
    caseSensitive: false,
  );
  static final _added = RegExp(
    '^includes\\s+($_amount)\\s+(added sugars)(?:\\s+($_value))?\$',
    caseSensitive: false,
  );
  static final _calories = RegExp(r'^(calories)\s+([0-9]+)$', caseSensitive: false);
  static final _anyValue = RegExp(_value);

  static PantryNutritionTable parse(String text) {
    final rows = <PantryNutritionRow>[];
    var unmatched = false;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
      final standard = _standard.firstMatch(line);
      final added = _added.firstMatch(line);
      final calories = _calories.firstMatch(line);
      if (standard != null) {
        rows.add(_row(standard.group(1)!, standard.group(2)!, standard.group(3)));
      } else if (added != null) {
        rows.add(_row(added.group(2)!, added.group(1)!, added.group(3)));
      } else if (calories != null) {
        rows.add(_row(calories.group(1)!, calories.group(2)!, null));
      } else if (_anyValue.hasMatch(line)) {
        // A detached or ambiguous value must never be assigned by row order.
        unmatched = true;
      }
    }
    return PantryNutritionTable._(rows, unmatched);
  }

  static PantryNutritionRow _row(String name, String amount, String? value) =>
      PantryNutritionRow(name.trim(), amount, value?.replaceAll(' ', ''));

  /// Join the OCR fragments that actually lie on the same printed row.
  static String alignLines(Iterable<PantryNutritionLine> input) {
    final lines = input.where((line) => line.height > 0 && line.text.trim().isNotEmpty).toList()
      ..sort((a, b) => a.center.compareTo(b.center));
    final rows = <List<PantryNutritionLine>>[];
    for (final line in lines) {
      if (rows.isEmpty) {
        rows.add([line]);
        continue;
      }
      final row = rows.last;
      final anchor = row.first;
      final smaller = anchor.height < line.height ? anchor.height : line.height;
      if ((anchor.center - line.center).abs() <= smaller * 0.42) {
        row.add(line);
      } else {
        rows.add([line]);
      }
    }
    return rows.map((row) {
      row.sort((a, b) => a.left.compareTo(b.left));
      return row.map((fragment) => fragment.text.trim()).join(' ');
    }).join('\n');
  }

  static String preferAligned(String raw, String? aligned) {
    if (aligned == null || aligned.isEmpty) return raw;
    final original = parse(raw), candidate = parse(aligned);
    if (candidate.matchedCount <= original.matchedCount) return raw;
    final originalAmounts = original.rows.map((r) => (r.nutrient.toLowerCase(), r.amount)).toSet();
    final candidateAmounts = candidate.rows.map((r) => (r.nutrient.toLowerCase(), r.amount)).toSet();
    final originalPairs = original.rows.where((r) => r.dailyValue != null)
        .map((r) => (r.nutrient.toLowerCase(), r.amount, r.dailyValue)).toSet();
    final candidatePairs = candidate.rows.where((r) => r.dailyValue != null)
        .map((r) => (r.nutrient.toLowerCase(), r.amount, r.dailyValue)).toSet();
    final candidateNutrients = candidate.rows.map((r) => r.nutrient.toLowerCase()).toSet();
    return candidateAmounts.containsAll(originalAmounts) &&
        candidatePairs.containsAll(originalPairs) &&
        candidateNutrients.length == candidate.rows.length ? aligned : raw;
  }
}
