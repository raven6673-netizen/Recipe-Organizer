import 'dart:convert';

enum PantryLabelField {
  nutrition('Nutrition Facts as printed'),
  ingredients('Ingredients as printed'),
  claims('Claims and warnings as printed'),
  directions('Cooking directions as printed');

  const PantryLabelField(this.title);
  final String title;
}

enum PantryPackagePanel {
  front('Front of package'),
  nutrition('Nutrition and ingredients'),
  directions('Cooking directions');

  const PantryPackagePanel(this.title);
  final String title;
}

class PantryPrintedLabel {
  static const maxLength = 4000;

  static String encode(Map<PantryLabelField, String> fields) {
    final payload = <String, String>{};
    for (final entry in fields.entries) {
      final value = entry.value.trim();
      if (value.length > maxLength) throw const FormatException('Package text too long');
      if (value.isNotEmpty) payload[entry.key.name] = value;
    }
    return jsonEncode(payload);
  }

  static Map<PantryLabelField, String> decode(String json) {
    final raw = jsonDecode(json);
    if (raw is! Map) throw const FormatException('Invalid saved package text');
    return {
      for (final field in PantryLabelField.values)
        if (raw[field.name] is String) field: raw[field.name] as String,
    };
  }

  static final _nutrition = RegExp(r'^nutrition facts\b', caseSensitive: false);
  static final _ingredients = RegExp(r'^ingredients?\b\s*:?\s*', caseSensitive: false);
  static final _claim = RegExp(
    r'^(?:certified\s+(?:gluten|dairy)[- ]free\b|(?:gluten|dairy)[- ]free\b|no\s+\w+\s+ingredients\b|'
    r'may\s+contain\b|contains\b|allergen(?:s| information)?\b|'
    r'(?:produced|made|manufactured|processed)\b.*\b(?:facility|line|equipment|dedicated)\b)',
    caseSensitive: false,
  );
  static final _footer = RegExp(
    r'^(?:distributed by|imported by|manufactured by|made in|filled at least|product sold by|'
    r'product may settle|for recipe inspiration|scan the code|visit\b|call\b|@|https?://|www\.)',
    caseSensitive: false,
  );
  static final _directionStart = RegExp(
    r'^(?:(?:\d{1,2}[.)]?\s+)?(?:bring|add|boil|cook|preheat|heat|pour|mix|stir|place|combine|remove|rinse|drain)\b|'
    r'(?:(?:cooking|preparation)\s+)?(?:directions|instructions)\b)',
    caseSensitive: false,
  );

  static List<String> _lines(String text) => text.split(RegExp(r'\r?\n'))
      .map((line) => line.trim()).where((line) => line.isNotEmpty).take(140).toList();

  static String frontClaims(String text) =>
      _lines(text).where(_claim.hasMatch).take(4).join('\n');

  static Map<PantryLabelField, String> suggest(PantryPackagePanel panel, String text) {
    final lines = _lines(text);
    if (panel == PantryPackagePanel.directions) {
      final start = lines.indexWhere(_directionStart.hasMatch);
      if (start < 0) return const {};
      final selected = lines.skip(start).takeWhile((line) => !_footer.hasMatch(line));
      return {PantryLabelField.directions: _bounded(selected)};
    }
    if (panel != PantryPackagePanel.nutrition) return const {};
    final nutrition = <String>[], ingredients = <String>[], claims = <String>[];
    PantryLabelField? active;
    for (final line in lines) {
      if (_footer.hasMatch(line)) {
        active = null;
        continue;
      }
      final ingredientHead = _ingredients.firstMatch(line);
      if (_nutrition.hasMatch(line)) {
        active = PantryLabelField.nutrition;
      } else if (ingredientHead != null) {
        active = PantryLabelField.ingredients;
        final value = line.substring(ingredientHead.end).trim();
        if (value.isNotEmpty) ingredients.add(value);
        continue;
      } else if (_claim.hasMatch(line)) {
        active = PantryLabelField.claims;
      }
      if (active == PantryLabelField.nutrition) nutrition.add(line);
      if (active == PantryLabelField.ingredients) ingredients.add(line);
      if (active == PantryLabelField.claims) {
        // Unheaded address/marketing text is not automatically a claim.
        if (_claim.hasMatch(line) || (claims.isNotEmpty && !claims.last.endsWith('.'))) {
          claims.add(line);
        } else {
          active = null;
        }
      }
    }
    return {
      if (nutrition.isNotEmpty) PantryLabelField.nutrition: _bounded(nutrition),
      if (ingredients.isNotEmpty) PantryLabelField.ingredients: _bounded(ingredients),
      if (claims.isNotEmpty) PantryLabelField.claims: _bounded(claims),
    };
  }

  static String _bounded(Iterable<String> lines) {
    final value = lines.join('\n');
    return value.length <= maxLength ? value : '';
  }
}
