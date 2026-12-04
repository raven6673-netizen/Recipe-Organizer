import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/dietary_preferences.dart';
import 'package:recipe_organizer/dietary_watch.dart';
import 'package:recipe_organizer/local_households.dart';
import 'package:recipe_organizer/main.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('separate SQLite files keep original data in My kitchen', () async {
    const legacy = Recipe(
      id: 'same-id',
      title: 'Primary recipe',
      ingredients: ['1 cup oats'],
      steps: ['Mix.'],
    );
    SharedPreferences.setMockInitialValues({
      RecipeStore.key: jsonEncode([legacy.toJson()]),
      DietaryPreferences.storageKey: ['egg'],
    });
    final root = Directory.systemTemp.createTempSync();
    HouseholdStorage.testDirectory = root;
    addTearDown(() {
      HouseholdStorage.testDirectory = null;
      root.deleteSync(recursive: true);
    });

    final homeRecipes = await const RecipeStore().database();
    addTearDown(homeRecipes.close);
    final otherRecipes = await const RecipeStore(householdId: 1).database();
    addTearDown(otherRecipes.close);
    expect(homeRecipes.load().single['title'], 'Primary recipe');
    expect(otherRecipes.load(), isEmpty);
    otherRecipes.put({
      ...legacy.toJson(),
      'title': 'Second household recipe',
    });
    homeRecipes.save([]);
    expect(homeRecipes.load(deleted: true).single['id'], 'same-id');
    expect(otherRecipes.load().single['title'], 'Second household recipe');
    expect(otherRecipes.load(deleted: true), isEmpty);

    final homePantry = await PantryStore.open();
    addTearDown(homePantry.close);
    final otherPantry = await PantryStore.open(householdId: 1);
    addTearDown(otherPantry.close);
    const barcode = '036000291452';
    homePantry.put(const PantryItem(
      name: 'Primary item',
      quantity: 2,
      barcode: barcode,
    ));
    expect(otherPantry.findBarcode(barcode), isEmpty);
    otherPantry.put(const PantryItem(
      name: 'Second household item',
      quantity: 1,
      barcode: barcode,
    ));
    expect(homePantry.findBarcode(barcode).single.name, 'Primary item');
    expect(otherPantry.findBarcode(barcode).single.name, 'Second household item');
    final files = root.listSync().map((entry) => entry.path).toSet();
    expect(files, contains('${root.path}${Platform.pathSeparator}pantry.sqlite'));
    expect(files, contains('${root.path}${Platform.pathSeparator}cookbook.sqlite'));

    final homeDietary = DietaryPreferences();
    final otherDietary = DietaryPreferences(householdId: 1);
    addTearDown(homeDietary.dispose);
    addTearDown(otherDietary.dispose);
    await homeDietary.load();
    await otherDietary.load();
    expect(homeDietary.selected, {DietaryWatch.egg});
    expect(otherDietary.selected, DietaryWatch.defaults);
    await otherDietary.save({DietaryWatch.soy});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(DietaryPreferences.storageKey), ['egg']);
    final reopened = DietaryPreferences(householdId: 1);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.selected, {DietaryWatch.soy});
  });

  test('does not accept an invalid profile index or overwrite a bad registry', () async {
    const raw = '{"active":2,"names":["My kitchen"]}';
    SharedPreferences.setMockInitialValues({LocalHouseholds.storageKey: raw});
    final registry = LocalHouseholds();
    addTearDown(registry.dispose);
    await registry.load();
    expect(registry.failed, isTrue);
    expect(registry.ready, isFalse);
    await expectLater(registry.add('Another'), throwsStateError);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LocalHouseholds.storageKey), raw);
  });

  testWidgets('creates and switches households from the real Household tab', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = label == 'Household'
          ? find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(label),
            )
          : find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Household');
    expect(find.text('Active: My kitchen'), findsOneWidget);
    await tap('Local households');
    expect(find.textContaining('This device only.'), findsOneWidget);
    await tap('Add local household');
    await tester.enterText(find.byType(TextFormField), 'Weekend kitchen');
    await tap('Create household');
    expect(
      tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Weekend kitchen'),
      ).selected,
      isTrue,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Active: Weekend kitchen'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();
    await tap('Household');
    expect(find.text('Active: Weekend kitchen'), findsOneWidget);
    await tap('Local households');
    await tap('My kitchen');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Active: My kitchen'), findsOneWidget);
  });
}
