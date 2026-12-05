import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'meal_plan.dart';
import 'pantry_database.dart';
import 'pantry_recipe_match.dart';

typedef GroceryLine = ({
  String key,
  String text,
  int uses,
  List<String> recipes,
  bool checked,
});
typedef GroceryExtra = ({int id, String text, bool fromPantry, bool checked});
typedef GroceryRestock = ({int id, String name, String brand, String size});

typedef GroceryWeek = ({
  List<GroceryLine> lines,
  List<GroceryExtra> extras,
  int unavailableMeals,
  int mealsWithoutIngredients,
});

/// Plain text for pasting: no recipe names, household details, or checkmarks.
/// Lines in [skip] (found in the pantry) are left out.
String remainingGroceryText(GroceryWeek week, {Set<String> skip = const {}}) {
  final controls = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]+');
  final spaces = RegExp(r'\s+');
  String oneLine(String text) => text.replaceAll(controls, ' ').replaceAll(spaces, ' ').trim();
  final items = <String>[
    for (final item in week.extras)
      if (!item.checked) oneLine(item.text),
    for (final item in week.lines)
      if (!item.checked && !skip.contains(item.key) && oneLine(item.text).isNotEmpty)
        '${oneLine(item.text)}${item.uses > 1 ? ' (${item.uses} uses)' : ''}',
  ];
  return items.where((item) => item.isNotEmpty).map((item) => '• $item').join('\n');
}

class _LineGroup {
  _LineGroup(this.text);
  final String text;
  final sources = <List<Object?>>[];
  final recipes = <String>{};
}

/// A separate checklist per cookbook and week. Counts are uses of the exact
/// ingredient line, never quantity conversions or a pantry stock estimate.
class GroceryChecklistStore {
  const GroceryChecklistStore(this.meals, {this.openPantry});
  static const maxExtras = 100;
  static const maxRestockBatch = 30;
  static const maxManualLength = 160;
  static final _spaces = RegExp(r'\s+');
  static final _invalidText = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

  final MealPlanStore meals;
  final Future<PantryDatabase> Function(int householdId)? openPantry;

  Future<PantryDatabase> _pantry() =>
      openPantry?.call(meals.householdId) ?? PantryStore.open(householdId: meals.householdId);

  static String _key(DateTime date) =>
      mealDate(date).toIso8601String().substring(0, 10);

  Future<Database> _open() async {
    final db = (await meals.open()).db;
    db.execute('''
      CREATE TABLE IF NOT EXISTS grocery_checks (
        week_start TEXT NOT NULL,
        item_key TEXT NOT NULL,
        PRIMARY KEY(week_start,item_key)
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS grocery_extras (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        week_start TEXT NOT NULL,
        source TEXT NOT NULL CHECK(source IN ('manual','pantry')),
        source_key TEXT NOT NULL,
        label TEXT NOT NULL,
        checked INTEGER NOT NULL DEFAULT 0 CHECK(checked IN (0,1)),
        UNIQUE(week_start,source,source_key)
      )
    ''');
    return db;
  }

  GroceryWeek _read(Database db, DateTime monday) {
    final weekKey = _key(monday);
    final checked = db.select(
      'SELECT item_key FROM grocery_checks WHERE week_start=?', [weekKey],
    ).map((row) => row['item_key'] as String).toSet();
    final groups = <String, _LineGroup>{};
    final lost = <String>{};
    final present = <String>{};
    final withIngredients = <String>{};
    for (final row in db.select(r"""
      SELECT m.plan_date,m.slot,m.recipe_id,r.id AS active_id,
        json_extract(r.payload, '$.title') AS recipe_title,
        i.position,i.original
      FROM meal_plan m
      LEFT JOIN recipes r ON r.id=m.recipe_id AND r.deleted_at IS NULL
      LEFT JOIN ingredients i ON i.recipe_id=r.id
      WHERE m.plan_date >= ? AND m.plan_date < ?
      ORDER BY m.plan_date,
        CASE m.slot WHEN 'breakfast' THEN 0 WHEN 'lunch' THEN 1 ELSE 2 END,
        i.position
    """, [weekKey, _key(monday.add(const Duration(days: 7)))])) {
      final date = row['plan_date'] as String;
      final slot = row['slot'] as String;
      final meal = '$date/$slot';
      if (row['active_id'] == null) {
        lost.add(meal);
        continue;
      }
      present.add(meal);
      final line = (row['original'] as String?)?.trim();
      if (line == null || line.isEmpty) continue;
      withIngredients.add(meal);
      final normalized = line.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final group = groups.putIfAbsent(normalized, () => _LineGroup(line));
      // A change in the number or identity of the planned uses invalidates
      // the checkbox, even if the written ingredient line is still the same.
      group.sources.add([date, slot, row['recipe_id'], row['position']]);
      if (row['recipe_title'] case final String title) {
        group.recipes.add(title);
      }
    }
    final lines = <GroceryLine>[];
    for (final entry in groups.entries) {
      final group = entry.value;
      final key = sha256.convert(utf8.encode(jsonEncode([
        entry.key, group.sources,
      ]))).toString();
      lines.add((
        key: key, text: group.text, uses: group.sources.length,
        recipes: List<String>.unmodifiable(group.recipes),
        checked: checked.contains(key),
      ));
    }
    final extras = <GroceryExtra>[
      for (final row in db.select('''
        SELECT id,label,source,checked FROM grocery_extras
        WHERE week_start=? ORDER BY id
      ''', [weekKey]))
        (
          id: row['id'] as int, text: row['label'] as String,
          fromPantry: row['source'] == 'pantry', checked: row['checked'] == 1,
        ),
    ];
    return (
      lines: List<GroceryLine>.unmodifiable(lines),
      extras: List<GroceryExtra>.unmodifiable(extras),
      unavailableMeals: lost.length,
      mealsWithoutIngredients: present.difference(withIngredients).length,
    );
  }

  Future<GroceryWeek> load(DateTime date) async =>
      _read(await _open(), mealWeekStart(date));

  Future<void> mark(DateTime date, String key, bool checked) async {
    final db = await _open();
    final monday = mealWeekStart(date);
    if (!_read(db, monday).lines.any((line) => line.key == key)) {
      throw StateError('The planned ingredients changed.');
    }
    if (checked) {
      db.execute('INSERT OR IGNORE INTO grocery_checks VALUES (?,?)', [_key(monday), key]);
    } else {
      db.execute('DELETE FROM grocery_checks WHERE week_start=? AND item_key=?',
          [_key(monday), key]);
    }
  }

  /// A re-add of the same manual line is a no-op and preserves its checkmark.
  Future<bool> addManual(DateTime date, String value) async {
    final raw = value.trim();
    if (raw.isEmpty || raw.length > maxManualLength || _invalidText.hasMatch(raw)) {
      throw const FormatException('Enter a one-line grocery item.');
    }
    final label = raw.replaceAll(_spaces, ' ');
    final db = await _open();
    return _insertExtras(db, _key(mealWeekStart(date)), 'manual', [
      (key: label.toLowerCase(), label: label),
    ]) == 1;
  }

  /// Planned lines whose food is in stock in the pantry: line key to the
  /// pantry product's name. Amounts are not compared; the page says so.
  Future<Map<String, String>> pantryMatches(Iterable<GroceryLine> lines, DateTime today) async {
    final matcher = PantryRecipeMatcher((await _pantry()).load(), today);
    return {
      for (final line in lines)
        if (matcher.pantryNameFor(line.text) case final product?) line.key: product,
    };
  }

  Future<List<GroceryRestock>> restockChoices() async => <GroceryRestock>[
    for (final row in (await _pantry()).zeroStockIdentityRows())
      (
        id: row['id'] as int, name: row['name'] as String,
        brand: row['brand'] as String, size: row['package_size'] as String,
      ),
  ];

  static String restockLabel(GroceryRestock product) => [
    product.name, product.brand, product.size,
  ].where((text) => text.isNotEmpty).join(' · ');

  Future<int> addRestock(DateTime date, List<GroceryRestock> reviewed) async {
    final selected = List<GroceryRestock>.unmodifiable(reviewed);
    if (selected.isEmpty || selected.length > maxRestockBatch ||
        selected.map((item) => item.id).toSet().length != selected.length) {
      throw const FormatException('Choose up to 30 distinct pantry entries.');
    }
    final db = await _open();
    final current = {for (final item in await restockChoices()) item.id: item};
    if (selected.any((item) => current[item.id] != item)) {
      throw StateError('An entry changed or is no longer at zero stock.');
    }
    return _insertExtras(db, _key(mealWeekStart(date)), 'pantry', [
      for (final item in selected)
        (key: item.id.toString(), label: restockLabel(item)),
    ]);
  }

  static int _insertExtras(
    Database db, String week, String source,
    List<({String key, String label})> rows,
  ) {
    db.execute('BEGIN IMMEDIATE');
    try {
      var added = 0;
      for (final row in rows) {
        db.execute('''
          INSERT INTO grocery_extras (week_start,source,source_key,label)
          VALUES (?,?,?,?) ON CONFLICT(week_start,source,source_key) DO NOTHING
        ''', [week, source, row.key, row.label]);
        added += db.select('SELECT changes() AS n').single['n'] as int;
      }
      final count = db.select('SELECT count(*) AS n FROM grocery_extras WHERE week_start=?',
          [week]).single['n'] as int;
      if (count > maxExtras) {
        throw StateError('Too many extra groceries in this week.');
      }
      db.execute('COMMIT');
      return added;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> checkExtra(DateTime date, int id, bool checked) async {
    final db = await _open();
    db.execute('UPDATE grocery_extras SET checked=? WHERE week_start=? AND id=?',
        [checked ? 1 : 0, _key(mealWeekStart(date)), id]);
  }

  Future<void> removeExtra(DateTime date, int id) async {
    final db = await _open();
    db.execute('DELETE FROM grocery_extras WHERE week_start=? AND id=?',
        [_key(mealWeekStart(date)), id]);
  }
}
