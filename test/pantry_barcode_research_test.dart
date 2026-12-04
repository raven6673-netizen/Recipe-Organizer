import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_manufacturer_import.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_upc_catalog.dart';
import 'package:sqlite3/sqlite3.dart';

import 'pantry_kikkoman_import_test.dart' as kk;

Map<String, Object> catalogResponse(String description, {String upc = kk.glutenFreeBarcode}) => {
  'code': 'OK',
  'items': [{
    'upc': upc,
    'ean': '0$upc',
    'title': 'Synthetic gluten-free sauce',
    'brand': 'Kikkoman',
    'description': description,
  }],
};

void main() {
  test('UPCitemdb identification ignores descriptions and ingredient fields', () {
    final product = PantryUpcCatalog.parse(
      catalogResponse('Sample sauce.\nINGREDIENTS: Water, sugar.\nDirections: Stir.'),
      kk.glutenFreeBarcode,
    )!;
    expect(product.title, 'Synthetic gluten-free sauce');
    expect(product.brand, 'Kikkoman');
    final ingredientOnly = PantryUpcCatalog.parse({
      'code': 'OK',
      'items': [{
        'upc': kk.glutenFreeBarcode,
        'description': 'Not product identification',
        'ingredients': 'Sample catalog ingredient',
      }],
    }, kk.glutenFreeBarcode);
    expect(ingredientOnly, isNull);
    expect(() => PantryUpcCatalog.parse(
      catalogResponse('Irrelevant', upc: kk.regularBarcode), kk.glutenFreeBarcode,
    ), throwsFormatException);
  });

  test('manufacturer matching continues when UPCitemdb is unavailable', () async {
    PantryUpcCatalog.testLookup = (_) async => throw const FormatException('Unavailable');
    PantryManufacturerImport.testFetch = (uri) async => kk.label(gf: uri.toString() == kk.glutenFree);
    addTearDown(() {
      PantryUpcCatalog.testLookup = null;
      PantryManufacturerImport.testFetch = null;
    });
    final result = await PantryBarcodeResearch.lookup(const PantryItem(
      name: 'Sample sauce', quantity: 1, barcode: kk.glutenFreeBarcode,
      manufacturerUrl: kk.regular,
    ));
    expect(result.catalogUnavailable, isTrue);
    expect(result.official?.page.toString(), kk.glutenFree);
    expect(result.official?.label.barcode, kk.glutenFreeBarcode);
  });

  testWidgets('review never shows catalog ingredients and keeps the printed label unchanged', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(570, 1030);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    final requests = <String>[];
    PantryUpcCatalog.testLookup = (code) async {
      requests.add(code);
      return PantryUpcCatalog.parse(
        catalogResponse('Catalog text.\nINGREDIENTS: Sample catalog ingredient.'), code,
      );
    };
    PantryManufacturerImport.testFetch = (uri) async {
      requests.add(uri.toString());
      return kk.label(gf: true);
    };
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryUpcCatalog.testLookup = null;
      PantryManufacturerImport.testFetch = null;
      db.close();
    });
    db.put(const PantryItem(name: 'Saved sauce', quantity: 1,
      barcode: kk.glutenFreeBarcode,
      printedLabel: {PantryLabelField.ingredients: 'Physical label note.'},
    ));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap('Nutrition Facts');
    expect(requests, isEmpty);
    await tap('Find product and Nutrition Facts');
    expect(requests, [kk.glutenFreeBarcode, kk.glutenFree]);
    final save = find.widgetWithText(FilledButton, 'Save reviewed results');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(find.text('Sample catalog ingredient.'), findsNothing);
    expect(find.text('Catalog text.'), findsNothing);
    await tap('Keep the UPCitemdb product name as a reference');
    await tap('Use this manufacturer label for my package');
    await tap('Save reviewed results');

    final item = db.load().single;
    expect(item.catalogTitle, 'Synthetic gluten-free sauce');
    expect(item.manufacturerUrl, kk.glutenFree);
    expect(item.manufacturerLabel[PantryLabelField.nutrition], contains('Sodium 180mg'));
    expect(item.printedLabel[PantryLabelField.ingredients], 'Physical label note.');

    db.put(PantryItem(id: item.id, name: item.name, quantity: 4,
      barcode: kk.glutenFreeBarcode, printedLabel: item.printedLabel,
      manufacturerUrl: item.manufacturerUrl, manufacturerLabel: item.manufacturerLabel,
    ));
    expect(db.load().single.catalogTitle, 'Synthetic gluten-free sauce');
    db.put(PantryItem(id: item.id, name: item.name, quantity: 4, barcode: kk.regularBarcode));
    expect(db.load().single.catalogTitle, isEmpty);
  });
}
