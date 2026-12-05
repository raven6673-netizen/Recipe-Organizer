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
    'crisp', 'tenderizer', 'popcorn', 'soup',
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

    final ingredients = item.displayedLabel(PantryLabelField.ingredients)?.text ?? '';
    final named = nameType(item.name, brand: item.brand, knownBrands: knownBrands);
    final fromName = named == null ? null : refine(named, ingredients: ingredients);
    final single = singleIngredient(ingredients);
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
    final kind = _categoryKind(item.category) ?? _ingredientKind(ingredients) ?? _shelfKind(item);
    if (kind != null) {
      final base = fromName ?? '';
      return (type: base.isEmpty ? kind : refine('$base $kind', ingredients: ingredients),
          source: PantryFoodTypeSource.category);
    }
    return fromName == null ? null : (type: fromName, source: PantryFoodTypeSource.name);
  }

  /// Product-line nicknames: names, not food ("Birria Bomb", "Magma Hot sauce").
  static const _brandish = {
    'bomb', 'bombs', 'lil', 'champion', 'magma', 'aftersauce', 'steel', 'dust', 'panda',
    'summit', 'pokemon', 'shaped', 'pour', 'over', 'movie', 'theater',
  };

  /// Turns a cleaned-up name into what a recipe would call it.
  static String refine(String type, {String ingredients = ''}) {
    var words = _words(type);
    // Drop a nickname only when what is left still says what kind of
    // product it is: "Champion chicken" alone must not become "chicken".
    final food = words.where((word) => !_brandish.contains(word)).toList();
    if (food.any(_kinds.contains)) words = food;
    // "Kosher" certifies most products; it names a kind only of salt.
    words = [
      for (var i = 0; i < words.length; i++)
        if (words[i] != 'kosher' || (i + 1 < words.length && words[i + 1] == 'salt')) words[i],
    ];
    if (words.contains('mashed') && words.contains('potatoes')) return 'mashed potatoes';
    if (words.isNotEmpty && words.last == 'popcorn') {
      return words.length > 1 && {'butter', 'kettle', 'caramel', 'cheddar'}.contains(words[words.length - 2])
          ? '${words[words.length - 2]} popcorn' : 'popcorn';
    }
    if (words.length == 1 && words.single == 'crumbs') return 'bread crumbs';
    final lower = ingredients.toLowerCase();
    var result = words.join(' ');
    if (result.endsWith('cooking wine') && !words.contains('rice') && RegExp(r'\brice\b').hasMatch(lower) &&
        !words.contains('sherry')) {
      result = 'rice cooking wine';
    }
    // Pasta packed in stock is a soup: "Chicken stock, enriched pasta, ...".
    final first = lower.split(RegExp(r'[,(]')).first.trim();
    if ((words.contains('pasta') || words.contains('noodles')) && !words.contains('soup') &&
        RegExp(r'\b(?:stock|broth)\b').hasMatch(first)) {
      final meat = first.split(RegExp(r'\s+')).first;
      result = '${meat == 'stock' || meat == 'broth' ? '' : '$meat '}$result soup';
    }
    return result;
  }

  /// A spice-shelf item, or one served by the quarter teaspoon, is a seasoning.
  static String? _shelfKind(PantryItem item) {
    if (item.location.toLowerCase().contains('spice')) return 'seasoning';
    final nutrition = item.displayedLabel(PantryLabelField.nutrition)?.text.toLowerCase() ?? '';
    return RegExp(r'serving size:?\s*(?:1/4|1/2|1/8|¼|½)\s*tsp').hasMatch(nutrition) ? 'seasoning' : null;
  }

  /// Words that name a general kind of product, not a particular food.
  static const _generic = {'seasoning', 'sauce', 'mix', 'blend', 'rub', 'spice'};

  /// The product name without brand, size or marketing words. Brands are
  /// removed as whole phrases ("Taco Bell", never every "taco"), and kept
  /// when they are the food itself ("Old Bay Seasoning").
  static String? nameType(String name, {String brand = '', Set<String> knownBrands = const {}}) {
    var text = ' ${_words(name.replaceAll(RegExp(r'\([^)]*\)'), ' ')).join(' ')} ';
    text = text.replaceAll(RegExp(r' (?:sugar|salt|fat|gluten|dairy) free '), ' ');
    final cut = RegExp(r' (?:with|in|con) ').firstMatch(text.trim().isEmpty ? '' : text.substring(1));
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
