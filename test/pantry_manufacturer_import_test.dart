import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_manufacturer_import.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const link = 'https://www.campbells.com/products/kids-soup/synthetic-example/';
const fixture = '''
<link rel="canonical" href="$link">
<h1 class="pdp-hero-heading">Synthetic Soup</h1>
<a class="varient-card" data-mikmak-upc="36000291452">12 oz</a>
<div class="pdp-nutrition-ingredients-inner">
<table class="nfp-nutrition-facts-table">
<thead>
<tr><td>Nutrition Facts</td></tr>
<tr><td>About 3 Servings Per Container</td></tr>
</thead>
<tbody>
<tr><th>Serving size</th><td>1 cup (225g)</td></tr>
<tr><th>Calories</th><td>145</td></tr>
<tr><th>Sodium</th><td>120mg</td><td>5%</td></tr>
<tr><td>Includes 2g Added Sugars</td><td>4%</td></tr>
</tbody>
</table>
<div class="nutrition-table-ingredients"><p><strong>Ingredients</strong><br>
Water, vegetables, contains less than 2% of: rice flour, salt.
CONTAINS: SOY, WHEAT.</p></div>
</div>
''';

void main() {
  test('selects the exact manufacturer page and parses rows and warnings', () {
    final uri = PantryManufacturerImport.supportedPage('$link.')!;
    expect(uri.toString(), link);
    expect(PantryManufacturerImport.supportedPage('https://example.com/products/kids-soup/test/'), isNull);
    expect(PantryManufacturerImport.supportedPage('$link?variant=other'), isNull);
    final draft = PantryManufacturerImport.parse(uri, fixture);
    expect(draft.size, '12 oz');
    expect(draft.barcode, '036000291452');
    expect(draft.fields[PantryLabelField.nutrition], contains('Sodium 120mg 5%'));
    expect(draft.fields[PantryLabelField.nutrition], contains('Includes 2g Added Sugars 4%'));
    expect(draft.fields[PantryLabelField.ingredients], contains('contains less than 2% of: rice flour, salt.'));
    expect(draft.fields[PantryLabelField.ingredients], isNot(contains('CONTAINS: SOY')));
    expect(draft.fields[PantryLabelField.claims], 'CONTAINS: SOY, WHEAT.');
    expect(() => PantryManufacturerImport.parse(uri, fixture.replaceFirst(link,
        'https://www.campbells.com/products/kids-soup/other/')), throwsFormatException);
    expect(() => PantryManufacturerImport.parse(uri, '$fixture<a class="varient-card">16 oz</a>'),
        throwsFormatException);
  });

  testWidgets('imports only on tap and saves website text separately after review', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    final opens = <Uri>[];
    PantryStore.testDatabase = db;
    PantryManufacturerImport.testFetch = (uri) async {
      opens.add(uri);
      return fixture;
    };
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryManufacturerImport.testFetch = null;
      db.close();
    });
    db.put(const PantryItem(name: 'Synthetic Soup', quantity: 1,
        barcode: '036000291452', manufacturerUrl: link,
        printedLabel: {PantryLabelField.ingredients: 'Printed ingredient note.'}));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    Future<void> tap(String name) async {
      final button = find.text(name);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    await tap('Nutrition Facts');
    expect(opens, isEmpty);
    expect(find.byTooltip('Gluten: listed or flagged · Website'), findsNothing);
    await tap('Import website label');
    expect(opens.single.toString(), link);
    expect(db.load().single.manufacturerLabel, isEmpty);
    final save = find.widgetWithText(FilledButton, 'Save website label');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tap('This website label matches my product and package');
    await tap('Save website label');
    final item = db.load().single;
    expect(item.manufacturerLabel[PantryLabelField.nutrition], contains('Sodium 120mg 5%'));
    expect(item.printedLabel[PantryLabelField.ingredients], 'Printed ingredient note.');
    expect(item.webReviewPending, isTrue);
    expect(find.byTooltip('Gluten: listed or flagged · Website'), findsOneWidget);
    expect(find.text('No gluten-free claim recorded'), findsNothing);
    await tap('Nutrition Facts');
    expect(find.text('Compare website details with package'), findsOneWidget);
    expect(find.text('Nutrition Facts from manufacturer website'), findsOneWidget);
    expect(find.text('Ingredients from manufacturer website'), findsNothing);
    expect(find.text('Printed ingredient note.'), findsOneWidget);
    await tap('Manufacturer label (reference only)');
    expect(find.text('Ingredients from manufacturer website'), findsOneWidget);
  });
}
