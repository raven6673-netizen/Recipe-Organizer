import 'ingredient.dart';
import 'pantry_database.dart';
import 'pantry_food_type.dart';

enum PantryIngredientStatus { onHand, checkAmount, needMore, missing }

typedef PantryIngredientMatch = ({
  String ingredient,
  PantryIngredientStatus status
});

class PantryRecipeMatcher {
  PantryRecipeMatcher(Iterable<PantryItem> pantry, DateTime today) {
    final items = pantry.toList();
    _brands = {for (final item in items) if (item.brand.trim().isNotEmpty) item.brand};
    for (final item in items) {
      if (!isOnHand(item, today)) continue;
      final unit = _unit(item.unit);
      // An item is found by its name and by what it is ("black pepper").
      for (final key in keysOf(item)) {
        final stock = _stock.putIfAbsent(key, () => {});
        stock.update(unit.group, (value) => value + item.quantity * unit.factor,
            ifAbsent: () => item.quantity * unit.factor);
        _display.putIfAbsent(key, () => item.name.trim());
      }
      final name = _name(item.name);
      // A household's own "counts as" replaces the name for matching.
      final corrected = item.foodType.trim().isNotEmpty;
      if (name.isNotEmpty && !corrected) _addProduct(name, productWords(item.name, brand: item.brand));
      final type = _typeOf(item);
      if (type != null) _addProduct(_name(type), productWords(type));
    }
  }

  Set<String> _brands = {};

  void _addProduct(String key, List<String> words) {
    final head = headWord(words);
    if (head != null) _products.putIfAbsent(key, () => (words: words.toSet(), head: head));
  }

  String? _typeOf(PantryItem item) => PantryFoodTypes.of(item, knownBrands: _brands)?.type;

  /// The keys an item is found under: its name, and its food type.
  Set<String> keysOf(PantryItem item) => {
    if (_name(item.name).isNotEmpty && item.foodType.trim().isEmpty) _name(item.name),
    if (_typeOf(item) case final type?) if (_name(type).isNotEmpty) _name(type),
  };

  final _display = <String, String>{};

  /// The in-stock pantry product a recipe line refers to, as the pantry
  /// names it, or null. Water and other staples are not pantry products.
  String? pantryNameFor(String line) {
    final key = pantryKeyFor(line);
    return key == null ? null : _display[key];
  }

  /// The [nameKey] of the in-stock pantry product a recipe line refers to.
  String? pantryKeyFor(String line) {
    final ingredient = Ingredient.parse(line);
    var name = _name(ingredient.name);
    if (_staples.contains(name)) return null;
    if (!_stock.containsKey(name)) name = _closest(ingredient.name) ?? name;
    return _stock.containsKey(name) ? name : null;
  }

  /// How a pantry product name is keyed: lowercased, singular, no notes.
  static String nameKey(String productName) => _name(productName);

  /// Pantry names keyed like [_stock], with their words for looser matching.
  final _products = <String, ({Set<String> words, String head})>{};

  /// Ingredients nobody keeps in a pantry list.
  static const _staples = {'water', 'ice water', 'hot water', 'cold water', 'warm water'};

  /// Words that describe preparation or size, not which food it is.
  static const _descriptors = {
    'fresh', 'freshly', 'ground', 'dried', 'dry', 'chopped', 'minced', 'diced', 'sliced',
    'thinly', 'finely', 'roughly', 'coarsely', 'julienned', 'grated', 'shredded', 'crushed',
    'softened', 'melted', 'divided', 'large', 'small', 'medium', 'heaping', 'level', 'packed',
    'low', 'sodium', 'reduced', 'unsalted', 'salted', 'boneless', 'skinless', 'about',
    'optional', 'plus', 'more', 'for', 'to', 'taste', 'serving', 'garnish', 'very', 'fine',
    'room', 'temperature', 'cold', 'warm', 'hot', 'whole', 'raw', 'cooked', 'peeled',
    'tablespoon', 'teaspoon', 'cup', 'tbsp', 'tsp', 'ounce', 'oz', 'pound', 'lb', 'gram', 'g',
    'a', 'an', 'the', 'of', 'and', 'i', 'like',
    'can', 'jar', 'bag', 'box', 'bottle', 'package', 'packet', 'bundle', 'bunch', 'container',
  };

  /// Words on a product label that do not name the food.
  static const _labelWords = {
    'classic', 'original', 'style', 'premium', 'pure', 'organic', 'natural', 'brand',
    'grinder', 'flake', 'leaf', 'value', 'great', 'fl', 'oz', 'g', 'ml', 'lb', 'ct', 'pack',
  };

  static bool isOnHand(PantryItem item, DateTime today) =>
      item.quantity.isFinite &&
      item.quantity > 0 &&
      item.expiryOn(today) != PantryExpiry.past;

  final _stock = <String, Map<String, double>>{};

  List<PantryIngredientMatch> match(Iterable<String> ingredients) {
    // Each recipe is independent. Repeated mentions within it share the same stock.
    final remaining = <(String, String), double>{};
    final results = <PantryIngredientMatch>[];
    for (final line in ingredients) {
      final text = line.trim();
      if (text.isEmpty || text.endsWith(':')) continue;
      final ingredient = Ingredient.parse(line);
      var name = _name(ingredient.name);
      if (_staples.contains(name)) {
        results.add((ingredient: line, status: PantryIngredientStatus.onHand));
        continue;
      }
      if (!_stock.containsKey(name)) name = _closest(ingredient.name) ?? name;
      final stock = _stock[name];
      final unit = _unit(ingredient.unit);
      final amount = ingredient.quantity;
      PantryIngredientStatus status;
      if (stock == null) {
        status = PantryIngredientStatus.missing;
      } else if (amount == null || !stock.containsKey(unit.group)) {
        status = PantryIngredientStatus.checkAmount;
      } else {
        final key = (name, unit.group);
        final available = remaining[key] ?? stock[unit.group]!;
        final needed = amount * unit.factor;
        if (available + 1e-9 >= needed) {
          status = PantryIngredientStatus.onHand;
          remaining[key] = available - needed;
        } else {
          status = stock.length > 1
              ? PantryIngredientStatus.checkAmount
              : PantryIngredientStatus.needMore;
          remaining[key] = 0;
        }
      }
      results.add((ingredient: line, status: status));
    }
    return results;
  }

  /// The pantry key whose product name contains every word of the recipe
  /// line, and whose main word the line also uses. "olive oil" finds
  /// "Extra Light Olive Oil"; "rice" does not find "rice flour", and
  /// "garlic cloves" does not find "Garlic Powder". "A or B" tries both.
  String? _closest(String ingredientName) {
    String? best;
    var bestExtra = 1 << 30;
    for (final option in ingredientName.toLowerCase().split(RegExp(r'\s+or\s+'))) {
      final wanted = recipeWords(option);
      if (wanted.isEmpty) continue;
      for (final MapEntry(key: key, value: product) in _products.entries) {
        if (!wanted.contains(product.head) || !product.words.containsAll(wanted)) continue;
        final extra = product.words.length - wanted.length;
        if (extra < bestExtra || (extra == bestExtra && key.compareTo(best!) < 0)) {
          best = key;
          bestExtra = extra;
        }
      }
    }
    return best;
  }

  static List<String> _words(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'[0-9]+(?:[.,/][0-9]+)?'), ' ')
      .split(RegExp(r"[^a-z']+"))
      .map((word) => word.replaceAll("'", ''))
      .where((word) => word.isNotEmpty)
      .map(_singular)
      .toList();

  /// The words that name the food in a recipe line.
  static Set<String> recipeWords(String text) =>
      _words(text.split(',').first).where((word) => !_descriptors.contains(word)).toSet();

  /// The words of a pantry product name, without its brand or package size.
  static List<String> productWords(String name, {String brand = ''}) {
    final brandWords = _words(brand).toSet();
    // "Tuna in Water", "Pasta with Chicken": what follows is packing or extras.
    final main = name.split(',').first.split(RegExp(r'\s+(?:in|with)\s+', caseSensitive: false)).first;
    return _words(main)
        .where((word) => !brandWords.contains(word))
        .toList();
  }

  /// The last word that names the food, so "Chicken Broth Classic" is broth.
  static String? headWord(List<String> words) {
    for (final word in words.reversed) {
      if (!_labelWords.contains(word)) return word;
    }
    return null;
  }

  static String _singular(String word) {
    if (word.length <= 3) return word;
    if (RegExp(r'(?:toes|ches|shes|xes|zzes)$').hasMatch(word)) return word.substring(0, word.length - 2);
    if (word.endsWith('ies')) return '${word.substring(0, word.length - 3)}y';
    const irregular = {'leaves': 'leaf', 'loaves': 'loaf', 'halves': 'half'};
    if (irregular[word] case final single?) return single;
    if (word.endsWith('s') && !RegExp(r'(?:ss|us|is)$').hasMatch(word)) return word.substring(0, word.length - 1);
    return word;
  }

  static ({String group, double factor}) _unit(String value) {
    final lower = value.trim().toLowerCase();
    final unit = Ingredient.aliases[lower] ?? lower;
    final factor = Ingredient.factors[unit];
    if (factor != null) {
      const mass = {'g', 'kg', 'oz', 'lb'};
      return (group: mass.contains(unit) ? 'mass' : 'volume', factor: factor);
    }
    return (
      group:
          {'', 'each', 'count', 'ct'}.contains(unit) ? 'count' : 'other:$unit',
      factor: 1
    );
  }

  static String _name(String value) {
    final name = value
        .toLowerCase()
        .split(',')
        .first
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceFirst(RegExp(r'\s+to taste\s*$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Normalize common whole-food plurals without matching partial product names.
    if (RegExp(r'(?:tomatoes|potatoes|ches|shes|xes|zzes)$').hasMatch(name)) {
      return name.substring(0, name.length - 2);
    }
    if (name.endsWith('berries')) {
      return '${name.substring(0, name.length - 3)}y';
    }
    if (name.length > 3 &&
        name.endsWith('s') &&
        !name.endsWith('molasses') &&
        !RegExp(r'(?:ss|us|is)$').hasMatch(name)) {
      return name.substring(0, name.length - 1);
    }
    return name;
  }
}
