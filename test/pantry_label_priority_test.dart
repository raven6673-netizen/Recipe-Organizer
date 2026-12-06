import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const website = {
  PantryLabelField.nutrition: 'Nutrition Facts\nServing size 1 cup\nCalories 150\nSodium 340mg 15%',
  PantryLabelField.ingredients: 'Website ingredient draft.',
  PantryLabelField.claims: 'Contains: soy.',
};

void main() {
  test('displayed labels choose each nonblank package field independently', () {
    const item = PantryItem(
      name: 'Sample Pantry Item', quantity: 1,
      printedLabel: {
        PantryLabelField.ingredients: 'Printed ingredient list.',
        PantryLabelField.nutrition: '  ',
      },
      manufacturerLabel: website,
    );
    final nutrition = item.displayedLabel(PantryLabelField.nutrition);
    final ingredients = item.displayedLabel(PantryLabelField.ingredients);
    expect(nutrition?.origin, PantryLabelOrigin.manufacturer);
    expect(nutrition?.text, website[PantryLabelField.nutrition]);
    expect(ingredients?.origin, PantryLabelOrigin.package);
    expect(ingredients?.text, 'Printed ingredient list.');
    expect(item.displayedLabel(PantryLabelField.claims), isNull);
  });

  testWidgets('manufacturer data is first until matching scanned fields are saved', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    final scans = [
      'Ingredients: Printed ingredient list.',
      'Nutrition Facts\nServing size 1 cup\nCalories 100\nSodium 200mg 9%',
    ].iterator;
    PantryLabelScanner.testCapture = () async => scans.moveNext() ? scans.current : null;
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryLabelScanner.testCapture = null;
      db.close();
    });
    db.put(const PantryItem(
      name: 'Sample Pantry Item', quantity: 1,
      manufacturerUrl: 'https://www.campbells.com/products/test/item/',
      manufacturerLabel: website,
    ));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> scan(String panel) async {
      await tap('Sample Pantry Item');
      await tap('Scan package label');
      await tap(panel);
      await tap('Use reviewed label text');
      await tap('Save item');
      await tap('Nutrition Facts');
    }

    await tap('Nutrition Facts');
    expect(find.text('Nutrition Facts from manufacturer website'), findsOneWidget);
    expect(find.text('Ingredients from manufacturer website'), findsOneWidget);
    expect(find.text('Manufacturer label (reference only)'), findsNothing);
    await tap('Close');

    await scan('Ingredients only');
    expect(find.text('Printed ingredient list.'), findsOneWidget);
    expect(find.text('Nutrition Facts from manufacturer website'), findsOneWidget);
    expect(find.text('Ingredients from manufacturer website'), findsNothing);
    await tap('Close');

    await scan('Nutrition Facts and ingredients');
    expect(find.text('Printed ingredient list.'), findsOneWidget);
    expect(find.text('Nutrition Facts from package'), findsOneWidget);
    expect(find.text('Nutrition Facts from manufacturer website'), findsNothing);
    await tap('Manufacturer label (reference only)');
    expect(find.text('Nutrition Facts from manufacturer website'), findsOneWidget);
    expect(find.text('Ingredients from manufacturer website'), findsOneWidget);
    expect(db.load().single.manufacturerLabel, website);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
