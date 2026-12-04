import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/household_share_plan.dart';
import 'package:recipe_organizer/local_households.dart';
import 'package:recipe_organizer/local_recipe_copy.dart';
import 'package:recipe_organizer/local_recipe_copy_page.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const sourceRecipe = Recipe(
  id: 'recipe-one',
  title: 'Example flatbread',
  ingredients: ['1 cup flour', '1 tsp salt'],
  steps: ['Mix the dough.', 'Cook in a pan.'],
  notes: 'Private note',
  photoBase64: 'not-a-real-photo',
  sourcePdfBase64: 'not-a-real-document',
  servings: 4,
);

Future<LocalHouseholds> registry() async {
  SharedPreferences.setMockInitialValues({
    LocalHouseholds.storageKey: '{"active":0,"names":["My kitchen","Weekend kitchen","Test kitchen"]}',
  });
  final result = LocalHouseholds();
  await result.load();
  addTearDown(result.dispose);
  return result;
}

RecipeDatabase memoryCookbook() {
  final db = RecipeDatabase(sqlite3.openInMemory());
  addTearDown(db.close);
  return db;
}

void main() {
  test('copies only reviewed text without overwriting or reviving a recipe', () async {
    final households = await registry();
    final source = memoryCookbook()..put(sourceRecipe.toJson());
    final target = memoryCookbook()..put({
      ...sourceRecipe.toJson(), 'title': 'Same original ID in a different household',
    });
    final service = LocalRecipeCopy(households, openDatabase: (id) async =>
        id == 0 ? source : target);
    final snapshot = await service.load(0);
    final plan = HouseholdSharePlan(
      source: snapshot.source,
      destination: const ShareDestination('1', 'Weekend kitchen'),
      selections: {snapshot.source.records.single.key},
    );
    expect(await service.copy(plan), (copied: 1, skipped: 0));
    expect(source.load().single, sourceRecipe.toJson());
    final newRecipe = target.load().singleWhere((r) => r['title'] == sourceRecipe.title);
    expect(newRecipe['ingredients'], sourceRecipe.ingredients);
    expect(newRecipe['steps'], sourceRecipe.steps);
    expect(newRecipe['notes'], '');
    expect(newRecipe['photoBase64'], '');
    expect(newRecipe['sourcePdfBase64'], '');
    expect(newRecipe['servings'], 0);
    expect(target.load().singleWhere((r) => r['id'] == sourceRecipe.id)['title'],
        'Same original ID in a different household');
    target.put({...newRecipe, 'title': 'Edited destination'});
    expect(await service.copy(plan), (copied: 0, skipped: 1));
    expect(target.load().any((r) => r['title'] == 'Edited destination'), isTrue);
    target.save(target.load().where((r) => r['id'] != newRecipe['id']).toList());
    expect(await service.copy(plan), (copied: 0, skipped: 1));
    expect(target.load(deleted: true).single['id'], newRecipe['id']);
  });

  test('rejects stale reviews, deleted recipes and the wrong household', () async {
    final households = await registry();
    final source = memoryCookbook()..put(sourceRecipe.toJson());
    final target = memoryCookbook();
    final service = LocalRecipeCopy(households, openDatabase: (id) async =>
        id == 0 ? source : target);
    final snapshot = await service.load(0);
    final ids = {snapshot.source.records.single.key};
    final plan = HouseholdSharePlan(
      source: snapshot.source,
      destination: const ShareDestination('1', 'Weekend kitchen'),
      selections: ids,
    );
    final wrong = HouseholdSharePlan(
      source: snapshot.source,
      destination: const ShareDestination('0', 'My kitchen'),
      selections: ids,
    );
    await expectLater(service.copy(wrong), throwsStateError);
    source.put({...sourceRecipe.toJson(), 'title': 'Changed after review'});
    await expectLater(service.copy(plan), throwsStateError);
    source.save([]);
    expect((await service.load(0)).source.records, isEmpty);
    await expectLater(service.copy(plan), throwsStateError);
    await households.select(1);
    await expectLater(service.copy(plan), throwsStateError);
    expect(target.load(), isEmpty);
  });

  testWidgets('resets selection on destination changes and requires review to copy',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 980);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final households = (await tester.runAsync(registry))!;
    final source = memoryCookbook()..put(sourceRecipe.toJson());
    final first = memoryCookbook();
    final second = memoryCookbook();
    final service = LocalRecipeCopy(households, openDatabase: (id) async =>
        [source, first, second][id]);
    await tester.pumpWidget(MaterialApp(home: LocalRecipeCopyPage(
      households: households, service: service,
    )));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    final dropdown = find.byKey(const ValueKey('local-copy-destination'));
    await tap(dropdown);
    await tap(find.text('Weekend kitchen').last);
    await tap(find.text(sourceRecipe.title));
    expect(find.textContaining('1 selected'), findsOneWidget);
    await tap(dropdown);
    await tap(find.text('Test kitchen').last);
    expect(find.textContaining('0 selected'), findsOneWidget);
    await tap(find.text(sourceRecipe.title));
    await tap(find.text('Review selected recipes'));
    expect(find.text('To: Test kitchen'), findsOneWidget);
    expect(find.text('1 cup flour'), findsOneWidget);
    expect(find.text('Mix the dough.'), findsOneWidget);
    expect(find.text('Private note'), findsNothing);
    final copy = find.widgetWithText(FilledButton, 'Copy selected recipes');
    expect(tester.widget<FilledButton>(copy).onPressed, isNull);
    expect(second.load(), isEmpty);
    await tap(find.text('I reviewed the destination and these recipes'));
    await tap(copy);
    expect(first.load(), isEmpty);
    expect(second.load().single['title'], sourceRecipe.title);
    expect(find.textContaining('Copied 1 to Test kitchen'), findsOneWidget);
  });
}
