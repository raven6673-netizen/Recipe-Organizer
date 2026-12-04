import 'ingredient.dart';
import 'pantry_database.dart';

enum PantryIngredientStatus { onHand, checkAmount, needMore, missing }

typedef PantryIngredientMatch = ({
  String ingredient,
  PantryIngredientStatus status
});

class PantryRecipeMatcher {
  PantryRecipeMatcher(Iterable<PantryItem> pantry, DateTime today) {
    for (final item in pantry) {
      final name = _name(item.name);
      if (name.isEmpty || !isOnHand(item, today)) continue;
      final unit = _unit(item.unit);
      final stock = _stock.putIfAbsent(name, () => {});
      stock.update(unit.group, (value) => value + item.quantity * unit.factor,
          ifAbsent: () => item.quantity * unit.factor);
    }
  }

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
      final name = _name(ingredient.name);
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
