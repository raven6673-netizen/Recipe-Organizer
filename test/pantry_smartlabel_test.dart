import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_manufacturer_import.dart';
import 'package:recipe_organizer/pantry_manufacturer_source.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const page = 'https://smartlabel.pepsico.info/036000291452-0001-en-US/index.html';
const data = 'https://smartlabel.myproduct.info/036000291452-0001-en-US/product.json';
const retailer = 'https://retailer.example/products/pantry/snacks';
const fixtureHtml = '<link rel="alternate" type="application/json" href="$data">';

String fixture({String variant = '0001', int indent = 1}) => jsonEncode({
  'status': 'Published',
  'product_name': 'Synthetic cheese snack',
  'product_upc': '036000291452',
  'gtin': '00036000291452',
  'product_variant': variant,
  'locale': 'en-US',
  'descriptive_size': 'Net Wt 8 oz (227 g)',
  'ingredients': [
    {'name': 'Corn', 'indent': 0},
    {'name': 'Cheese', 'indent': 0},
    {'name': 'Milk', 'indent': indent},
    {'name': 'And less than 2% of:', 'indent': 0},
    {'name': 'Salt', 'indent': 1},
  ],
  'allergen_information': [
    {'allergen_containment_code': 'Milk', 'allergen_type_code': 'Contains'},
    {'allergen_containment_code': 'Soy', 'allergen_type_code': 'May Contain'},
    {'allergen_containment_code': 'Gluten', 'allergen_type_code': 'Not Contained'},
  ],
  'nutrition_information': [{
    'nutrient_serving_size_per': '7',
    'nutrient_serving_size': 'About 10 pieces (28 g)',
    'nutrition_details': [
      {'nutrient_name': 'Calories', 'nutrient_qty': '100', 'nutrient_qty_uom_code': ''},
      {'nutrient_name': 'Total Fat', 'nutrient_qty': '3', 'nutrient_qty_uom_code': 'g', 'daily_value_percentage': '4'},
      {'nutrient_name': 'Sodium', 'nutrient_qty': '90', 'nutrient_qty_uom_code': 'mg', 'daily_value_percentage': '4%'},
      {'nutrient_name': 'Protein', 'nutrient_qty': '1', 'nutrient_qty_uom_code': 'g'},
    ],
  }],
});

void main() {
  test('only the exact official product page may select advertised JSON', () async {
    final seen = <Uri>[];
    PantryManufacturerImport.testFetch = (uri) async {
      seen.add(uri);
      if (uri.toString() == page) return fixtureHtml;
      if (uri.toString() == data) return fixture();
      throw StateError('Unexpected fetch target');
    };
    addTearDown(() => PantryManufacturerImport.testFetch = null);
    expect(PantryManufacturerImport.supportedPage(retailer), isNull);
    expect(PantryManufacturerImport.supportedPage(data), isNull);
    expect(PantryManufacturerImport.supportedPage(
      'https://smartlabel.pepsico.info/036000291453-0001-en-US/index.html',
    ), isNull);
    final label = await PantryManufacturerImport.load('$page#ingredients');
    expect(seen.map((uri) => uri.toString()), [page, data]);
    expect(label.barcode, '036000291452');
    expect(label.size, 'Net Wt 8 oz (227 g)');
    expect(label.fields[PantryLabelField.nutrition], contains('Sodium 90mg 4%'));
    expect(label.fields[PantryLabelField.ingredients], 'Corn, Cheese (Milk), And less than 2% of: Salt');
    expect(label.fields[PantryLabelField.claims], 'Contains: Milk.\nMay contain: Soy.');
    for (final json in [fixture(variant: '0002'), fixture(indent: 3)]) {
      expect(() => PantryManufacturerImport.parseSmartLabel(Uri.parse(page), json),
          throwsFormatException);
    }
    var hits = 0;
    PantryManufacturerImport.testFetch = (_) async {
      hits++;
      return fixtureHtml.replaceAll('smartlabel.myproduct.info', 'unrelated.example');
    };
    await expectLater(PantryManufacturerImport.load(page), throwsFormatException);
    expect(hits, 1);
  });

  test('parent hints use known brand names rather than retailer ownership', () {
    final known = PantryManufacturerSource.identity(
      name: 'Cheetos Example', brand: 'Cheetos', packageSize: '8 oz',
      barcode: '036000291452',
    );
    expect(PantryManufacturerSource.parentHint(known)?.parent, 'PepsiCo');
    final search = PantryManufacturerSource.officialLabelSearch(known);
    expect(search?.queryParameters['q'], contains('site:smartlabel.pepsico.info'));
    expect(search?.queryParameters['q'], isNot(contains('036000291452')));
    expect(PantryManufacturerSource.parentHint(
      PantryManufacturerSource.identity(name: 'Cheetos Example', brand: 'Unknown Brand'),
    ), isNull);
    expect(PantryManufacturerSource.parentHint(
      PantryManufacturerSource.identity(name: 'Soup', brand: 'Campbell’s'),
    )?.parent, 'The Campbell’s Company');
  });

  testWidgets('retail sources are offered and supported SmartLabel data saves separately', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryManufacturerImport.testFetch = null;
      db.close();
    });
    PantryManufacturerImport.testFetch = (uri) async => uri.toString() == page ? fixtureHtml : fixture();
    db.put(const PantryItem(
      name: 'Retail example', brand: 'Cheetos', quantity: 1, manufacturerUrl: retailer,
    ));
    db.put(const PantryItem(
      name: 'SmartLabel example', quantity: 1, manufacturerUrl: page,
      barcode: '036000291452',
    ));
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: Pantry())),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tap(find.text('Nutrition Facts').first);
    expect(find.text('Check website information against the exact package.'), findsOneWidget);
    expect(find.text('Parent company: PepsiCo'), findsOneWidget);
    expect(find.text('Import website label'), findsOneWidget);
    await tap(find.text('Close'));
    await tap(find.text('Nutrition Facts').last);
    await tap(find.text('Import website label'));
    await tap(find.text('This website label matches my product and package'));
    await tap(find.text('Save website label'));
    final saved = db.load().singleWhere((v) => v.name == 'SmartLabel example');
    expect(saved.manufacturerLabel[PantryLabelField.ingredients], contains('Cheese (Milk)'));
    expect(saved.printedLabel, isEmpty);
  });
}
