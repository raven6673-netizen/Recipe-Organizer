import 'package:flutter/material.dart';

import 'ingredient.dart';
import 'pantry_database.dart';
import 'pantry_food_type.dart';
import 'pantry_recipe_match.dart';

/// A package size such as "2.5 oz", "3 oz. (85g)", "15 fl oz" or "510g".
typedef PackageSize = ({double amount, String unit});

/// How much to take off a pantry item, and whether that is an estimate.
typedef PantryAmount = ({double amount, bool estimate});

/// One recipe line on the "Update your pantry" screen.
class PantryDeductionRow {
  PantryDeductionRow(this.line, this.item, this.amount, {this.substituted = false})
      : selected = item != null && amount != null && !PantryDeductions.suspicious(item, amount);
  final String line;
  PantryItem? item;
  PantryAmount? amount;
  bool substituted;
  bool selected;
}

class PantryDeductions {
  const PantryDeductions._();

  static const _mass = {'g', 'kg', 'oz', 'lb'};
  static const _countUnits = {'', 'each', 'ct', 'count', 'jar', 'jars', 'can', 'cans', 'bag', 'bags',
    'box', 'boxes', 'bottle', 'bottles', 'package', 'packages', 'pack', 'packs', 'container', 'containers'};

  static String _group(String unit) => _mass.contains(unit) ? 'mass' : 'volume';

  /// "2.5 oz" -> 2.5 oz; "15 fl oz" -> 15 fl oz; "3 oz. (85g)" -> 3 oz.
  static PackageSize? packageSize(String text) {
    final match = RegExp(r'(\d+(?:\.\d+)?|\.\d+)\s*(fl\.?\s*oz|oz|kg|g|ml|l|lbs|lb)\b')
        .firstMatch(text.toLowerCase());
    if (match == null) return null;
    final amount = double.tryParse(match[1]!);
    var unit = match[2]!.replaceAll(RegExp(r'[.\s]'), '');
    if (unit == 'floz') unit = 'fl oz';
    if (unit == 'lbs') unit = 'lb';
    if (amount == null || amount <= 0 || !Ingredient.factors.containsKey(unit)) return null;
    // Under 5 g or 5 ml is a serving size saved in the wrong field, not a package.
    if (amount * Ingredient.factors[unit]! < 5) return null;
    return (amount: amount, unit: unit);
  }

  /// Typical grams per millilitre, used only to turn a spoonful into part of
  /// a jar sold by weight. Every such amount is shown as "about".
  static double? gramsPerMl(String food) {
    final text = food.toLowerCase();
    bool has(List<String> words) => words.any(text.contains);
    if (has(['salt'])) return 1.2;
    if (has(['honey', 'syrup', 'molasses'])) return 1.4;
    if (has(['sugar'])) return 0.85;
    if (has(['oil'])) return 0.92;
    if (has(['flour', 'crumbs', 'starch'])) return 0.55;
    if (has(['water', 'broth', 'stock', 'milk', 'juice', 'sauce', 'vinegar', 'wine', 'liquid smoke', 'marinade'])) return 1.0;
    if (has(['seasoning', 'spice', 'pepper', 'paprika', 'cumin', 'powder', 'oregano', 'basil', 'parsley',
      'cinnamon', 'coriander', 'chives', 'marjoram', 'rub', 'blend', 'seed', 'yeast', 'mustard', 'onion', 'garlic'])) {
      return 0.5;
    }
    return null;
  }

  static double _round(double value) => (value * 100).roundToDouble() / 100;

  /// How much of [item] one recipe line uses, in the item's own units.
  static PantryAmount? amountFor(Ingredient ingredient, PantryItem item, {String food = ''}) {
    final wanted = ingredient.quantity;
    if (wanted == null || wanted <= 0) return null;
    final recipeUnit = ingredient.unit;
    final rawUnit = item.unit.trim().toLowerCase();
    final itemUnit = Ingredient.aliases[rawUnit] ?? rawUnit;

    PantryAmount? convert(double amount, String from, double per, String to) {
      final base = amount * Ingredient.factors[from]!;
      final perBase = per * Ingredient.factors[to]!;
      if (_group(from) == _group(to)) return (amount: _round(base / perBase), estimate: false);
      final density = gramsPerMl('$food ${item.name} ${ingredient.name}');
      if (density == null) return null;
      // Spoonfuls are volume; a jar sold by weight is grams (or the reverse).
      final converted = _group(from) == 'volume' ? base * density : base / density;
      return (amount: _round(converted / perBase), estimate: true);
    }

    if (Ingredient.factors.containsKey(itemUnit)) {
      // The pantry tracks an amount ("500 g"): take off the same amount.
      if (!Ingredient.factors.containsKey(recipeUnit)) return null;
      return convert(wanted, recipeUnit, 1, itemUnit);
    }
    if (!_countUnits.contains(itemUnit)) return null;
    final size = packageSize(item.packageSize);
    if (recipeUnit.isEmpty) {
      // "2 eggs", "1 can tuna": counted the same way the pantry counts. A jar
      // of a known size is not counted in cloves or pieces.
      if (size != null) return null;
      return (amount: _round(wanted), estimate: false);
    }
    if (size == null || !Ingredient.factors.containsKey(recipeUnit)) return null;
    // Part of one package: ½ tsp from a 2.5 oz jar.
    final part = convert(wanted, recipeUnit, size.amount, size.unit);
    if (part == null) return null;
    return (amount: part.amount < 0.01 ? 0.01 : part.amount, estimate: part.estimate);
  }

  /// A row per recipe line, matched to an in-stock pantry item where one is found.
  static List<PantryDeductionRow> rows(Iterable<String> ingredients, Iterable<PantryItem> pantry, DateTime today) {
    final stocked = [
      for (final item in pantry)
        if (item.id != null && PantryRecipeMatcher.isOnHand(item, today)) item,
    ];
    final brands = brandsOf(stocked);
    final matcher = PantryRecipeMatcher(stocked, today);
    final rows = <PantryDeductionRow>[];
    for (final line in ingredients) {
      final text = line.trim();
      if (text.isEmpty || text.endsWith(':')) continue;
      final key = matcher.pantryKeyFor(text);
      final item = key == null ? null : stocked.where((item) => matcher.keysOf(item).contains(key)).firstOrNull;
      rows.add(PantryDeductionRow(text, item,
          item == null ? null : amountFor(Ingredient.parse(text), item, food: _food(item, brands))));
    }
    return rows;
  }

  static Set<String> brandsOf(Iterable<PantryItem> items) =>
      {for (final item in items) if (item.brand.trim().isNotEmpty) item.brand};

  static String _food(PantryItem item, Set<String> brands) =>
      PantryFoodTypes.of(item, knownBrands: brands)?.type ?? '';

  /// Recomputes a row after the cook picks what they used instead.
  static void substitute(PantryDeductionRow row, PantryItem? item, Set<String> brands) {
    row
      ..item = item
      ..substituted = true
      ..amount = item == null ? null : amountFor(Ingredient.parse(row.line), item, food: _food(item, brands));
    row.selected = item != null && row.amount != null && !suspicious(item, row.amount!);
  }

  /// More than a whole package of a jar or box for one recipe line usually
  /// means the saved size is wrong or the recipe wants something else (fresh
  /// basil, not a jar). Shown, but not ticked, so the cook checks it.
  static bool suspicious(PantryItem item, PantryAmount amount) {
    final unit = item.unit.trim().toLowerCase();
    return _countUnits.contains(unit) && packageSize(item.packageSize) != null && amount.amount > 1;
  }

  static String format(double value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}

/// After cooking: shows what each recipe line takes off the pantry, lets the
/// cook change amounts or pick what they used instead, and changes nothing
/// until they confirm.
Future<void> offerPantryUpdate(
  BuildContext context, {
  required List<String> ingredients,
  required Future<PantryDatabase> Function() openPantry,
}) async {
  final PantryDatabase pantry;
  final List<PantryItem> items;
  try {
    pantry = await openPantry();
    items = pantry.load();
  } catch (_) {
    return; // No readable pantry: cooking is still finished.
  }
  final today = DateTime.now();
  final rows = PantryDeductions.rows(ingredients, items, today);
  if (rows.isEmpty || !context.mounted) return;
  final chosen = await Navigator.of(context).push<List<({int id, double amount})>>(MaterialPageRoute(
    builder: (_) => PantryCookedPage(rows: rows, pantry: [
      for (final item in items)
        if (item.id != null && PantryRecipeMatcher.isOnHand(item, today)) item,
    ]),
  ));
  if (chosen == null || chosen.isEmpty || !context.mounted) return;
  var updated = 0;
  try {
    for (final change in chosen) {
      if (pantry.useSome(change.id, by: change.amount)) updated++;
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Couldn’t update the pantry. Change the counts in Pantry.'),
      ));
    }
    return;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Pantry updated: $updated ${updated == 1 ? 'item' : 'items'} adjusted.'),
    ));
  }
}

class PantryCookedPage extends StatefulWidget {
  const PantryCookedPage({super.key, required this.rows, required this.pantry});
  final List<PantryDeductionRow> rows;
  final List<PantryItem> pantry;

  @override
  State<PantryCookedPage> createState() => _PantryCookedPageState();
}

class _PantryCookedPageState extends State<PantryCookedPage> {
  late final _brands = PantryDeductions.brandsOf(widget.pantry);
  late final _amounts = [
    for (final row in widget.rows)
      TextEditingController(text: row.amount == null ? '' : PantryDeductions.format(row.amount!.amount)),
  ];

  @override
  void dispose() {
    for (final controller in _amounts) {
      controller.dispose();
    }
    super.dispose();
  }

  double? _typed(int index) {
    final value = double.tryParse(_amounts[index].text.trim());
    return value != null && value.isFinite && value > 0 ? value : null;
  }

  /// One change per pantry item; two lines using the same jar add up.
  List<({int id, double amount})> get _changes {
    final total = <int, double>{};
    for (final (index, row) in widget.rows.indexed) {
      final amount = _typed(index);
      final id = row.item?.id;
      if (row.selected && id != null && amount != null) {
        total.update(id, (sum) => sum + amount, ifAbsent: () => amount);
      }
    }
    return [for (final MapEntry(:key, :value) in total.entries) (id: key, amount: value)];
  }

  Future<void> _pick(int index) async {
    final row = widget.rows[index];
    final picked = await showModalBottomSheet<({PantryItem? item})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PantryPicker(line: row.line, pantry: widget.pantry, brands: _brands),
    );
    if (picked == null || !mounted) return;
    setState(() {
      PantryDeductions.substitute(row, picked.item, _brands);
      _amounts[index].text = row.amount == null ? '' : PantryDeductions.format(row.amount!.amount);
    });
  }

  static String _unitOf(PantryItem item) {
    if (item.unit.trim().isNotEmpty) return item.unit.trim();
    final size = item.packageSize.trim();
    return size.isEmpty ? 'packages' : 'packages of $size';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changes = _changes;
    return Scaffold(
      appBar: AppBar(title: const Text('Update your pantry')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        const Text('Amounts are worked out from the recipe. Change any of them, '
            'or choose what you used instead.'),
        const SizedBox(height: 8),
        for (final (index, row) in widget.rows.indexed)
          Card(child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(row.line, style: theme.textTheme.titleMedium),
              Row(children: [
                Expanded(child: Text(row.item == null
                    ? (row.substituted ? 'Nothing from the pantry' : 'Not found in your pantry')
                    : '${row.substituted ? 'Used instead: ' : 'From: '}${row.item!.name}'
                        ' · on shelf ${row.item!.displayQuantity}')),
                TextButton(
                  key: ValueKey('substitute-$index'),
                  onPressed: () => _pick(index),
                  child: Text(row.item == null ? 'Choose what you used' : 'Used instead…'),
                ),
              ]),
              if (row.item != null)
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Checkbox(
                      key: ValueKey('deduct-$index'),
                      value: row.selected,
                      onChanged: (value) => setState(() => row.selected = value == true),
                    ),
                    const Text('Take off'),
                  ]),
                  SizedBox(width: 88, child: TextField(
                    key: ValueKey('amount-$index'),
                    controller: _amounts[index],
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(isDense: true, hintText: 'amount'),
                    onChanged: (_) => setState(() => row.selected = _typed(index) != null),
                  )),
                  Text([
                    _unitOf(row.item!),
                    if (row.amount?.estimate == true) 'about',
                    if (row.amount == null) 'amount unknown',
                    if (row.amount != null && PantryDeductions.suspicious(row.item!, row.amount!))
                      'more than one package · check',
                  ].join(' · '), style: theme.textTheme.bodySmall),
                ]),
            ]),
          )),
      ]),
      bottomNavigationBar: SafeArea(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
          const Spacer(),
          FilledButton(
            key: const ValueKey('update-pantry'),
            onPressed: changes.isEmpty ? null : () => Navigator.pop(context, changes),
            child: Text(changes.isEmpty
                ? 'Update pantry'
                : 'Update ${changes.length} ${changes.length == 1 ? 'item' : 'items'}'),
          ),
        ]),
      )),
    );
  }
}

/// Picks the pantry item a recipe line actually used.
class _PantryPicker extends StatefulWidget {
  const _PantryPicker({required this.line, required this.pantry, required this.brands});
  final String line;
  final List<PantryItem> pantry;
  final Set<String> brands;

  @override
  State<_PantryPicker> createState() => _PantryPickerState();
}

class _PantryPickerState extends State<_PantryPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final items = [
      for (final item in widget.pantry)
        if (query.isEmpty ||
            '${item.name} ${item.brand} ${PantryFoodTypes.of(item, knownBrands: widget.brands)?.type ?? ''}'
                .toLowerCase()
                .contains(query))
          item,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('What did you use for “${widget.line}”?', style: Theme.of(context).textTheme.titleMedium),
        ),
        Padding(padding: const EdgeInsets.all(16), child: TextField(
          key: const ValueKey('substitute-search'),
          controller: _search,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search pantry'),
          onChanged: (_) => setState(() {}),
        )),
        ListTile(
          leading: const Icon(Icons.block),
          title: const Text('Nothing from the pantry'),
          onTap: () => Navigator.pop(context, (item: null)),
        ),
        Flexible(child: ListView(shrinkWrap: true, children: [
          for (final item in items)
            ListTile(
              title: Text(item.name),
              subtitle: Text([
                if (item.brand.trim().isNotEmpty) item.brand.trim(),
                'on shelf ${item.displayQuantity}',
              ].join(' · ')),
              onTap: () => Navigator.pop(context, (item: item)),
            ),
        ])),
      ]),
    );
  }
}
