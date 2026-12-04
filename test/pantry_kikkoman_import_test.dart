import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_manufacturer_dialog.dart';
import 'package:recipe_organizer/pantry_manufacturer_import.dart';
import 'package:recipe_organizer/pantry_manufacturer_import_dialog.dart';
import 'package:recipe_organizer/pantry_manufacturer_source.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const regular = 'https://kikkomanusa.com/products/hoisin-sauce/';
const glutenFree = 'https://kikkomanusa.com/products/gluten-free-hoisin-sauce/';
const regularBarcode = '041390015403';
const glutenFreeBarcode = '041390024351';

String label({bool gf = false, String? certifications}) {
  String row(String name, String amount, String percent) =>
      '<div class="nutrition-row"><span class="label">$name</span>'
      '<span class="value-gram">$amount</span><span class="value-percent">$percent</span></div>';
  return '''
<link rel="canonical" href="${gf ? glutenFree : regular}">
<div class="product-image">
  <img class="wp-post-image" ${gf ? 'src' : 'src="data:image/svg+xml,placeholder" data-lazy-src'}="https://kikkomanusa.com/wp-content/uploads/${gf ? '02435' : '01540'}-Synthetic.webp">
</div>
<div class="col-details">
  <h1 class="title">${gf ? 'Gluten-Free Hoisin Sauce' : 'Hoisin Sauce'}</h1>
  <ul class="variation-menu">
    <li><a class="btn-filter active" href="${gf ? glutenFree : regular}">${gf ? '13.2 FL OZ' : '9.3 WT OZ'}</a></li>
  </ul>
  <div id="product-info">
    <div class="info-section">
      <span class="section-label">Ingredients</span>
      <div class="section-content"><p>${gf ? 'Synthetic sauce, soybeans.' : 'Synthetic sauce, wheat.'}</p></div>
    </div>
    <div class="info-section">
      <span class="section-label">Nutrition Facts</span>
      <div class="section-content"><p class="servings">About 6 Servings</p>
        <p class="serving-size">Serving Size 1 Tbsp (16g)</p><p class="calories">Calories 40</p></div>
    </div>
    <div class="info-section">
      <div class="nutrition-panel">
        ${row('Total Fat', '0g', '0%')}
        ${row('Sodium', gf ? '180mg' : '260mg', '8%')}
        ${row('Dietary Fiber', 'g', '%')}
        ${row('Total Carbohydrates', '8g', '3%')}
        ${row('Protein', '&lt;1g', '-')}
      </div>
    </div>
    ${certifications == null ? '' : '''
    <div class="info-section">
      <span class="section-label">Certifications</span>
      <div class="section-content"><p>$certifications</p></div>
    </div>
    '''}
  </div>
</div>
''';
}

void main() {
  test('only supports known package pages and rejects an unexpected identity', () async {
    final links = <Uri>[];
    PantryManufacturerImport.testFetch = (uri) async {
      links.add(uri);
      return label(gf: uri.toString() == glutenFree);
    };
    addTearDown(() => PantryManufacturerImport.testFetch = null);
    final original = await PantryManufacturerImport.load('$regular.');
    final gf = await PantryManufacturerImport.load(glutenFree);
    expect(links.map((uri) => uri.toString()), [regular, glutenFree]);
    expect(original.barcode, regularBarcode);
    expect(gf.barcode, glutenFreeBarcode);
    expect(gf.requiresBarcodeMatch, isTrue);
    expect(gf.fields[PantryLabelField.nutrition], contains('Sodium 180mg 8%'));
    expect(gf.fields[PantryLabelField.nutrition], isNot(contains('Dietary Fiber')));
    expect(gf.fields[PantryLabelField.ingredients], 'Synthetic sauce, soybeans.');
    expect(gf.fields[PantryLabelField.claims], isNull);
    expect(PantryManufacturerImport.knownKikkomanPageForBarcode(glutenFreeBarcode).toString(), glutenFree);
    expect(PantryManufacturerImport.supportedPage('https://kikkomanusa.com/products/unverified-item/'), isNull);
    expect(PantryManufacturerImport.supportedPage('$glutenFree?variant=other'), isNull);
    expect(() => PantryManufacturerImport.parseKikkoman(
      Uri.parse(glutenFree), label(gf: true).replaceFirst('13.2 FL OZ', '15 FL OZ'),
    ), throwsFormatException);
  });

  test('only imports an explicit certification for the matched SKU', () {
    final page = Uri.parse(glutenFree);
    final certified = label(
      gf: true, certifications: 'Synthetic certification, Certified Gluten-Free',
    );
    expect(PantryManufacturerImport.parseKikkoman(page, certified)
        .fields[PantryLabelField.claims], 'Certified Gluten-Free');
    final unrelated = '${label(gf: true)}<p>Certified Gluten-Free</p>';
    expect(PantryManufacturerImport.parseKikkoman(page, unrelated)
        .fields[PantryLabelField.claims], isNull);
    expect(PantryManufacturerImport.parseKikkoman(
      page, label(gf: true, certifications: 'Not certified Gluten-Free'),
    ).fields[PantryLabelField.claims], isNull);
    expect(PantryManufacturerImport.parseKikkoman(
      Uri.parse(regular), label(certifications: 'Certified Gluten-Free'),
    ).fields[PantryLabelField.claims], isNull);
  });

  testWidgets('reviewed certification is shown separately from package verification', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    PantryManufacturerImport.testFetch = (_) async =>
        label(gf: true, certifications: 'Certified Gluten-Free');
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryManufacturerImport.testFetch = null;
      db.close();
    });
    db.put(const PantryItem(
      name: 'Hoisin test item', quantity: 1, barcode: glutenFreeBarcode,
      manufacturerUrl: glutenFree,
    ));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final finder = find.text(text);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    final websiteClaim = find.byTooltip('Certified gluten-free · Verified website claim');
    expect(websiteClaim, findsNothing);
    await tap('Nutrition Facts');
    await tap('Import website label');
    expect(find.text('Certified Gluten-Free'), findsOneWidget);
    expect(db.load().single.manufacturerLabel, isEmpty);
    await tap('This website label matches my product and package');
    await tap('Save website label');
    final saved = db.load().single;
    expect(saved.manufacturerLabel[PantryLabelField.claims], 'Certified Gluten-Free');
    expect(saved.printedLabel, isEmpty);
    expect(saved.webReviewPending, isTrue);
    expect(websiteClaim, findsOneWidget);
    expect(find.text('No gluten-free claim recorded'), findsNothing);
    expect(find.text('Label says gluten-free'), findsNothing);
  });

  testWidgets('a regular page cannot be saved over a gluten-free barcode', (tester) async {
    PantryManufacturerImport.testFetch = (_) async => label();
    addTearDown(() => PantryManufacturerImport.testFetch = null);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: PantryManufacturerImportDialog(item: PantryItem(
        name: 'Hoisin test item', quantity: 1, barcode: glutenFreeBarcode,
        manufacturerUrl: regular,
      )),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('barcode does not match'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save website label'),
    ).onPressed, isNull);
  });

  testWidgets('barcode link suggestion requires a new confirmation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: PantryManufacturerDialog(
        product: PantryManufacturerSource.identity(
          name: 'Hoisin test item', brand: 'Kikkoman', barcode: glutenFreeBarcode,
        ),
        initialUrl: regular, initialMatchConfirmed: true,
      ),
    )));
    await tester.pumpAndSettle();
    final suggestion = find.text('Use Kikkoman page for this barcode');
    await tester.ensureVisible(suggestion);
    await tester.tap(suggestion);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, glutenFree);
    expect(tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Use product link'),
    ).onPressed, isNull);
  });
}
