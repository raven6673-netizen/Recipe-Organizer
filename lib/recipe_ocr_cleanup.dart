/// One change made to recognized text, shown to the user in the review.
typedef OcrFix = ({String from, String to});

/// Fixes OCR slips that have only one sensible reading on a recipe card.
///
/// Deliberately narrow. Anything that could be read two ways, such as
/// "2/4" (2¼? 2/4?) or "14 teaspoon" (¼? 1/4? 14?), is left for the person
/// reviewing the scan, because guessing could silently change a quantity.
class RecipeOcrCleanup {
  const RecipeOcrCleanup._();

  static const _units = [
    'cups', 'cup', 'teaspoons', 'teaspoon', 'tablespoons', 'tablespoon',
    'tsp', 'tbsp', 'ounces', 'ounce', 'oz', 'pounds', 'pound', 'lbs', 'lb',
    'pints', 'pint', 'quarts', 'quart', 'sticks', 'stick', 'cloves', 'clove',
    'cans', 'can', 'packages', 'package', 'eggs', 'egg', 'pinch', 'dash',
  ];

  /// "I cup", "Icup", "legg", "| teaspoon": a letter or bar read in place of
  /// the digit 1, directly before a unit. A letter in front ("small egg",
  /// "fill cups") means it is part of a word, so it is left alone.
  static final _oneAsLetter = RegExp(
    "(?<![A-Za-z0-9'’])([Il|]) ?(?=(?:${_units.map(_anyCase).join('|')})(?![A-Za-z]))",
  );

  /// "1'/2" for 1½: the raised 1 of the fraction read as an apostrophe.
  static final _mixedFraction = RegExp(r"(?<![\d/])(\d{1,2})['’‘`´] ?/ ?([2348])(?![\d/])");

  static String _anyCase(String unit) =>
      '[${unit[0].toUpperCase()}${unit[0]}]${unit.substring(1)}';

  /// Returns the cleaned text and every change, in reading order.
  static ({String text, List<OcrFix> fixes}) apply(String text) {
    final fixes = <OcrFix>[];
    final lines = text.split('\n').map((line) {
      var cleaned = line.replaceAllMapped(_mixedFraction, (m) {
        final to = '${m[1]} 1/${m[2]}';
        fixes.add((from: m[0]!, to: to));
        return to;
      });
      cleaned = cleaned.replaceAllMapped(_oneAsLetter, (m) {
        final unit = cleaned.substring(m.end).split(RegExp(r'[^A-Za-z]')).first;
        fixes.add((from: '${m[0]}$unit', to: '1 $unit'));
        return '1 ';
      });
      return cleaned;
    }).toList();
    return (text: lines.join('\n'), fixes: fixes);
  }

  /// The review note: "Fixed 3 likely misreads: “I cup” → “1 cup”, …".
  static String describe(List<OcrFix> fixes) {
    final shown = fixes.take(3).map((fix) => '“${fix.from}” → “${fix.to}”').join(', ');
    final more = fixes.length > 3 ? ', and ${fixes.length - 3} more' : '';
    final count = fixes.length == 1 ? '1 likely misread' : '${fixes.length} likely misreads';
    return 'Fixed $count: $shown$more. Check them against the original.';
  }
}
