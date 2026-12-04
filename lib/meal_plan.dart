import 'cookbook.dart';
import 'recipe_database.dart';

enum MealSlot {
  breakfast('Breakfast'),
  lunch('Lunch'),
  dinner('Dinner');

  const MealSlot(this.label);
  final String label;
}

DateTime mealDate(DateTime day) => DateTime.utc(day.year, day.month, day.day);

DateTime mealWeekStart(DateTime day) {
  final date = mealDate(day);
  return date.subtract(Duration(days: date.weekday - DateTime.monday));
}

String _dayKey(DateTime day) {
  final date = mealDate(day);
  if (date.year < 1 || date.year > 9999) {
    throw ArgumentError.value(day, 'day', 'Unsupported calendar date');
  }
  return date.toIso8601String().substring(0, 10);
}

typedef MealChoice = ({String id, String title});
typedef PlannedMeal = ({String id, String title, bool available, bool cooked});
typedef MealWeek = ({
  Map<(String, MealSlot), PlannedMeal> entries,
  List<MealChoice> cookbook,
});

/// Each profile uses its existing cookbook database. Recipe contents aren't
/// duplicated; a fallback title lets the plan explain deleted references.
class MealPlanStore {
  const MealPlanStore({this.householdId = 0, this.database});
  final int householdId;
  final RecipeDatabase? database;

  Future<RecipeDatabase> open() async {
    final result = database ?? await RecipeStore(householdId: householdId).database();
    result.db.execute('''
      CREATE TABLE IF NOT EXISTS meal_plan (
        plan_date TEXT NOT NULL,
        slot TEXT NOT NULL CHECK(slot IN ('breakfast','lunch','dinner')),
        recipe_id TEXT NOT NULL,
        last_known_title TEXT NOT NULL,
        cooked INTEGER NOT NULL DEFAULT 0 CHECK(cooked IN (0,1)),
        PRIMARY KEY(plan_date,slot)
      )
    ''');
    bool hasCooked() => result.db.select('PRAGMA table_info(meal_plan)')
        .any((column) => column['name'] == 'cooked');
    if (!hasCooked()) {
      result.transaction(() {
        if (!hasCooked()) {
          result.db.execute('ALTER TABLE meal_plan ADD COLUMN cooked INTEGER NOT NULL '
              'DEFAULT 0 CHECK(cooked IN (0,1))');
        }
      });
    }
    return result;
  }

  Future<MealWeek> week(DateTime day) async {
    final start = mealWeekStart(day);
    final db = (await open()).db;
    final byDay = <(String, MealSlot), PlannedMeal>{};
    for (final row in db.select(r"""
      SELECT m.plan_date, m.slot, m.recipe_id, m.last_known_title, m.cooked,
        json_extract(r.payload, '$.title') AS recipe_title
      FROM meal_plan m LEFT JOIN recipes r
        ON m.recipe_id = r.id AND r.deleted_at IS NULL
      WHERE m.plan_date >= ? AND m.plan_date < ?
      ORDER BY m.plan_date,m.slot
    """, [_dayKey(start), _dayKey(start.add(const Duration(days: 7)))])) {
      final liveTitle = row['recipe_title'] as String?;
      final key = (row['plan_date'] as String, MealSlot.values.byName(row['slot'] as String));
      byDay[key] = (
        id: row['recipe_id'] as String,
        title: liveTitle ?? row['last_known_title'] as String,
        available: liveTitle != null,
        cooked: row['cooked'] == 1,
      );
    }
    final cookbook = <MealChoice>[
      for (final row in db.select(r"""
        SELECT id, json_extract(payload, '$.title') as title
        FROM recipes WHERE deleted_at IS NULL
        ORDER BY title COLLATE NOCASE, id
      """))
        if (row['title'] case final String title)
          (id: row['id'] as String, title: title),
    ];
    return (entries: Map<(String, MealSlot), PlannedMeal>.unmodifiable(byDay), cookbook: List<MealChoice>.unmodifiable(cookbook));
  }

  Future<Recipe?> openRecipe(String id) async {
    final row = (await open()).loadActiveRecipe(id);
    return row == null ? null : Recipe.fromJson(row);
  }

  Future<void> assign(DateTime day, MealSlot slot, String recipeId) async {
    final db = (await open()).db;
    final date = _dayKey(day);
    // Verify the active recipe and update the slot atomically in one statement.
    db.execute(r"""
      INSERT INTO meal_plan(plan_date,slot,recipe_id,last_known_title)
      SELECT ?, ?, id, json_extract(payload, '$.title')
      FROM recipes WHERE id=? AND deleted_at IS NULL
      ON CONFLICT(plan_date,slot) DO UPDATE
      SET cooked=CASE WHEN meal_plan.recipe_id=excluded.recipe_id THEN meal_plan.cooked ELSE 0 END,
          recipe_id=excluded.recipe_id,last_known_title=excluded.last_known_title
    """, [date, slot.name, recipeId]);
    if (db.select('SELECT changes() AS count').single['count'] != 1) {
      throw StateError('Recipe no longer available.');
    }
  }

  /// Changes only the expected assignment. A stale dialog cannot mark a
  /// replacement meal, and deleted recipes cannot be newly marked cooked.
  Future<void> setCooked(DateTime day, MealSlot slot, String recipeId, bool cooked) async {
    final db = (await open()).db;
    final value = cooked ? 1 : 0;
    db.execute('''
      UPDATE meal_plan SET cooked=?
      WHERE plan_date=? AND slot=? AND recipe_id=?
        AND (?=0 OR EXISTS (
          SELECT 1 FROM recipes WHERE recipes.id=meal_plan.recipe_id AND deleted_at IS NULL
        ))
    ''', [value, _dayKey(day), slot.name, recipeId, value]);
    if (db.select('SELECT changes() AS count').single['count'] != 1) {
      throw StateError('Meal no longer available.');
    }
  }

  Future<void> clear(DateTime day, MealSlot slot) async {
    final db = (await open()).db;
    db.execute('DELETE FROM meal_plan WHERE plan_date=? AND slot=?',
        [_dayKey(day), slot.name]);
  }

  static PlannedMeal? at(MealWeek week, DateTime day, MealSlot slot) =>
      week.entries[(_dayKey(day), slot)];
}
