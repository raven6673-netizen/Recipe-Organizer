import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:recipe_organizer/cookbook.dart';

void main() {
  test('UTF-8 import preserves original Markdown and rejects invalid input', () {
    const original = '  Bread\r\n## Ingredients:\r\n½ cup flour\r\n## Instructions\r\nBake at 350°F\r\n## Notes\r\nServe warm\r\n';
    final decoded = RecipeTextDraft.decodeSource(utf8.encode(original));
    expect(decoded, original);
    final draft = RecipeTextDraft.parse(decoded);
    expect(draft.ingredients, ['½ cup flour']);
    expect(draft.steps, ['Bake at 350°F']);
    expect(() => RecipeTextDraft.decodeSource([255]), throwsFormatException);
    expect(() => RecipeTextDraft.decodeSource([32]), throwsFormatException);
    expect(() => RecipeTextDraft.decodeSource(List.filled(100001, 65)), throwsFormatException);
    expect(() => RecipeTextDraft.decodeSource(List.filled(400001, 65)), throwsFormatException);
  });

  test('Extract headed sections without rewriting quantities or temperatures', () {
    final draft = RecipeTextDraft.parse('Bread\r\nIngredients:\r\n½ cup flour\r\nDirections:\r\nBake at 350°F\r\nNotes:\r\nServe warm');
    expect(draft.ingredients, ['½ cup flour']);
    expect(draft.steps, ['Bake at 350°F']);
    expect(RecipeTextDraft.parse('Unstructured recipe').ingredients, isEmpty);
  });

  setUp(() { RecipeStore.testDatabase = RecipeDatabase(sqlite3.openInMemory()); });
  tearDown(() { RecipeStore.testDatabase?.close(); RecipeStore.testDatabase = null; });
  test('scan pages and rotations survive serialization and toggling a favorite', () {
    const recipe = Recipe(id: 'scan-test', title: 'Test card', ingredients: [], steps: [],
        sourceImageBase64: 'front', sourceImageExtraBase64: ['back'],
        sourceImageQuarterTurns: [3, 1]);
    final restored = Recipe.fromJson(recipe.toJson()).toggleFavorite();
    expect(restored.sourceScanPages, ['front', 'back']);
    expect(restored.sourceImageQuarterTurns, [3, 1]);
    final legacy = recipe.toJson()
      ..remove('sourceImageExtraBase64')
      ..remove('sourceImageQuarterTurns');
    expect(Recipe.fromJson(legacy).sourceScanPages, ['front']);
    expect(Recipe.fromJson(legacy).sourceImageQuarterTurns, isEmpty);
  });

  test('Legacy recipe retains original ingredients and receives metadata defaults', () {
    final recipe = Recipe.fromJson({'id': 'old', 'title': 'Bread', 'ingredients': ['1/2 cup flour'], 'steps': ['Mix'], 'favorite': false});
    expect(recipe.ingredients, ['1/2 cup flour']);
    expect(recipe.servings, 0);
    expect(recipe.notes, isEmpty);
    expect(recipe.photoBase64, isEmpty);
    expect(recipe.originalSource, isEmpty);
    expect(recipe.sourceImageBase64, isEmpty);
    expect(recipe.toggleFavorite().ingredients, recipe.ingredients);
  });
  test('Migration is idempotent and deleted recipes can be restored', () async {
    final db = RecipeStore.testDatabase!;
    const raw = '[{"id":"old","title":"Bread","ingredients":["1/2 cup flour"],"steps":["Mix"],"favorite":false}]';
    db.migrate(raw);
    db.migrate(raw);
    final store = RecipeStore();
    expect((await store.load()).single.id, 'old');
    expect(db.db.select('SELECT quantity FROM ingredients').single['quantity'], 0.5);
    await store.save([]);
    expect(await store.load(), isEmpty);
    expect((await store.load(deleted: true)).single.id, 'old');
    await store.restore('old');
    expect((await store.load()).single.ingredients, ['1/2 cup flour']);
    expect(db.db.select('PRAGMA integrity_check').single.values.single, 'ok');
  });
  test('Original scan remains separate from recipe photo through recovery', () async {
    final store = RecipeStore();
    const recipe = Recipe(id: 'scan', title: 'Bread', ingredients: ['Flour'], steps: ['Mix'], photoBase64: 'AQID', sourceImageBase64: 'BAUG');
    await store.save([recipe.toggleFavorite()]);
    final saved = (await store.load()).single;
    expect(saved.photoBase64, 'AQID');
    expect(saved.sourceImageBase64, 'BAUG');
    await store.save([]);
    await store.restore('scan');
    expect((await store.load()).single.sourceImageBase64, 'BAUG');
  });
  test('PDF attachment validates header and preserves bytes through recovery', () async {
    final bytes = utf8.encode('%PDF-1.4\n%%EOF');
    final encoded = RecipePdfSource.encode(bytes);
    expect(base64Decode(encoded), bytes);
    expect(() => RecipePdfSource.encode([1, 2, 3]), throwsFormatException);
    expect(() => RecipePdfSource.encode(List.filled(10 * 1024 * 1024 + 1, 0)), throwsFormatException);
    final store = RecipeStore();
    final recipe = Recipe(id: 'pdf', title: 'Bread', ingredients: ['Flour'], steps: ['Mix'], sourcePdfBase64: encoded);
    await store.save([recipe.toggleFavorite()]);
    expect((await store.load()).single.sourcePdfBase64, encoded);
    await store.save([]);
    await store.restore('pdf');
    expect((await store.load()).single.sourcePdfBase64, encoded);
  });
  test('Photo payload survives favorites, storage and recovery', () async {
    final store = RecipeStore();
    const recipe = Recipe(id: 'photo', title: 'Bread', ingredients: ['Flour'], steps: ['Mix'], photoBase64: 'AQID');
    await store.save([recipe.toggleFavorite()]);
    expect((await store.load()).single.photoBase64, 'AQID');
    await store.save([]);
    await store.restore('photo');
    expect((await store.load()).single.photoBase64, 'AQID');
  });
  test('Original source survives storage, favorites and recovery verbatim', () async {
    final store = RecipeStore();
    const original = '  Bread\n½ cup flour\nBake at 350°F\n';
    const recipe = Recipe(id: 'source', title: 'Bread', ingredients: ['1/2 cup flour'], steps: ['Bake'], originalSource: original);
    await store.save([recipe.toggleFavorite()]);
    expect((await store.load()).single.originalSource, original);
    await store.save([]);
    await store.restore('source');
    expect((await store.load()).single.originalSource, original);
  });
  test('upsert writes one recipe without touching the others', () async {
    final db = RecipeStore.testDatabase!;
    final store = RecipeStore();
    const bread = Recipe(id: 'bread', title: 'Bread', ingredients: ['2 cups flour'], steps: ['Mix'], photoBase64: 'AQID');
    const soup = Recipe(id: 'soup', title: 'Soup', ingredients: ['1 onion'], steps: ['Simmer']);
    await store.save([bread, soup]);
    // Mark rows so a rewrite of either table would be visible.
    db.db.execute("UPDATE recipes SET updated_at='untouched'");
    final breadIngredientRowid = db.db.select("SELECT rowid FROM ingredients WHERE recipe_id='bread'").single['rowid'];

    await store.upsert(const Recipe(id: 'soup', title: 'Soup', ingredients: ['2 onions'], steps: ['Simmer']));
    final stamps = {for (final row in db.db.select('SELECT id, updated_at FROM recipes')) row['id']: row['updated_at']};
    expect(stamps['bread'], 'untouched');
    expect(stamps['soup'], isNot('untouched'));
    expect(db.db.select("SELECT rowid FROM ingredients WHERE recipe_id='bread'").single['rowid'], breadIngredientRowid);
    expect(db.db.select("SELECT quantity FROM ingredients WHERE recipe_id='soup'").single['quantity'], 2);

    // A new recipe is appended; an identical one is a no-op.
    await store.upsert(const Recipe(id: 'tea', title: 'Tea', ingredients: [], steps: []));
    db.db.execute("UPDATE recipes SET updated_at='untouched'");
    await store.upsert(bread);
    expect(db.db.select("SELECT updated_at FROM recipes WHERE id='bread'").single['updated_at'], 'untouched');
    expect((await store.load()).map((r) => r.id), unorderedEquals(['bread', 'soup', 'tea']));
    expect((await store.load()).firstWhere((r) => r.id == 'bread').photoBase64, 'AQID');
  });

  test('delete moves one recipe to Recently deleted and clears its bookmark', () async {
    final db = RecipeStore.testDatabase!;
    final store = RecipeStore();
    const bread = Recipe(id: 'bread', title: 'Bread', ingredients: ['Flour'], steps: ['Mix', 'Bake']);
    const soup = Recipe(id: 'soup', title: 'Soup', ingredients: ['Onion'], steps: ['Chop', 'Simmer']);
    await store.save([bread, soup]);
    expect(db.setCookingStep('bread', RecipeDatabase.cookingRevision(bread.ingredients, bread.steps), 1), isTrue);
    expect(db.setCookingStep('soup', RecipeDatabase.cookingRevision(soup.ingredients, soup.steps), 1), isTrue);

    expect(db.delete('bread'), isTrue);
    expect(db.delete('bread'), isFalse, reason: 'already deleted');
    expect(db.delete('missing'), isFalse);
    expect((await store.load()).single.id, 'soup');
    expect((await store.load(deleted: true)).single.id, 'bread');
    expect(db.cookingBookmarks().map((b) => b.recipeId), ['soup']);

    await store.restore('bread');
    expect((await store.load()).map((r) => r.id), unorderedEquals(['bread', 'soup']));
    expect(db.db.select('PRAGMA integrity_check').single.values.single, 'ok');
  });

  test('upsert revives a deleted recipe with the same id', () async {
    final store = RecipeStore();
    const bread = Recipe(id: 'bread', title: 'Bread', ingredients: ['Flour'], steps: ['Mix']);
    await store.upsert(bread);
    await store.delete('bread');
    expect(await store.load(), isEmpty);
    await store.upsert(bread);
    expect((await store.load()).single.id, 'bread');
    expect(await store.load(deleted: true), isEmpty);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  test('Recipe store round trips ingredients, steps and favorites', () async {
    SharedPreferences.setMockInitialValues({});
    final store = RecipeStore();
    expect(await store.load(), isEmpty);
    const recipe = Recipe(id: '1', title: 'Bread', ingredients: ['2 cups flour'], steps: ['Mix'], servings: 4, prepMinutes: 10, cookMinutes: 30, category: 'Baking', notes: 'Family favorite');
    await store.save([recipe.toggleFavorite()]);
    final loaded = (await RecipeStore().load()).single;
    expect(loaded.toJson(), recipe.toggleFavorite().toJson());
  });
}
