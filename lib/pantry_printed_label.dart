import 'dietary_watch.dart';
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
  directions('Cooking directions'),
  wraparound('Ingredients around a can (multiple photos)');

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
    r'^(?:(?:not|isn.t)\s+|no\s+\w+\s+ingredients\b|'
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

  // OCR can wrap "not" or a manufacturing qualifier onto its own line.
  // Keep that qualifier attached; a fragment is not a product claim.
  static List<String> _joinClaimQualifiers(List<String> lines) {
    final qualifier = RegExp(
      r'^(?:not(?:\s+certified)?|isn.t|(?:made|manufactured|processed|produced|packed)\s+(?:in|on|with)(?:\s+(?:a|an|the|dedicated))*)\s*:?$',
      caseSensitive: false,
    );
    return [
      for (var i = 0; i < lines.length; i++)
        if (i + 1 < lines.length && qualifier.hasMatch(lines[i]) &&
            DietaryCheck.isStandaloneFreeClaim(lines[i + 1]))
          '${lines[i]} ${lines[++i]}'
        else
          lines[i],
    ];
  }

  static final _ingredientLimit = RegExp(
    r'^contains?\s+(?:(?:less|no more)\s+than\s+)?[0-9]+(?:[.,][0-9]+)?\s*%',
    caseSensitive: false,
  );
  static bool _claimLine(String line) =>
      (_claim.hasMatch(line) && !_ingredientLimit.hasMatch(line)) ||
      DietaryCheck.isStandaloneFreeClaim(line);

  static String frontClaims(String text) {
    final lines = _joinClaimQualifiers(_lines(text));
    final selected = <String>[];
    final wrapped = RegExp(r'^(?:may (?:also )?contain|contains?|allergens?)\s*:?$',
        caseSensitive: false);
    for (var i = 0; i < lines.length && selected.length < 16; i++) {
      final line = lines[i];
      if (!_claimLine(line)) continue;
      selected.add(line);
      if (wrapped.hasMatch(line) && i + 1 < lines.length && !_claimLine(lines[i + 1])) {
        selected.add(lines[++i]);
      }
    }
    return _bounded(selected);
  }

  static Map<PantryLabelField, String> suggest(PantryPackagePanel panel, String text) {
    final lines = _joinClaimQualifiers(_lines(text));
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
      } else if (_claimLine(line)) {
        active = PantryLabelField.claims;
      }
      if (active == PantryLabelField.nutrition) nutrition.add(line);
      if (active == PantryLabelField.ingredients) ingredients.add(line);
      if (active == PantryLabelField.claims) {
        // Unheaded address/marketing text is not automatically a claim.
        if (_claimLine(line) || (claims.isNotEmpty && !claims.last.endsWith('.'))) {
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

  /// The camera is aimed at ingredients. A continuation can lack a heading,
  /// but known nutrition/claim/footer headings still delimit its text.
  static ({String ingredients, String warnings, bool hasHeading}) ingredientsPhoto(
    String text,
  ) {
    final separated = text.replaceAllMapped(
      RegExp(r'([.;])\s+(?=(?:contains|may\s+contain)\s*:)', caseSensitive: false),
      (match) => '${match[1]}\n',
    );
    final lines = _lines(separated);
    final hasHeading = lines.any(_ingredients.hasMatch);
    final input = hasHeading ? separated : 'Ingredients:\n$separated';
    final fields = suggest(PantryPackagePanel.nutrition, input);
    final rawWarnings = fields[PantryLabelField.claims] ?? '';
    // Do not turn a cropped fragment into a new positive free-from claim.
    final warnings = rawWarnings.split('\n')
        .where((line) => !DietaryCheck.isStandaloneFreeClaim(line))
        .join('\n');
    return (
      ingredients: fields[PantryLabelField.ingredients] ?? '',
      warnings: warnings,
      hasHeading: hasHeading,
    );
  }

  static String _bounded(Iterable<String> lines) {
    final value = lines.join('\n');
    return value.length <= maxLength ? value : '';
  }
}
