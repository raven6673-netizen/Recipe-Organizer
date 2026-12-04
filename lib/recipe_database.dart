import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'ingredient.dart';

class RecipeDatabase {
  RecipeDatabase(this.db) {
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('CREATE TABLE IF NOT EXISTS recipes (id TEXT PRIMARY KEY, payload TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT)');
    db.execute('CREATE TABLE IF NOT EXISTS ingredients (recipe_id TEXT NOT NULL REFERENCES recipes(id), position INTEGER NOT NULL, original TEXT NOT NULL, quantity REAL, unit TEXT NOT NULL, name TEXT NOT NULL, PRIMARY KEY(recipe_id, position))');
    db.execute('CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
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

  void save(List<Map<String,dynamic>> recipes) {
    transaction(() {
      final ids = recipes.map((r) => r['id'] as String).toSet();
      final now = DateTime.now().toUtc().toIso8601String();
      for (final row in db.select('SELECT id FROM recipes WHERE deleted_at IS NULL')) {
        if (!ids.contains(row['id'])) db.execute('UPDATE recipes SET deleted_at=?, updated_at=? WHERE id=?', [now,now,row['id']]);
      }
      for (final recipe in recipes) { put(recipe); }
    });
  }
  void restore(String id) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.execute('UPDATE recipes SET deleted_at=NULL, updated_at=? WHERE id=? AND deleted_at IS NOT NULL', [now,id]);
  }
  void close() => db.dispose();
}
