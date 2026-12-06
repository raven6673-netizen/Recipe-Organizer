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

  test('explicit package layout works without promoting snippets', () {
    DietaryStatus read(String text) => DietaryCheck.fromLabel(
      DietaryWatch.gluten, claims: PantryPrintedLabel.frontClaims(text),
    ).status;
    for (final text in [
      'KIKKOMAN® GLUTEN-FREE HOISIN SAUCE',
      'Gluten-\nFree Hoisin\nSauce',
      'CERTIFIED\nGLUTEN\nFREE ®\nGFCO.ORG',
      'Certified Gluten Free GFCO.ORG',
    ]) {
      expect(read(text), DietaryStatus.printedFree, reason: text);
    }
    for (final text in [
      'GFCO.ORG',
      'CERTIFIE\nGLUTEN\nFRE',
      'Use with gluten-free hoisin sauce.',
      'INGREDIENTS: Gluten-free hoisin sauce',
      'Not\nCertified Gluten Free GFCO.ORG',
      'Made in a\nGluten-Free Hoisin Sauce\nFacility',
    ]) {
      expect(read(text), isNot(DietaryStatus.printedFree), reason: text);
    }
    expect(read('Certified Gluten Free GFCO.ORG\nMay contain wheat.'),
        DietaryStatus.conflict);
  });

  for (final example in [
    (panel: 'Front of package', text: 'Gluten-Free Hoisin Sauce',
      claim: 'Gluten-Free', manual: false),
    (panel: 'Claims and warnings', text: 'CERTIFIED\nGLUTEN\nFREE ®\nGFCO.ORG',
      claim: 'Certified Gluten-Free', manual: false),
    (panel: 'Front of package', text: '', claim: 'Gluten-Free', manual: true),
  ]) {
    testWidgets('saves only reviewed physical claims: ${example.panel} ${example.manual}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(560, 1050);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final db = PantryDatabase(sqlite3.openInMemory());
      PantryStore.testDatabase = db;
      PantryLabelScanner.testCapture = () async => example.text;
      addTearDown(() {
        PantryStore.testDatabase = null;
        PantryLabelScanner.testCapture = null;
        db.close();
      });
      db.put(const PantryItem(name: 'Example sauce', quantity: 1));
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: Pantry())),
      ));
      await tester.pumpAndSettle();

      Future<void> tap(String text) async {
        final control = find.text(text);
        await tester.ensureVisible(control);
        await tester.tap(control);
        await tester.pumpAndSettle();
      }

      await tap('Example sauce');
      await tap('Use package photo');
      await tap(example.panel);
      if (example.panel == 'Front of package') {
        final useDetails = find.widgetWithText(FilledButton, 'Use selected details');
        expect(tester.widget<FilledButton>(useDetails).onPressed, isNull);
        await tap('Keep printed claim text');
        final claimField = find.widgetWithText(TextField, 'Printed claim text');
        if (example.manual) {
          expect(tester.widget<FilledButton>(useDetails).onPressed, isNull);
          await tester.enterText(claimField, example.claim);
          await tester.pumpAndSettle();
        } else {
          expect(tester.widget<TextField>(claimField).controller?.text,
              example.claim);
        }
        await tap('Use selected details');
      } else {
        expect(find.widgetWithText(TextField, example.claim), findsOneWidget);
        // The label report lists it as a claim too.
        expect(find.descendant(of: find.byKey(const ValueKey('label-report')), matching: find.text(example.claim)),
            findsOneWidget);
        await tap('Use reviewed label text');
      }
      expect(db.load().single.printedLabel, isEmpty);
      await tap('Save item');
      expect(db.load().single.printedLabel[PantryLabelField.claims], example.claim);
      expect(find.byTooltip('Gluten-free claim · Package'), findsOneWidget);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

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
    expect(find.text('Turn the can to read the ingredients'), findsNothing);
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
    expect(find.byTooltip('Gluten-free claim · Package'), findsOneWidget);
    expect(find.byTooltip('Dairy / milk: warning flagged · Package'), findsOneWidget);
    await tap('Nutrition Facts');
    expect(find.text('Ingredients as printed'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
