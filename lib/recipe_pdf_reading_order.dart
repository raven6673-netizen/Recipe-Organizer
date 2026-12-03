import 'dart:math' as math;
import 'dart:ui';

/// A recognized word and its bounds in the rasterized PDF page.
class RecipeOcrWord {
  const RecipeOcrWord(this.text, this.bounds);
  final String text;
  final Rect bounds;
}

/// Orders explicitly headed side-by-side recipe sections for review.
/// If there is no clear pair of headings, retains the recognizer's own text.
class RecipePdfReadingOrder {
  static String _heading(String text) =>
      text.trim().toLowerCase().replaceFirst(RegExp(r'[:.]$'), '');

  static const _instructions = {'steps', 'instructions', 'directions', 'method', 'preparation'};
  static const _footer = {'notes', 'tips', 'nutrition', 'servings', 'equipment'};

  static List<List<RecipeOcrWord>> _rows(Iterable<RecipeOcrWord> input) {
    final ordered = input.toList()
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));
    final rows = <List<RecipeOcrWord>>[];
    for (final word in ordered) {
      if (rows.isNotEmpty) {
        final first = rows.last.first.bounds;
        final tolerance = math.min(first.height, word.bounds.height) * 0.55;
        if ((first.center.dy - word.bounds.center.dy).abs() <= tolerance) {
          rows.last.add(word);
          continue;
        }
      }
      rows.add([word]);
    }
    for (final row in rows) {
      row.sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
    }
    return rows;
  }

  static String _line(List<RecipeOcrWord> row) => row.map((word) => word.text).join(' ');

  static String arrange(String raw, Iterable<RecipeOcrWord> input) {
    final words = input.where((w) => w.bounds.height > 0 && w.text.trim().isNotEmpty).toList()
      ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));
    for (final left in words.where((w) => _heading(w.text) == 'ingredients')) {
      for (final right in words.where((w) => _instructions.contains(_heading(w.text)))) {
        final height = math.max(left.bounds.height, right.bounds.height);
        final split = right.bounds.left - height * 0.65;
        if (right.bounds.left - left.bounds.left < height * 5 ||
            (right.bounds.center.dy - left.bounds.center.dy).abs() > height * 0.7) {
          continue;
        }

        final top = math.max(left.bounds.center.dy, right.bounds.center.dy) + height * 0.5;
        final body = words.where((w) => w.bounds.center.dy > top);
        final footerRows = _rows(body).where((row) =>
            row.length == 1 && row.first.bounds.left < split &&
            _footer.contains(_heading(row.first.text)));
        final bottom = footerRows.isEmpty ? double.infinity : footerRows.first.first.bounds.top;
        final candidate = body.where((w) => w.bounds.center.dy < bottom);
        final ingredientRows = _rows(candidate.where((w) => w.bounds.center.dx < split));
        final stepRows = _rows(candidate.where((w) => w.bounds.center.dx >= split));
        if (ingredientRows.isEmpty || stepRows.isEmpty) continue;

        final prefix = _rows(words.where((w) =>
            w.bounds.center.dy < math.min(left.bounds.center.dy, right.bounds.center.dy) - height * 0.5));
        final ingredients = <String>[];
        var previousStartsWithAmount = false;
        final amount = RegExp(r'^(?:\d|[¼½¾⅓⅔⅛⅜⅝⅞])');
        for (final row in ingredientRows) {
          final text = _line(row);
          final hasAmount = amount.hasMatch(text);
          final isIndented = row.first.bounds.left > left.bounds.left + height * 1.5;
          if (ingredients.isNotEmpty && previousStartsWithAmount && isIndented && !hasAmount) {
            ingredients[ingredients.length - 1] += ' $text';
          } else {
            ingredients.add(text);
            previousStartsWithAmount = hasAmount;
          }
        }

        final steps = stepRows.map(_line).toList();
        final numbered = RegExp(r'^(\d{1,2})[.)]?\s+\S');
        final numbers = steps.map((line) => numbered.firstMatch(line)?.group(1))
            .whereType<String>().map(int.parse).toList();
        final groups = <String>[];
        final sequential = numbers.length >= 2 && numbers.first == 1 &&
            List.generate(numbers.length, (i) => numbers[i] == i + 1).every((ok) => ok);
        for (final line in steps) {
          if (sequential && groups.isNotEmpty && !numbered.hasMatch(line)) {
            groups[groups.length - 1] += ' $line';
          } else {
            groups.add(line);
          }
        }

        return [
          ...prefix.map(_line),
          'Ingredients',
          ...ingredients,
          'Instructions',
          ...groups,
          ..._rows(body.where((w) => w.bounds.center.dy >= bottom)).map(_line),
        ].join('\n');
      }
    }
    return raw;
  }
}
