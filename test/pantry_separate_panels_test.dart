import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/dietary_watch.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

const ingredientsPanel = 'lNGREDIENTS; dill, chives,\nparsley, tarragon.\n'
    'FOR NUTRITION INFORMATION CONTACT THE DISTRIBUTOR.';
const claimsPanel = 'Example label\nGluten-\nFree\nDistributed by Example';

void main() {
  test('ingredients-only panels do not require Nutrition Facts', () {
    final fields = PantryPrintedLabel.suggest(
      PantryPackagePanel.ingredientsOnly, ingredientsPanel,
    );
    expect(fields, {
      PantryLabelField.ingredients: 'dill, chives,\nparsley, tarragon.',
    });
    expect(PantryPrintedLabel.suggest(
      PantryPackagePanel.ingredientsOnly, 'XoREDIENTS: dill, chives',
    )[PantryLabelField.ingredients], 'dill, chives');
    expect(PantryPrintedLabel.suggest(
      PantryPackagePanel.ingredientsOnly, 'Random lines without a heading.',
    ), isEmpty);
  });

  test('standalone wrapped claims work without qualifying unrelated text', () {
    String read(String value) => PantryPrintedLabel.suggest(
      PantryPackagePanel.claimsOnly, value,
    )[PantryLabelField.claims] ?? '';
    final exact = read(claimsPanel);
    expect(exact, 'Gluten Free');
    expect(DietaryCheck.fromLabel(DietaryWatch.gluten, claims: exact).status,
        DietaryStatus.printedFree);
    for (final text in [
      'Printed on pack\nNot\nGluten\nFree',
      'Printed on pack\nMay contain\nGluten\nFree',
      'Made in a\nGluten\nFree\nFacility',
    ]) {
      expect(DietaryCheck.fromLabel(DietaryWatch.gluten, claims: read(text)).status,
          isNot(DietaryStatus.printedFree));
    }
    final conflict = PantryPrintedLabel.mergeClaims('May contain wheat.', exact)!;
    expect(DietaryCheck.fromLabel(DietaryWatch.gluten, claims: conflict).status,
        DietaryStatus.conflict);
  });

  testWidgets('reads separate label photos and saves both reviewed fields', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(550, 930);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    final scans = [ingredientsPanel, claimsPanel].iterator;
    PantryLabelScanner.testCapture = () async =>
        scans.moveNext() ? scans.current : null;
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryLabelScanner.testCapture = null;
      db.close();
    });
    db.put(const PantryItem(
      name: 'Test herb blend',
      quantity: 1,
      printedLabel: {PantryLabelField.claims: 'May contain milk.'},
    ));
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: Pantry())),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Test herb blend');
    await tap('Use package photo');
    expect(find.text('Ingredients around a can (multiple photos)'), findsNothing);
    await tap('Ingredients only');
    await tap('Use reviewed label text');
    await tap('Scan package label');
    await tap('Claims and warnings');
    await tap('Use reviewed label text');
    expect(db.load().single.printedLabel[PantryLabelField.ingredients], isNull);
    await tap('Save item');
    final saved = db.load().single.printedLabel;
    expect(saved[PantryLabelField.ingredients], 'dill, chives,\nparsley, tarragon.');
    expect(saved[PantryLabelField.claims], 'May contain milk.\n\nGluten Free');
    expect(find.text('Label says gluten-free'), findsOneWidget);
    expect(find.text('Dairy / milk: warning flagged'), findsOneWidget);
    await tap('Nutrition Facts');
    expect(find.text('Ingredients as printed'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
