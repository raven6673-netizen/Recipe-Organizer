import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'ingredient.dart';

typedef CookingBookmark = ({String recipeId, String title, int step, int totalSteps});

class RecipeDatabase {
  RecipeDatabase(this.db) {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('CREATE TABLE IF NOT EXISTS recipes (id TEXT PRIMARY KEY, payload TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT)');
    db.execute('CREATE TABLE IF NOT EXISTS ingredients (recipe_id TEXT NOT NULL REFERENCES recipes(id), position INTEGER NOT NULL, original TEXT NOT NULL, quantity REAL, unit TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY(recipe_id, position))');
    db.execute('CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    db.execute('''
      CREATE TABLE IF NOT EXISTS cooking_progress (
        recipe_id TEXT PRIMARY KEY REFERENCES recipes(id) ON DELETE CASCADE,
        revision TEXT NOT NULL,
        step_index INTEGER NOT NULL CHECK(step_index > 0)
      )
    ''');
  }
  final Database db;
  void transaction(void Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      action();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
  void migrate(String? raw) {
    transaction(() {
      if (db.select("SELECT value FROM metadata WHERE key = 'legacy_imported'").isNotEmpty) return;
      if (raw != null) {
        for (final item in jsonDecode(raw) as List) {
          put(Map<String, dynamic>.from(item as Map));
        }
      }
      db.execute("INSERT INTO metadata VALUES ('legacy_imported', '1')");
    });
  }
  void put(Map<String, dynamic> recipe) {
    final id = recipe['id'] as String;
    final payload = jsonEncode(recipe);
    final now = DateTime.now().toUtc().toIso8601String();
    db.execute('INSERT INTO recipes VALUES (?, ?, ?, ?, NULL) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload, updated_at=excluded.updated_at, deleted_at=NULL WHERE recipes.payload != excluded.payload OR recipes.deleted_at IS NOT NULL', [id,payload,now,now]);
    // An identical, active recipe needs no ingredient rewrite.
    if (db.updatedRows == 0) return;
    // A changed recipe must not revive an old bookmark if it is edited back.
    db.execute('DELETE FROM cooking_progress WHERE recipe_id=? AND revision<>?',
        [id, cookingRevision(recipe['ingredients'] as List, recipe['steps'] as List? ?? const [])]);
    db.execute('DELETE FROM ingredients WHERE recipe_id = ?', [id]);
    final lines = List<String>.from(recipe['ingredients'] as List);
    for (var i = 0; i < lines.length; i++) {
      final ingredient = Ingredient.parse(lines[i]);
      db.execute('INSERT INTO ingredients VALUES (?, ?, ?, ?, ?, ?)', [id,i,lines[i],ingredient.quantity,ingredient.unit,ingredient.name]);
    }
  }
  List<Map<String,dynamic>> load({bool deleted = false}) => db.select('SELECT payload FROM recipes WHERE deleted_at IS ${deleted ? "NOT " : ""}NULL ORDER BY created_at, id').map((row) => Map<String,dynamic>.from(jsonDecode(row['payload'] as String) as Map)).toList();
  // Read only what the local copy review displays, not attachments.
  ResultSet textCopyFields() => db.select(r"""
    SELECT id, json_extract(payload, '$.title') AS title,
      json_extract(payload, '$.ingredients') AS ingredients,
      json_extract(payload, '$.steps') AS steps
    FROM recipes WHERE deleted_at IS NULL ORDER BY created_at, id
  """);

  Map<String, dynamic>? loadActiveRecipe(String id) {
    final rows = db.select('SELECT payload FROM recipes WHERE id=? AND deleted_at IS NULL', [id]);
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(jsonDecode(rows.single['payload'] as String) as Map);
  }

  bool hasRecipeId(String id) =>
      db.select('SELECT 1 FROM recipes WHERE id = ?', [id]).isNotEmpty;

  /// Hash only the text used while cooking. A title or favorite change does
  /// not change a step's meaning; changing ingredients or instructions does.
  static String cookingRevision(List ingredients, List steps) =>
      sha256.convert(utf8.encode(jsonEncode([ingredients, steps]))).toString();

  int? cookingStep(String id, String revision, int stepCount) {
    final rows = db.select('''
      SELECT p.step_index FROM cooking_progress p JOIN recipes r ON r.id=p.recipe_id
      WHERE p.recipe_id=? AND p.revision=? AND r.deleted_at IS NULL
        AND p.step_index>0 AND p.step_index<?
    ''', [id, revision, stepCount]);
    return rows.isEmpty ? null : rows.single['step_index'] as int;
  }

  /// Read text only for recipes that have a saved position. Attachments and
  /// full recipe records are not loaded into the Home screen.
  List<CookingBookmark> cookingBookmarks() {
    final bookmarks = <CookingBookmark>[];
    for (final row in db.select(r'''
      SELECT r.id, json_extract(r.payload, '$.title') AS title,
             json_extract(r.payload, '$.ingredients') AS ingredients,
             json_extract(r.payload, '$.steps') AS steps,
             p.revision, p.step_index
      FROM cooking_progress p JOIN recipes r ON r.id=p.recipe_id
      WHERE r.deleted_at IS NULL
      ORDER BY title COLLATE NOCASE, r.id
    ''')) {
      final title = row['title'];
      final ingredientsJson = row['ingredients'];
      final stepsJson = row['steps'];
      if (title is! String || ingredientsJson is! String || stepsJson is! String) {
        continue;
      }
      final ingredients = jsonDecode(ingredientsJson);
      final steps = jsonDecode(stepsJson);
      if (ingredients is! List || steps is! List) continue;
      final count = steps.whereType<String>().where((s) => s.trim().isNotEmpty).length;
      final step = row['step_index'] as int;
      if (step <= 0 || step >= count ||
          row['revision'] != cookingRevision(ingredients, steps)) {
        continue;
      }
      bookmarks.add((recipeId: row['id'] as String, title: title, step: step, totalSteps: count));
    }
    return bookmarks;
  }

  /// Returns false if the open card is stale. Never writes the recipe payload.
  bool setCookingStep(String id, String revision, int? step) {
    final rows = db.select(r'''
      SELECT json_extract(payload, '$.ingredients') AS ingredients,
             json_extract(payload, '$.steps') AS steps
      FROM recipes WHERE id=? AND deleted_at IS NULL
    ''', [id]);
    if (rows.isEmpty) return false;
    final row = rows.single;
    final ingredients = jsonDecode(row['ingredients'] as String) as List;
    final steps = jsonDecode(row['steps'] as String) as List;
    if (cookingRevision(ingredients, steps) != revision) return false;
    final stepCount = steps.whereType<String>().where((s) => s.trim().isNotEmpty).length;
    if (step != null && (step < 0 || step >= stepCount)) return false;
    if (step == null || step == 0) {
      db.execute('DELETE FROM cooking_progress WHERE recipe_id=? AND revision=?', [id, revision]);
    } else {
      db.execute('''
        INSERT INTO cooking_progress(recipe_id,revision,step_index) VALUES (?,?,?)
        ON CONFLICT(recipe_id) DO UPDATE SET revision=excluded.revision,
          step_index=excluded.step_index
      ''', [id, revision, step]);
    }
    return true;
  }

  void save(List<Map<String,dynamic>> recipes) {
    transaction(() {
      final ids = recipes.map((r) => r['id'] as String).toSet();
      final now = DateTime.now().toUtc().toIso8601String();
      for (final row in db.select('SELECT id FROM recipes WHERE deleted_at IS NULL')) {
        if (!ids.contains(row['id'])) {
          db.execute('DELETE FROM cooking_progress WHERE recipe_id=?', [row['id']]);
          db.execute('UPDATE recipes SET deleted_at=?, updated_at=? WHERE id=?', [now,now,row['id']]);
        }
      }
      for (final recipe in recipes) { put(recipe); }
    });
  }
  /// Write one recipe. Other recipes and their attachments are not touched.
  void upsert(Map<String, dynamic> recipe) => transaction(() => put(recipe));

  /// Move one recipe to Recently deleted. Returns false if it was not active.
  bool delete(String id) {
    var deleted = false;
    transaction(() {
      final now = DateTime.now().toUtc().toIso8601String();
      db.execute('UPDATE recipes SET deleted_at=?, updated_at=? WHERE id=? AND deleted_at IS NULL', [now, now, id]);
      deleted = db.updatedRows > 0;
      if (deleted) db.execute('DELETE FROM cooking_progress WHERE recipe_id=?', [id]);
    });
    return deleted;
  }

  void restore(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.execute('UPDATE recipes SET deleted_at=NULL, updated_at=? WHERE id=? AND deleted_at IS NOT NULL', [now,id]);
  }
  void close() => db.dispose();
}
