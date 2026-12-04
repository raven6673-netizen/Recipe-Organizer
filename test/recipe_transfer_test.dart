import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/local_households.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:recipe_organizer/recipe_transfer.dart';
import 'package:recipe_organizer/recipe_transfer_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const recipe = Recipe(
  id: 'source-record',
  title: 'Sample beans',
  ingredients: ['1 cup beans'],
  steps: ['Simmer until tender.'],
  notes: 'Not exported',
  photoBase64: 'synthetic-image-data',
);

const fields = {
  'title': 'Sample beans',
  'ingredients': ['1 cup beans'],
  'steps': ['Simmer until tender.'],
};

class MemoryTransferFiles extends RecipeTransferIO {
  Uint8List? bytes;
  int saves = 0;

  @override
  Future<Uint8List?> open() async => bytes;

  @override
  Future<bool> save(Uint8List data) async {
    bytes = Uint8List.fromList(data);
    saves++;
    return true;
  }
}

Future<LocalHouseholds> registry() async {
  SharedPreferences.setMockInitialValues({
    LocalHouseholds.storageKey: '{"active":0,"names":["My kitchen","Weekend kitchen"]}',
  });
  final h = LocalHouseholds();
  await h.load();
  addTearDown(h.dispose);
  return h;
}

RecipeDatabase memoryCookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  test('only accepts bounded recipe text with a supported version', () async {
    final original = TransferRecipe.parse(fields);
    final encoded = RecipeTransferFile.encode([original]);
    final decoded = RecipeTransferFile.decode(encoded).single;
    expect(decoded.fields, fields);
    expect(decoded.fingerprint, original.fingerprint);
    expect(TransferRecipe.parse({
      'steps': fields['steps'], 'title': fields['title'], 'ingredients': fields['ingredients'],
    }).fingerprint, original.fingerprint);
    for (final invalid in [
      {'format': RecipeTransferFile.kind, 'version': 2, 'recipes': [fields]},
      {'format': RecipeTransferFile.kind, 'version': 1, 'recipes': []},
      {'format': RecipeTransferFile.kind, 'version': 1, 'recipes': [
        {...fields, 'photoBase64': 'unapproved'},
      ]},
      {'format': RecipeTransferFile.kind, 'version': 1, 'recipes': [
        {...fields, 'ingredients': [17]},
      ]},
      {'format': RecipeTransferFile.kind, 'version': 1, 'recipes': List.filled(21, fields)},
    ]) {
      expect(() => RecipeTransferFile.decode(utf8.encode(jsonEncode(invalid))),
          throwsFormatException);
    }
    expect(() => RecipeTransferFile.decode(Uint8List.fromList([255])), throwsFormatException);
    await expectLater(RecipeTransferFile.readBounded(Stream.fromIterable([
      Uint8List(RecipeTransferFile.maxBytes), [1],
    ])), throwsFormatException);
  });

  test('copies between isolated cookbooks without replacing or restoring a recipe', () async {
    final h = await registry();
    final a = memoryCookbook()..put(recipe.toJson());
    final b = memoryCookbook()..put({
      ...recipe.toJson(), 'title': 'Unrelated existing recipe',
    });
    final store = RecipeTransferStore(h, openDatabase: (slot) async => slot == 0 ? a : b);
    final candidates = (await store.catalog(h.active)).recipes;
    final bytes = await store.prepareExport(h.active, candidates);
    expect(utf8.decode(bytes), isNot(contains('source-record')));
    expect(utf8.decode(bytes), isNot(contains('Not exported')));
    expect(utf8.decode(bytes), isNot(contains('synthetic-image-data')));
    await h.select(1);
    await expectLater(store.prepareExport(h.profiles.first, candidates), throwsStateError);
    expect(await store.importReviewed(h.active, bytes), (added: 1, skipped: 0));
    expect(b.load(), hasLength(2));
    expect(b.load().singleWhere((r) => r['id'] == recipe.id)['title'],
        'Unrelated existing recipe');
    expect(await store.importReviewed(h.active, bytes), (added: 0, skipped: 1));
    b.save(b.load().where((r) => r['id'] == recipe.id).toList());
    expect(await store.importReviewed(h.active, bytes), (added: 0, skipped: 1));
    expect(b.load(deleted: true).single['title'], recipe.title);
    expect(a.load().single, recipe.toJson());
    await h.select(0);
    a.put({...recipe.toJson(), 'steps': ['New instructions']});
    await expectLater(store.prepareExport(h.active, candidates), throwsStateError);
  });

  testWidgets('leaves file and cookbook untouched until the corresponding review is approved', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final h = (await tester.runAsync(registry))!;
    final db = memoryCookbook()..put(recipe.toJson());
    final files = MemoryTransferFiles();
    final store = RecipeTransferStore(h, openDatabase: (_) async => db);
    await tester.pumpWidget(MaterialApp(home: RecipeTransferPage(
      households: h, store: store, files: files,
    )));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final control = find.text(label);
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
    }

    await tap('Choose recipes to export');
    await tap(recipe.title);
    await tap('Review export');
    expect(find.text('1 cup beans'), findsOneWidget);
    expect(find.text('Not exported'), findsNothing);
    expect(files.saves, 0);
    await tap('Cancel');
    expect(files.saves, 0);
    await tap('Review export');
    await tap('Save recipe transfer file');
    expect(files.saves, 1);
    expect(RecipeTransferFile.decode(files.bytes!).single.fields, fields);

    db.save([]);
    await tap('Open recipe transfer file');
    expect(find.text('Import to: My kitchen'), findsOneWidget);
    expect(db.load(), isEmpty);
    await tap('Cancel');
    expect(db.load(), isEmpty);
    await tap('Open recipe transfer file');
    await tap('Import these recipes');
    expect(db.load().single['title'], recipe.title);
    expect(db.load().single['notes'], '');
  });
}
