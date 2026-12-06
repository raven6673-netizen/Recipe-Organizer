import 'recipe_lines.dart';

class Ingredient {
  const Ingredient(this.original, this.quantity, this.unit, this.name);
  final String original, unit, name;
  final double? quantity;
  static const factors = <String, double>{'tsp': 4.92892159375, 'tbsp': 14.78676478125, 'cup': 236.5882365, 'fl oz': 29.5735295625, 'ml': 1, 'l': 1000, 'g': 1, 'kg': 1000, 'oz': 28.349523125, 'lb': 453.59237};
  static const aliases = <String, String>{'cups':'cup','teaspoon':'tsp','teaspoons':'tsp','tablespoon':'tbsp','tablespoons':'tbsp','grams':'g','kilograms':'kg','pounds':'lb','ounces':'oz','lbs':'lb'};
  static Ingredient parse(String raw) {
    // "• 1 cup flour" and "- 2 eggs" are list markers, not part of the line.
    final original = RecipeLines.ingredient(raw);
    var s = original;
    const fractions = {'½':'1/2','¼':'1/4','¾':'3/4','⅓':'1/3','⅔':'2/3','⅛':'1/8','⅜':'3/8','⅝':'5/8','⅞':'7/8'};
    fractions.forEach((key,value) { s = s.replaceAll(key, ' $value'); });
    s = s.trim();
    final m = RegExp(r'^(\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?|\.\d+)\s+(.+)$').firstMatch(s);
    if (m == null) return Ingredient(original,null,'',original);
    double q = 0;
    for (final part in m.group(1)!.split(RegExp(r'\s+'))) {
      final pieces = part.split('/');
      final n = double.parse(pieces.first);
      if (pieces.length == 2 && double.parse(pieces.last) == 0) return Ingredient(original,null,'',original);
      q += pieces.length == 2 ? n / double.parse(pieces.last) : n;
    }
    final rest = m.group(2)!;
    if (!q.isFinite || RegExp(r'^(?:[-–—/]|to\b|\d)').hasMatch(rest)) return Ingredient(original,null,'',original);
    final words = rest.split(RegExp(r'\s+'));
    final first = words.first.toLowerCase();
    final token = rest.toLowerCase().startsWith('fl oz ') ? 'fl oz' : first;
    final unit = aliases[token] ?? token;
    if (!factors.containsKey(unit) || words.length <= (token == 'fl oz' ? 2 : 1)) return Ingredient(original,q,'',rest);
    return Ingredient(original,q,unit,words.skip(token == 'fl oz' ? 2 : 1).join(' '));
  }
  String display(int originalServings, int targetServings, {bool metric = false, bool us = false}) {
    if (quantity == null || originalServings <= 0 || targetServings <= 0) return original;
    if (originalServings == targetServings && !metric && !us) return original;
    var q = quantity! * targetServings / originalServings;
    var u = unit;
    const mass = {'g','kg','oz','lb'};
    if (factors.containsKey(u)) {
      if (metric) {
        q *= factors[u]!;
        u = mass.contains(u) ? 'g' : 'ml';
      } else if (us && {'g','kg','ml','l'}.contains(u)) {
        q *= factors[u]!;
        u = mass.contains(u) ? 'oz' : 'fl oz';
        q /= factors[u]!;
      }
    }
    if (!q.isFinite) return original;
    final formatted = q.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
    return [formatted, if (u.isNotEmpty) u, name].join(' ');
  }
}
