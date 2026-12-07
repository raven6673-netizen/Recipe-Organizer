import 'dietary_watch.dart';
import 'live_text_engine.dart';
import 'pantry_printed_label.dart';

/// One allergen and where it was read: the package's own "Contains"
/// statement, or a word in the ingredient list ("Buttermilk").
class PantryAllergen {
  const PantryAllergen(this.name, {required this.stated, this.evidence = const []});
  final String name;

  /// Named in the package's "Contains" statement.
  final bool stated;

  /// Ingredient words that name it, when found in the list.
  final List<String> evidence;
}

/// What a package says about allergens, warnings and claims, read from the
/// printed ingredients and statements. Read from a scan, so it can miss or
/// misread text: it reports what was found, never that something is absent.
class PantryLabelReport {
  const PantryLabelReport({
    this.allergens = const [],
    this.mayContain = const [],
    this.warnings = const [],
    this.claims = const [],
  });

  final List<PantryAllergen> allergens;

  /// Cross-contact statements ("May contain peanuts", "Made in a facility
  /// that also processes tree nuts").
  final List<String> mayContain;

  /// Safety and storage statements ("Caution: edges are sharp when opened",
  /// "Do not use if tab is lifted", "Refrigerate after opening").
  final List<String> warnings;

  /// What the package claims ("Gluten free", "No colors from artificial
  /// sources", "Non-GMO").
  final List<String> claims;

  bool get isEmpty => allergens.isEmpty && mayContain.isEmpty && warnings.isEmpty && claims.isEmpty;

  /// The major food allergens the US FDA requires labels to name (milk,
  /// egg, fish, crustacean shellfish, tree nuts, peanuts, wheat, soy,
  /// sesame), in that order.
  static const major = [
    (DietaryWatch.dairy, 'Milk'),
    (DietaryWatch.egg, 'Egg'),
    (DietaryWatch.fish, 'Fish'),
    (DietaryWatch.crustacean, 'Shellfish'),
    (DietaryWatch.treeNuts, 'Tree nuts'),
    (DietaryWatch.peanuts, 'Peanuts'),
    (DietaryWatch.wheat, 'Wheat'),
    (DietaryWatch.soy, 'Soy'),
    (DietaryWatch.sesame, 'Sesame'),
  ];

  static final _sentence = RegExp(r'(?<=[.!])\s+|\n\s*\n');

  // "Contains: milk, egg" but not "Contains less than 2% of".
  static final _contains = RegExp(
    // The check sits before the spaces: after them, "\s*" could match
    // nothing and let " less than 2%" through.
    r'\bcontains?\b(?!\s*[:;]?\s*(?:less\b|2\s*%|\d|one or more\b|no\b|none\b))\s*[:;]?\s*([^.]+)',
    caseSensitive: false,
  );
  static final _mayContain = RegExp(
    r'\bmay\s+(?:also\s+)?contain\b|\b(?:made|manufactured|processed|produced|packed|packaged)\b[^.]*'
    r'\b(?:facility|equipment|line|plant)\b|\bshared\s+(?:equipment|facility|line)\b|\btraces?\s+of\b',
    caseSensitive: false,
  );
  static final _warning = RegExp(
    r'\bcaution\b|\bwarning\b|\bdo\s+not\b|\bkeep\s+(?:refrigerated|frozen|out\s+of\s+reach)\b|'
    r'\brefrigerate\s+after\s+opening\b|\bchoking\b|\bedges?\s+(?:are|may\s+be)\s+sharp\b|'
    r'\bnot\s+for\s+(?:infants|children)\b|\bif\s+(?:seal|safety\s+seal|tab)\b|\bconsult\b|\bbpa\b|'
    r'\bcook\s+thoroughly\b|\bkeep\s+(?:in\s+a\s+)?cool\b',
    caseSensitive: false,
  );
  static final _claim = RegExp(
    r'[\s‐‑–-]free\b|\bno\s+(?:artificial|added|preservatives?|colors?|msg|high\s+fructose|antibiotics|hormones)\b|'
    r'\bnon[\s‐‑–-]?gmo\b|\borganic\b|\bcertified\b|\bkosher\b|\bvegan\b|\bvegetarian\b|\bwhole\s+grains?\b|'
    r'\blow\s+(?:sodium|fat|sugar|calorie)\b|\breduced\s+(?:sodium|fat|sugar)\b|\b(?:good|excellent)\s+source\b|'
    r'\bnot\s+a\s+significant\s+source\b|\bnothing\s+artificial\b|\ball\s+natural\b|\bfrom\s+artificial\s+sources\b',
    caseSensitive: false,
  );

  /// Allergen, warning and claim statements among a live scan's lines,
  /// for a scan that read them beside the ingredient list (a can's caution
  /// text). A statement runs on to the line directly below it, with the
  /// same left edge, until its sentence ends ("CAUTION: EDGES ARE" /
  /// "SHARP WHEN OPENED."). Lines in [skip] (the ingredient list) are left.
  static List<String> statementLines(List<LiveResultLine> lines, {String skip = ''}) {
    // "DIST. BY", an address or a phone number ends a statement.
    final address = RegExp(
        r'\b(?:dist(?:ributed)?|manufactured|made|packed)\.?\s+(?:by|for)\b|\b[A-Z]{2}\s+\d{5}\b|\d{3}[-.\s]\d{3}[-.\s]\d{4}|\b(?:questions|comments|call)\b',
        caseSensitive: false);
    bool starts(String line) =>
        !PantryPrintedLabel.isIngredientsHeading(line) &&
        !skip.contains(line) &&
        // A cut-off piece ("CONTAINS I") is not a statement.
        RegExp(r'[A-Za-z]{2,}').allMatches(line).length >= 3 &&
        (_mayContain.hasMatch(line) || _warning.hasMatch(line) || _claim.hasMatch(line) ||
            RegExp(r'^\W*contains?\b(?!\s+less)', caseSensitive: false).hasMatch(line));
    final ordered = [for (final line in lines) if (line.settled) line]
      ..sort((a, b) => a.box.top.compareTo(b.box.top));
    final used = <LiveResultLine>{};
    final found = <String>[];
    for (final first in ordered) {
      if (used.contains(first) || !starts(first.text)) continue;
      used.add(first);
      final parts = [first.text.trim()];
      var last = first;
      final height = first.box.height;
      while (!RegExp(r'[.!?]$').hasMatch(parts.last) && parts.length < 4) {
        final next = ordered
            .where((line) =>
                !used.contains(line) &&
                !starts(line.text) &&
                !address.hasMatch(line.text) &&
                line.box.centerY > last.box.centerY + 0.5 * height &&
                line.box.top <= last.box.bottom + 1.5 * height &&
                (line.box.left - first.box.left).abs() <= (2 * height < 0.04 ? 0.04 : 2 * height))
            .firstOrNull;
        if (next == null) break;
        used.add(next);
        parts.add(next.text.trim());
        last = next;
      }
      final statement = parts.join(' ');
      // Read twice while the item turned: one is enough.
      if (!found.any((other) => LiveText.similarity(other, statement) >= 0.8)) found.add(statement);
    }
    return found;
  }

  static PantryLabelReport fromLabel(Map<PantryLabelField, String> label) =>
      of(ingredients: label[PantryLabelField.ingredients] ?? '', statements: label[PantryLabelField.claims] ?? '');

  /// [ingredients] is the ingredient list; [statements] is the printed
  /// claims and warnings text.
  static PantryLabelReport of({String ingredients = '', String statements = ''}) {
    String flat(String text) => text.replaceAll(RegExp(r'\s*\n\s*'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    // Wrapped lines of one sentence ("CONTAINS EGG, MILK, SOY AND" /
    // "WHEAT INGREDIENTS.") are read together.
    final sentences = <String>[
      for (final text in [statements, ingredients])
        for (final part in flat(text).split(_sentence))
          if (part.trim().isNotEmpty) part.trim(),
    ];
    final stated = <DietaryWatch>{};
    final mayContain = <String>[], warnings = <String>[], claims = <String>[];
    void add(List<String> list, String sentence) {
      final key = sentence.toLowerCase().replaceAll(RegExp(r'[^a-z0-9%]+'), ' ').trim();
      if (!list.any((other) => other.toLowerCase().replaceAll(RegExp(r'[^a-z0-9%]+'), ' ').trim() == key)) {
        list.add(sentence);
      }
    }

    final statementSentences = flat(statements).split(_sentence).where((part) => part.trim().isNotEmpty).toSet();
    for (final sentence in sentences) {
      final advisory = _mayContain.hasMatch(sentence);
      if (advisory) {
        add(mayContain, sentence);
      } else if (_contains.firstMatch(sentence) case final match?) {
        final listed = match.group(1)!;
        for (final (watch, _) in major) {
          if (DietaryCheck.fromLabel(watch, ingredients: listed).status == DietaryStatus.ingredient) {
            stated.add(watch);
          }
        }
      }
      if (_warning.hasMatch(sentence) && !advisory) add(warnings, sentence);
      // Claims come from the printed statements only: "Natural Flavor" in
      // an ingredient list is not a claim.
      if (statementSentences.contains(sentence) && _claim.hasMatch(sentence) && !advisory && !_warning.hasMatch(sentence)) {
        add(claims, sentence);
      }
    }

    final allergens = <PantryAllergen>[];
    for (final (watch, name) in major) {
      final terms = RegExp(r'\b(?:' + watch.terms + r')\b', caseSensitive: false);
      final found = DietaryCheck.fromLabel(watch, ingredients: ingredients).status == DietaryStatus.ingredient;
      final evidence = found
          ? {for (final match in terms.allMatches(ingredients)) _title(match.group(0)!)}.take(4).toList()
          : const <String>[];
      if (stated.contains(watch) || found) {
        allergens.add(PantryAllergen(name, stated: stated.contains(watch), evidence: evidence));
      }
    }
    return PantryLabelReport(allergens: allergens, mayContain: mayContain, warnings: warnings, claims: claims);
  }

  static String _title(String word) =>
      word.isEmpty ? word : word[0].toUpperCase() + word.substring(1).toLowerCase();
}
