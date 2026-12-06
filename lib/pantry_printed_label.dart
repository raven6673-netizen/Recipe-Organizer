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
  nutritionOnly('Nutrition Facts only'),
  ingredientsOnly('Ingredients only'),
  nutrition('Nutrition Facts and ingredients'),
  wraparound('Turn the can to read the ingredients'),
  claimsOnly('Claims and warnings'),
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
  static final _ingredients = RegExp(r'^(?:[iIlL1]ngredients?)\b\s*[:;]?\s*', caseSensitive: false);
  /// Whether text starts with an "Ingredients" heading.
  static bool isIngredientsHeading(String text) => _ingredients.hasMatch(text.trimLeft());

  static final _claim = RegExp(
    r'^(?:(?:not|isn.t)\s+|no\s+\w+\s+ingredients\b|'
    r'may\s+(?:also\s+)?contain\b|contains\b|allergen(?:s| information)?\b|'
    r'caution\b|warning\b|do\s+not\s+use\b|keep\s+(?:refrigerated|frozen)\b|refrigerate\s+after\b|'
    r'(?:produced|made|manufactured|processed)\b.*\b(?:facility|line|equipment|dedicated)\b)',
    caseSensitive: false,
  );
  static final _footer = RegExp(
    r'^(?:distributed by|imported by|manufactured by|made in|filled at least|product sold by|'
    r'product may settle|for nutrition information\b|for recipe inspiration|scan the code|visit\b|call\b|@|https?://|www\.)',
    caseSensitive: false,
  );
  static final _directionStart = RegExp(
    r'^(?:(?:\d{1,2}[.)]?\s+)?(?:bring|add|boil|cook|preheat|heat|pour|mix|stir|place|combine|remove|rinse|drain)\b|'
    r'(?:(?:cooking|preparation)\s+)?(?:directions|instructions)\b)',
    caseSensitive: false,
  );

  static List<String> _lines(String text) => text.split(RegExp(r'\r?\n'))
      .map((line) => line.trim()).where((line) => line.isNotEmpty).take(140).toList();

  static List<String> _joinWrappedFreeClaims(List<String> lines) {
    final free = RegExp(r'^[-‐‑–]?\s*free[.!]*$', caseSensitive: false);
    final endingDash = RegExp(r'\s*[-‐‑–]\s*$');
    final startDash = RegExp(r'^[-‐‑–]\s*');
    final joined = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (i + 1 < lines.length && free.hasMatch(lines[i + 1])) {
        final candidate = '${line.replaceFirst(endingDash, '')} '
            '${lines[i + 1].replaceFirst(startDash, '')}';
        if (DietaryCheck.isStandaloneFreeClaim(candidate)) {
          joined.add(candidate);
          i++;
          continue;
        }
      }
      joined.add(line);
    }
    return joined;
  }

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

  static final _glutenCertification = RegExp(
    r'^certified\s+gluten[\s‐‑–-]+free(?:\s*[®™])?(?:\s+gfco\.org)?$',
    caseSensitive: false,
  );
  // Recognize the explicit claim in this exact front-label product title;
  // never infer a claim from a brand, catalog name, or an ingredient phrase.
  static final _hoisinFrontTitle = RegExp(
    r'^(?:kikkoman[®™]?\s+)?(gluten[\s‐‑–-]+free)\s+hoisin\s+sauce[®™]?$',
    caseSensitive: false,
  );

  static List<String> _normalizeGlutenLabelLayouts(List<String> lines) {
    final result = <String>[];
    for (var i = 0; i < lines.length; i++) {
      String? claim;
      var last = i;
      for (var end = i; end < lines.length && end < i + 4; end++) {
        final phrase = lines.sublist(i, end + 1).join(' ');
        if (_glutenCertification.hasMatch(phrase)) {
          claim = i == end && DietaryCheck.isStandaloneFreeClaim(phrase)
              ? phrase
              : 'Certified Gluten-Free';
        } else if (_hoisinFrontTitle.firstMatch(phrase) case final match?) {
          claim = match[1];
        } else {
          continue;
        }
        last = end;
      }
      result.add(claim ?? lines[i]);
      i = last;
    }
    return result;
  }

  static String frontClaims(String text) {
    final lines = _joinClaimQualifiers(_joinWrappedFreeClaims(
      _normalizeGlutenLabelLayouts(_lines(text)),
    ));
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
    if (panel == PantryPackagePanel.claimsOnly) {
      final claims = frontClaims(text);
      return claims.isEmpty ? const {} : {PantryLabelField.claims: claims};
    }
    if (panel == PantryPackagePanel.nutritionOnly) {
      final nutrition = suggest(PantryPackagePanel.nutrition, text)[PantryLabelField.nutrition];
      return nutrition == null ? const {} : {PantryLabelField.nutrition: nutrition};
    }
    if (panel == PantryPackagePanel.ingredientsOnly) {
      final fields = suggest(
        PantryPackagePanel.nutrition,
        _repairIngredientsHeading(text),
      );
      return {for (final field in [
        PantryLabelField.ingredients,
        PantryLabelField.claims,
      ]) if (fields[field] case final value?) field: value};
    }
    final separated = _splitInlineWarnings(text);
    final lines = _joinClaimQualifiers(_joinWrappedFreeClaims(_lines(separated)));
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
        // A standalone badge ends its own statement, even without a period.
        if (_claimLine(line) ||
            (claims.isNotEmpty && !claims.last.endsWith('.') &&
                !DietaryCheck.isStandaloneFreeClaim(claims.last))) {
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
    final separated = _splitInlineWarnings(text);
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

  // In the explicitly selected ingredient photo only, recover the heading
  // when OCR misses its first few letters. Leave the list itself uncorrected.
  static String _repairIngredientsHeading(String text) {
    final lines = _lines(text);
    if (lines.any(_ingredients.hasMatch)) return text;
    final fuzzy = RegExp(
      r'^[a-z1]{1,4}redients?\s*[:;]\s*(.+)$',
      caseSensitive: false,
    );
    final matches = <int, String>{};
    for (var i = 0; i < lines.length; i++) {
      final value = fuzzy.firstMatch(lines[i])?.group(1);
      if (value != null && (value.contains(',') ||
          (i + 1 < lines.length && lines[i + 1].contains(',')))) {
        matches[i] = value;
      }
    }
    if (matches.length != 1) return text;
    final match = matches.entries.single;
    lines[match.key] = 'Ingredients: ${match.value}';
    return lines.join('\n');
  }

  static String _splitInlineWarnings(String text) => text.replaceAllMapped(
    RegExp(
      r'([.;])\s+(?=(?:contains|may\s+(?:also\s+)?contain)\s*:)',
      caseSensitive: false,
    ),
    (match) => '${match[1]}\n',
  );

  /// Keep previous reviewed warnings instead of replacing them with a side photo.
  /// Do not split multi-line warnings into independent statements.
  static String? mergeClaims(String previous, String reviewed) {
    final blocks = <String>{
      ...previous.trim().split(RegExp(r'\n[ \t]*\n')),
      reviewed.trim(),
    }..remove('');
    final combined = blocks.join('\n\n');
    return combined.length <= maxLength ? combined : null;
  }

  static String _bounded(Iterable<String> lines) {
    final value = lines.join('\n');
    return value.length <= maxLength ? value : '';
  }
}
