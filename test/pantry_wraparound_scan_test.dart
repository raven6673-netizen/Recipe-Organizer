import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:recipe_organizer/pantry_wraparound_draft.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('joins several overlapping reads and keeps allergen warnings separate', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'INGREDIENTS: Tomatoes, sea salt, vegetable broth,',
      'sea salt, vegetable broth,\nmodified starch, garlic powder,',
      'modified starch, garlic powder, spices.\nMAY CONTAIN:\nMilk.',
    ]);
    expect(draft.ingredients.replaceAll('\n', ' '),
        'Tomatoes, sea salt, vegetable broth, modified starch, garlic powder, spices.');
    expect(draft.warnings, 'MAY CONTAIN:\nMilk.');
    expect(draft.startsAtHeading, isTrue);
    expect(draft.unmatchedPhotos, isEmpty);
  });

  test('unmatched text stays visible and a missing beginning is flagged', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Sea salt, starch',
      'starch, celery, spices.',
      'Nutrition Facts\nSodium 100mg 4%',
    ]);
    expect(draft.ingredients, 'Sea salt, starch\n\nstarch, celery, spices.');
    expect(draft.unmatchedPhotos, [2]);
    expect(draft.startsAtHeading, isFalse);
    expect(draft.ingredients, isNot(contains('Sodium')));
  });

  test('captures explicit warnings without promoting partial claims', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Ingredients: Rice, water.\nGluten free',
      'Contains: sesame.',
    ]);
    expect(draft.ingredients, 'Rice, water.');
    expect(draft.warnings, 'Contains: sesame.');
  });

  test('matches through case, missing commas and different line breaks', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'INGREDIENTS: Tomato puree, vegetable broth, sea salt',
      'VEGETABLE\nBROTH sea salt, black pepper.',
    ]);
    expect(draft.ingredients, 'Tomato puree, vegetable broth, sea salt, black pepper.');
    expect(draft.unmatchedPhotos, isEmpty);
  });

  test('merges matching horizontal slices row by row', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Ingredients: Tomato puree, vegetable broth,\nChickpea flour, roasted garlic,',
      'vegetable broth, sea salt,\nroasted garlic, black pepper.',
    ]);
    expect(draft.ingredients, 'Tomato puree, vegetable broth, sea salt,\n'
        'Chickpea flour, roasted garlic, black pepper.');
    expect(draft.unmatchedPhotos, isEmpty);
  });

  test('ignores a narrower reread but keeps a conflicting ingredient spelling', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Ingredients: Tomato puree, vegetable broth, red peppers, sea salt,',
      'vegetable broth, red peppers',
      'red peppers, pea salt, whey.',
    ]);
    expect(draft.ingredients, 'Tomato puree, vegetable broth, red peppers, sea salt,\n\n'
        'red peppers, pea salt, whey.');
    expect(draft.unmatchedPhotos, [3]);
  });

  test('does not invent a join when numbers or brackets disagree', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Ingredients: Water, vegetable broth (1.25%, milk)',
      'vegetable broth 125% milk, salt.',
    ]);
    expect(draft.unmatchedPhotos, [2]);
    expect(draft.ingredients, contains('1.25%, milk)'));
    expect(draft.ingredients, contains('125% milk'));
  });

  test('keeps percentage continuations and separates an inline printed warning', () {
    final draft = PantryWraparoundDraft.fromPhotos([
      'Ingredients: Tomatoes, water.\nContains less than 2% of salt. Contains: Milk.',
      'CONTAINS: MILK.',
    ]);
    expect(draft.ingredients, 'Tomatoes, water.\nContains less than 2% of salt.');
    expect(draft.warnings, 'Contains: Milk.');
  });

  testWidgets('pantry captures multiple photos, reviews, and saves draft text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 1050);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    final photos = <String?>[
      'Ingredients: Tomatoes, sea salt, vegetable broth,',
      null, // The user cancelled one camera attempt.
      'sea salt, vegetable broth, celery.\nContains: celery.',
    ];
    PantryLabelScanner.testCapture = () async => photos.removeAt(0);
    addTearDown(() {
      PantryStore.testDatabase = null;
      PantryLabelScanner.testCapture = null;
      db.close();
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    Future<void> tap(String label) async {
      final finder = find.text(label);
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    await tester.pumpAndSettle();
    await tap('Enter item manually');
    await tester.enterText(find.widgetWithText(TextFormField, 'Item name'), 'Test can');
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '1');
    await tap('Scan package label');
    await tap('Ingredients around a can (multiple photos)');
    await tap('Take first photo');
    await tap('Take next photo');
    expect(find.text('Photos read: 1 of 8'), findsOneWidget);
    await tap('Take next photo');
    await tap('Review combined ingredients');
    expect(find.text('Tomatoes, sea salt, vegetable broth, celery.'), findsOneWidget);
    final apply = find.widgetWithText(FilledButton, 'Use reviewed ingredients');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tap('I checked the full ingredient list and warnings against the can');
    await tap('Use reviewed ingredients');
    expect(db.load(), isEmpty);
    await tap('Save item');
    final item = db.load().single;
    expect(item.printedLabel[PantryLabelField.ingredients],
        'Tomatoes, sea salt, vegetable broth, celery.');
    expect(item.printedLabel[PantryLabelField.claims], 'Contains: celery.');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
