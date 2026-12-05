import 'pantry_database.dart';
import 'pantry_printed_label.dart';

/// Where a pantry item's food type came from, shown beside it.
enum PantryFoodTypeSource { household, name, nameAndLabel, label, category }

/// What a pantry product is, for matching recipes: "Mccormick Pure
/// Ground Black Pepper" is black pepper, "Birria Bomb" is a birria
/// seasoning. A household's own correction always wins.
typedef PantryFoodType = ({String type, PantryFoodTypeSource source});

class PantryFoodTypes {
  const PantryFoodTypes._();

  /// Words that say how a product is sold or marketed, not what it is.
  static const _marketing = {
    'extra', 'light', 'pure', 'ground', 'coarse', 'fine', 'classic', 'original', 'premium',
    'organic', 'natural', 'real', 'whole', 'crispy', 'crunchy', 'homestyle', 'ultimate',
    'imp', 'imported', 'grinder', 'flakes', 'flake', 'leaves', 'leaf', 'pieces', 'wild',
    'caught', 'in', 'water', 'brand', 'flavoured', 'flavored', 'style', 'less', 'sodium',
    'reduced', 'low', 'calorie', 'free', 'all', 'purpose', 'the', 'and', 'with', 'of',
    'oz', 'fl', 'g', 'ml', 'lb', 'ct', 'pack', 'great', 'value', 'gourmet', 'plain', 'a', 'an',
  };

  /// Words that already say what kind of food a name is.
  static const _kinds = {
    'seasoning', 'rub', 'blend', 'mix', 'spice', 'sauce', 'powder', 'oil', 'vinegar', 'wine',
    'broth', 'stock', 'salt', 'pepper', 'sugar', 'honey', 'juice', 'paste', 'gravy',
    'marinade', 'dressing', 'crumbs', 'yeast', 'pasta', 'potatoes', 'potato', 'seed', 'seeds',
    'paprika', 'cumin', 'coriander', 'oregano', 'basil', 'parsley', 'cinnamon', 'cloves',
    'clove', 'chives', 'marjoram', 'mustard', 'polenta', 'tuna', 'bacon', 'onions', 'onion',
    'tomatoes', 'tomato', 'garlic', 'dessert', 'gelatin', 'nonpareils', 'smoke',
  };

  /// Minor additives a single-ingredient label still lists.
  static final _additive = RegExp(
    r'anticaking|anti-caking|prussiate|silicate|dextrose|potassium iodide|'
    r'sorbitan|preservative|to prevent caking|color added|\bless than\b',
    caseSensitive: false,
  );

  /// The household's correction, or a type worked out from the label,
  /// the product name, or the category. [knownBrands] are the brands of the
  /// whole pantry, so "Mccormick" is removed even where no brand was saved.
  static PantryFoodType? of(PantryItem item, {Set<String> knownBrands = const {}}) {
    final saved = item.foodType.trim();
    if (saved.isNotEmpty) return (type: saved, source: PantryFoodTypeSource.household);

    final fromName = nameType(item.name, brand: item.brand, knownBrands: knownBrands);
    final single = singleIngredient(item.displayedLabel(PantryLabelField.ingredients)?.text ?? '');
    if (single != null && (fromName == null || !_words(fromName).any(_words(single).contains))) {
      // The label names one food the product name does not mention.
      return (type: single, source: PantryFoodTypeSource.label);
    }
    if (fromName != null && single != null) {
      // The label's one ingredient is in the name: "Smoked paprika", PAPRIKA.
      return (type: fromName, source: PantryFoodTypeSource.nameAndLabel);
    }
    if (fromName != null && _words(fromName).any(_kinds.contains)) {
      return (type: fromName, source: PantryFoodTypeSource.name);
    }
    final kind = _categoryKind(item.category) ??
        _ingredientKind(item.displayedLabel(PantryLabelField.ingredients)?.text ?? '');
    if (kind != null) {
      final base = fromName == null ? '' : _words(fromName).where((word) => !_brandish.contains(word)).join(' ');
      return (type: base.isEmpty ? kind : '$base $kind', source: PantryFoodTypeSource.category);
    }
    return fromName == null ? null : (type: fromName, source: PantryFoodTypeSource.name);
  }

  /// Words in branded product names that are names, not food.
  static const _brandish = {'bomb', 'bombs', 'hot', 'lil', 'champion', 'magma', 'aftersauce', 'steel', 'dust'};

  /// Words that name a general kind of product, not a particular food.
  static const _generic = {'seasoning', 'sauce', 'mix', 'blend', 'rub', 'spice'};

  /// The product name without brand, size or marketing words. Brands are
  /// removed as whole phrases ("Taco Bell", never every "taco"), and kept
  /// when they are the food itself ("Old Bay Seasoning").
  static String? nameType(String name, {String brand = '', Set<String> knownBrands = const {}}) {
    var text = ' ${_words(name.replaceAll(RegExp(r'\([^)]*\)'), ' ')).join(' ')} ';
    text = text.replaceAll(RegExp(r' (?:sugar|salt|fat|gluten|dairy) free '), ' ');
    final cut = RegExp(r' (?:with|in) ').firstMatch(text.trim().isEmpty ? '' : text.substring(1));
    if (cut != null && cut.start > 0) text = ' ${text.substring(1, cut.start + 1)} ';
    final phrases = {
      for (final value in [brand, ...knownBrands])
        for (final part in value.split(','))
          if (_words(part).isNotEmpty) ' ${_words(part).join(' ')} ',
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    var unbranded = text;
    for (final phrase in phrases) {
      unbranded = unbranded.replaceAll(phrase, ' ');
    }
    String clean(String value) => value.split(' ')
        .where((word) => word.isNotEmpty && !_marketing.contains(word))
        .join(' ');
    final result = clean(unbranded);
    final words = result.split(' ').where((word) => word.isNotEmpty).toSet();
    if (words.isEmpty || _generic.containsAll(words)) {
      // Only "seasoning" is left: the brand is the food ("Old Bay").
      final kept = clean(text);
      return kept.isEmpty ? null : kept;
    }
    return result;
  }

  /// The one food on a label such as "SALT, YELLOW PRUSSIATE OF SODA
  /// (ANTICAKING AGENT)." or "Black Pepper", or null for a mixture.
  static String? singleIngredient(String ingredients) {
    final text = ingredients.replaceAll(RegExp(r'^\s*ingredients?\s*:\s*', caseSensitive: false), '');
    final parts = text
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .split(RegExp(r'[,.;]'))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(part) && !_additive.hasMatch(part))
        .toList();
    if (parts.length != 1) return null;
    final words = _words(parts.single);
    return words.isEmpty || words.length > 3 ? null : words.join(' ');
  }

  /// A label that is mostly spices, salt and dried aromatics is a seasoning.
  static String? _ingredientKind(String ingredients) {
    final lower = ingredients.toLowerCase();
    final hits = ['salt', 'garlic', 'onion', 'paprika', 'pepper', 'spice', 'cumin', 'chili', 'oregano']
        .where(lower.contains).length;
    return hits >= 3 ? 'seasoning' : null;
  }

  static String? _categoryKind(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('season') || lower.contains('spice')) return 'seasoning';
    if (lower.contains('sauce') || lower.contains('condiment')) return 'sauce';
    if (lower.contains('gravy')) return 'gravy';
    if (lower.contains('drink')) return 'drink mix';
    if (lower.contains('wine')) return 'cooking wine';
    return null;
  }

  static List<String> _words(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'\b\d+(?:\.\d+)?\s*(?:oz|fl oz|g|ml|lb|ct)\b'), ' ')
      .replaceAll(RegExp(r'[’]'), "'")
      .split(RegExp(r"[^\p{L}'-]+", unicode: true))
      .map((word) => word.replaceAll(RegExp(r"^['-]+|['-]+$"), '').replaceAll("'s", '').replaceAll("'", ''))
      .where((word) => word.isNotEmpty)
      .toList();
}
