import 'pantry_printed_label.dart';

enum PantryDietFlag { noClaim, printedClaim, ingredient, advisory, conflicting }

class PantryDietary {
  const PantryDietary._(this.gluten, this.dairy);

  final PantryDietFlag gluten, dairy;

  static final _glutenClaim = RegExp(r'\bgluten[\s‐‑–-]*free\b', caseSensitive: false);
  static final _dairyClaim = RegExp(r'\bdairy[\s‐‑–-]*free\b', caseSensitive: false);
  static final _glutenTerms = RegExp(
    r'\b(?:wheat|barley|rye|triticale|spelt|durum|semolina|farro|bulgur|einkorn|emmer|'
    r'gluten|malt(?:ed)?(?:\s+(?:extract|flavor|flavour|syrup|vinegar))?)\b',
    caseSensitive: false,
  );
  static final _dairyTerms = RegExp(
    r'\b(?:dairy|milk|whey|casein(?:ate)?s?|lactose|buttermilk|butter|ghee|cream|cheese|'
    r'yog[hu]?urt|curds?|kefir)\b', caseSensitive: false,
  );
  static final _plantTerms = RegExp(
    r'\b(?:coconut|oat|soy|soya|almond|rice|cashew|pea|hemp|plant[- ]based|peanut|'
    r'sunflower|cocoa|cacao|shea|apple)\s+(?:milk|butter|cream|cheese|yog[hu]?urt)\b',
    caseSensitive: false,
  );
  static final _warning = RegExp(
    r'\b(?:may (?:also )?contain|may be present|shared (?:line|equipment)|'
    r'facilit(?:y|ies)|equipment|handles|cross[ -]contact|traces of)\b',
    caseSensitive: false,
  );
  static final _processStatement = RegExp(
    r'^\s*(?:made|manufactured|processed|produced|packed)\b', caseSensitive: false,
  );
  static final _negatedFree = RegExp(
    r'\b(?:not|isn.t|non)[ -]+(?:certified\s+)?(?:gluten|dairy)[\s‐‑–-]*free\b',
    caseSensitive: false,
  );
  static final _negativeSource = RegExp(
    r'\b(?:does not contain|contains? no|no|without|free from)\s+'
    r'(?:added\s+)?(?:wheat|barley|rye|milk|dairy|gluten)(?:\s+ingredients?)?\b|'
    r'\b(?:wheat|milk|lactose)[\s‐‑–-]+free\b|'
    r'\b(?:lactose[\s‐‑–-]+free)\b',
    caseSensitive: false,
  );

  static PantryDietary fromLabel(Map<PantryLabelField, String> label) {
    final claims = label[PantryLabelField.claims] ?? '';
    final ingredients = label[PantryLabelField.ingredients] ?? '';
    return PantryDietary._(
      _evaluate(claims, ingredients, _glutenClaim, _glutenTerms, dairy: false),
      _evaluate(claims, ingredients, _dairyClaim, _dairyTerms, dairy: true),
    );
  }

  static PantryDietFlag _evaluate(String claims, String ingredients, RegExp freeClaim,
      RegExp terms, {required bool dairy}) {
    var printedClaim = false, ingredient = false, advisory = false;
    void scan(String source, {required bool claimField}) {
      // Split at sentence or label-heading boundaries. Preserve wrapped warning
      // lines, e.g. "May contain\nmilk", so they remain advisory.
      final normalized = source.replaceAll(RegExp(r'[\r\n]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ').trim();
      final sections = normalized.split(RegExp(
        r'[.!;]+(?=\s|$)|(?=\b(?:may (?:also )?contain|allergens?\s*:|contains\s*:|(?:made|manufactured|processed|produced|packed)\s+(?:in|on|with)\b))',
        caseSensitive: false,
      ));
      for (final section in sections) {
        if (section.trim().isEmpty) continue;
        final negated = _negatedFree.allMatches(section)
            .any((m) => freeClaim.hasMatch(m.group(0)!));
        final cleanNegation = section.replaceAll(_negatedFree, ' ');
        final isAdvisory = _warning.hasMatch(cleanNegation);
        if (negated) advisory = true;
        if (claimField && !isAdvisory && !_processStatement.hasMatch(cleanNegation) &&
            freeClaim.hasMatch(cleanNegation)) {
          printedClaim = true;
        }
        var evidence = cleanNegation.replaceAll(freeClaim, ' ')
            .replaceAll(_negativeSource, ' ');
        if (dairy) evidence = evidence.replaceAll(_plantTerms, ' ');
        if (terms.hasMatch(evidence)) {
          if (isAdvisory) {
            advisory = true;
          } else {
            ingredient = true;
          }
        }
      }
    }

    scan(claims, claimField: true);
    scan(ingredients, claimField: false);
    if (printedClaim && (ingredient || advisory)) return PantryDietFlag.conflicting;
    if (ingredient) return PantryDietFlag.ingredient;
    if (advisory) return PantryDietFlag.advisory;
    return printedClaim ? PantryDietFlag.printedClaim : PantryDietFlag.noClaim;
  }

  String get glutenLabel => _text('gluten', gluten);
  String get dairyLabel => _text('dairy', dairy);

  static String _text(String item, PantryDietFlag flag) => switch (flag) {
    PantryDietFlag.noClaim => 'No $item-free claim recorded',
    PantryDietFlag.printedClaim => 'Label says $item-free',
    PantryDietFlag.ingredient => 'Check $item: ingredient or “contains” text flagged',
    PantryDietFlag.advisory => 'Check $item: label warning flagged',
    PantryDietFlag.conflicting => 'Check $item: claim and warning both recorded',
  };
}
