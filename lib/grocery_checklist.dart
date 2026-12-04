import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'meal_plan.dart';

typedef GroceryLine = ({
  String key,
  String text,
  int uses,
  List<String> recipes,
  bool checked,
});
typedef GroceryWeek = ({
  List<GroceryLine> lines,
  int unavailableMeals,
  int mealsWithoutIngredients,
});

class _LineGroup {
  _LineGroup(this.text);
  final String text;
  final sources = <List<Object?>>[];
  final recipes = <String>{};
}

/// A separate checklist per cookbook and week. Counts are uses of the exact
/// ingredient line, never quantity conversions or a pantry stock estimate.
class GroceryChecklistStore {
  const GroceryChecklistStore(this.meals);
  final MealPlanStore meals;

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
    return (
      lines: List<GroceryLine>.unmodifiable(lines),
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
}
