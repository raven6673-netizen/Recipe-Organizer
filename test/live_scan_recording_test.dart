import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_nutrition_reader.dart';
import 'package:recipe_organizer/live_text_engine.dart';
import 'package:recipe_organizer/pantry_label_report.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';

import 'live_text_scan_page_test.dart' show FakeLiveCamera;

/// A real scan of a soup can's nutrition and ingredient panel, recorded on
/// a phone (87 frames from the live camera), replayed through the readers.
List<LiveFrame> soupCan([String name = 'live_scan_soup_can']) => [
      for (final line in const LineSplitter()
          .convert(utf8.decode(gzip.decode(File('test/fixtures/$name.jsonl.gz').readAsBytesSync()))))
        LiveFrame.fromJson(jsonDecode(line) as Map<String, Object?>),
    ];

void main() {
  test('reads the two-column nutrition table on a curved can by voting on values', () {
    final reader = LiveNutritionReader();
    for (final frame in soupCan()) {
      reader.add(frame);
    }
    final text = reader.text;
    // printOnFailure keeps the full reading visible when a check fails.
    printOnFailure(text);
    expect(text, startsWith('Nutrition Facts\n'));
    expect(text, contains('Calories 110'));
    expect(text, contains('Cholesterol 15mg 6%'));
    expect(text, contains('Sodium 690mg 30%'));
    expect(text, contains('Total Carbohydrate 15g 5%'));
    // Never the per-can column.
    expect(text, isNot(contains('1460mg')));
    expect(text, isNot(contains('31g')));
    // Iron's 0.4mg is never given to Calcium: labels print it in whole mg.
    expect(text, isNot(contains('Calcium 0.4mg')));
  });

  test('a second scan of the same can agrees, with no impossible amounts', () {
    final reader = LiveNutritionReader();
    for (final frame in soupCan('live_scan_soup_can_2')) {
      reader.add(frame);
    }
    final text = reader.text;
    printOnFailure(text);
    expect(text, contains('Calories 110'));
    expect(text, contains('Cholesterol 15mg 6%'));
    expect(text, contains('Sodium 690mg 30%'));
    // "3g" is too small to read on this can; its percent still shows.
    expect(text, contains('Total Fat 4%'));
    expect(text, contains('Total Carbohydrate'));
    expect(text, isNot(contains('67635mg')), reason: '"6%35mg" misread once');
    // Both fat rows print 4% on this can (3g and about 0.74g): neighbouring
    // rows can share a value.
    expect(text, contains('Saturated Fat 4%'));
    expect(text, isNot(contains('Total Sugars 3%')), reason: 'Total Sugars has no % Daily Value');
  });

  test("a third scan: misreads and other rows' values are kept out", () {
    final reader = LiveNutritionReader();
    for (final frame in soupCan('live_scan_soup_can_3')) {
      reader.add(frame);
    }
    final text = reader.text;
    printOnFailure(text);
    expect(text, contains('Calories 110'));
    expect(text, contains('Total Fat 4%'));
    expect(text, contains('Cholesterol 15mg 6%'));
    expect(text, contains('Sodium 690mg 30%'));
    expect(text, contains('Total Carbohydrate 5%'));
    expect(text, isNot(contains('47%')), reason: 'a rare misread of 4%');
    expect(text, isNot(contains('Dietary Fiber 15g')), reason: 'that is the carbohydrate amount');
    expect(text, isNot(contains('04mg')));
  });

  test('every recorded scan of the can agrees on the rows it reads clearly', () {
    for (final name in ['live_scan_soup_can', 'live_scan_soup_can_2', 'live_scan_soup_can_3', 'live_scan_soup_can_4']) {
      final reader = LiveNutritionReader();
      for (final frame in soupCan(name)) {
        reader.add(frame);
      }
      final text = reader.text;
      printOnFailure('$name\n$text');
      for (final row in ['Calories 110', 'Total Fat', 'Cholesterol 15mg 6%', 'Sodium 690mg 30%']) {
        expect(text, contains(row), reason: name);
      }
    }
  });

  test('amounts are checked against their unit and percent', () {
    final reader = LiveNutritionReader();
    LiveLine at(String text, double left, double top) => LiveLine(text, LiveBox(left, top, left + 0.2, top + 0.02));
    for (var i = 0; i < 3; i++) {
      reader.add(LiveFrame([
        at('Sodium', 0.1, 0.30),
        at('690mg 30%', 0.5, 0.30),
        at('Total Carbohydrate', 0.1, 0.34),
        at('690mg 5%', 0.5, 0.34),
        at('Dietary Fiber', 0.1, 0.38),
        at('15g 3%', 0.5, 0.38),
      ]));
    }
    expect(reader.text, 'Nutrition Facts\nSodium 690mg 30%\nTotal Carbohydrate 5%\nDietary Fiber 3%');
  });

  test('keeps the ingredient list in order on the same scan', () {
    final reader = LivePageReader();
    for (final frame in soupCan()) {
      reader.add(frame);
    }
    final text = reader.text;
    printOnFailure(text);
    expect(text, contains('Potassium Chloride, Chicken Fat,'));
    expect(text, contains('Lecithin, Beta Carotene (color).'));
    expect(text.indexOf('Chicken Broth'), lessThan(text.indexOf('Beta Carotene')));
  });

  test('misread nutrient names are still recognized', () {
    expect(LiveNutritionReader.nutrientOf('Tdtal Fat'), 'total fat');
    expect(LiveNutritionReader.nutrientOf('Dholesterol 6% 35mg 12%'), 'cholesterol');
    expect(LiveNutritionReader.nutrientOf('Total Carbobydrate'), 'total carbohydrate');
    expect(LiveNutritionReader.nutrientOf('Potassium Chloride, Chicken Fat,'), 'potassium');
    expect(LiveNutritionReader.nutrientOf('Chicken Broth'), isNull);
  });

  testWidgets('the recorded scan fills the nutrition review from the voted table', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final camera = FakeLiveCamera();
    PantryLabelScanner.testLiveCamera = (_) => camera;
    addTearDown(() => PantryLabelScanner.testLiveCamera = null);
    final frames = soupCan();
    PantryLabelCapture? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () async =>
                      result = await PantryLabelScanner.capture(context: context, alignNutrition: true),
                  child: const Text('Scan'),
                ))));
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    for (final frame in frames) {
      camera.emit!(frame);
    }
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('use-live-text')));
    await tester.pumpAndSettle();
    expect(result!.votedNutrition, contains('Sodium 690mg 30%'));
    expect(result!.text, contains('Potassium Chloride, Chicken Fat,'));

    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PantryPanelReview(
      panel: PantryPackagePanel.nutrition,
      recognized: result!.text,
      alignedNutrition: result!.alignedNutrition,
      votedNutrition: result!.votedNutrition,
    ))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Total Carbohydrate 15g 5%'), findsOneWidget);
  });

  for (final name in ['live_sweep_soup_can', 'live_sweep_soup_can_2', 'live_sweep_soup_can_3']) {
    test('a sweep around the can ($name) reads the ingredient column in order, allergens included', () {
      final page = LivePageReader();
      for (final frame in soupCan(name)) {
        page.add(frame);
      }
      final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
      printOnFailure(column);
      var at = -1;
      for (final part in [
        'Ingredients: Chicken Broth',
        'Carrots, Celery',
        'Modified Food Starch',
        'Oil, Salt, Sugar',
        'Potassium Chloride',
        'Yeast Extract',
        'Isolate, Whey Powder',
        'Onion Powder',
        'Buttermilk',
        'Lecithin, Beta Carotene',
        'CONTAINS EGG',
        'WHEAT'
      ]) {
        final next = column.indexOf(part);
        expect(next, greaterThan(at), reason: '"$part" missing or out of order');
        at = next;
      }
      // Each printed row once: no second, rougher read of the same row.
      for (final row in ['Carrots, Celery', 'Food Starch', 'Sugar, Maltodextrin', 'Dried']) {
        expect(row.allMatches(column).length, 1, reason: '"$row" read twice');
      }
      // Nutrition rows beside the column, panel bleed and the distributor's
      // address stay out.
      for (final outside in ['Calories', 'Total Fat', 'Serving size', 'SOURCES', 'MILLS']) {
        expect(column, isNot(contains(outside)));
      }
    });
  }

  test('a sweep with the phone moving and a misread heading still finds the column, one line per row', () {
    final page = LivePageReader();
    final watch = LiveColumnWatch();
    var stopped = false;
    for (final frame in soupCan('live_sweep_soup_can_4')) {
      page.add(frame);
      stopped |= watch.add(page.columnOf(LivePageReader.ingredientsHeading));
    }
    // The heading was read as "Ingredlents:".
    final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
    printOnFailure(column);
    var at = -1;
    for (final part in [
      'Ingredlents: Chlcken Broth',
      'Carrots, Celery',
      'Chicken Meat, Egg Noodle',
      'Modified Food Starch',
      'Oil, Salt, Sugar, Maltodextrin',
      'Isolate, Whey Powder',
      'Onion Powder',
      'Buttermilk',
      'Lecithin',
      'CONTAINS EGG, MILK, SOY AND'
    ]) {
      final next = column.indexOf(part);
      expect(next, greaterThan(at), reason: '"$part" missing or out of order');
      at = next;
    }
    // Pieces of rows read in full elsewhere are left out.
    for (final piece in ['ylents', 'Oil, S\n', 'Onion F\n', 'Bterm', 'Nen let', 'Cono']) {
      expect(column, isNot(contains(piece)));
    }
    // Some rows were never read whole while the phone moved, so the scan
    // does not finish by itself; the person stops and checks it.
    expect(stopped, isFalse);
  });

  test('a steady sweep with a misread heading gives one clean line per row the review accepts', () {
    final page = LivePageReader();
    for (final frame in soupCan('live_sweep_soup_can_5')) {
      page.add(frame);
    }
    final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
    printOnFailure(column);
    var at = -1;
    for (final part in [
      'Chlcken Broth',
      'Carrots, Celery, Cooked White',
      'Chicken Meat, Egg Noodle',
      'Modified Food Starch',
      'less than 2%',
      'Oil, Salt',
      'Potassium Chloride',
      'Yeast Extract',
      'Concentrate, Natural Flavor',
      'Isolate, Whey Powder',
      'Onion Powder',
      'Buttermilk',
      'Lecithin',
      'CONTAINS EGG, MILK, SOY AND',
      'WHEAT INGREDIENTS.'
    ]) {
      final next = column.indexOf(part);
      expect(next, greaterThan(at), reason: '"$part" missing or out of order');
      at = next;
    }
    // Second, rougher reads logged a row away are left out.
    for (final stray in ['Carots, Celery', 'MoGified', 'bae lnt']) {
      expect(column, isNot(contains(stray)));
    }
    // The sweep writes the heading out properly, so the review sees it.
    final written = column.replaceFirst(LivePageReader.ingredientsHeading, 'Ingredients');
    expect(written, startsWith('Ingredients: Chlcken Broth'));
    expect(PantryPrintedLabel.ingredientsPhoto(written).hasHeading, isTrue);
  });

  test('reads the Creamy Chicken & Homestyle Noodles can as printed', () {
    // Checked against a photo of the label: every row the reader gives is
    // right, including rows that share a value with the row above.
    final reader = LiveNutritionReader();
    for (final frame in soupCan('live_scan_soup_can_homestyle')) {
      reader.add(frame);
    }
    final text = reader.text;
    printOnFailure(text);
    for (final row in [
      'Calories 120', 'Total Fat 4.5g 5%', 'Saturated Fat 5%', 'Cholesterol 20mg 7%', 'Sodium 670mg 29%',
      'Total Carbohydrate 16g 6%', 'Dietary Fiber 3%', 'Total Sugars 2g', 'Vitamin D 0%', 'Calcium 0%',
      'Potassium 360mg 8%',
    ]) {
      expect(text.split('\n'), contains(row));
    }
    // Never the per-can column (260, 9g 12%, 1430mg 62%, 770mg 15%).
    for (final perCan in ['260', '12%', '1430mg', '62%', '770mg']) {
      expect(text, isNot(contains(perCan)));
    }
  });

  test('a long pan across the Homestyle Noodles ingredients keeps one list', () {
    // The can was panned from one side of the picture to the other and
    // back: every row is read once, in order, under the clean heading.
    final page = LivePageReader();
    final watch = LiveColumnWatch();
    var stopped = false;
    for (final frame in soupCan('live_scan_soup_can_homestyle_ingredients')) {
      page.add(frame);
      stopped = stopped || watch.add(page.columnOf(LivePageReader.ingredientsHeading));
    }
    final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
    printOnFailure(column);
    final rows = column.split('\n');
    expect(rows.first, 'Ingredients: Chicken Broth, Carrots,');
    expect(rows.last, 'WHEAT INGREDIENTS.');
    for (final start in ['Cooked White', 'Noodle (semolina', 'Contains less than 2%', 'Salt, Water', 'Sugar, Cream',
        'Chloride, Soy', 'Extract, Natural', 'Onion Powder', 'Concentrate, Soy', 'Roasted Garlic', 'Parsley']) {
      expect(rows.where((row) => row.startsWith(start)), hasLength(1), reason: start);
    }
    // In label order.
    expect(column.indexOf('Modified Food Starch.'), lessThan(column.indexOf('Contains less than 2%')));
    expect(column, isNot(contains('Seriny')), reason: '"Serving size" from the next panel');
    expect(stopped, isFalse, reason: 'never stops partway through the pan');
    final statements = PantryLabelReport.statementLines(page.lines, skip: column);
    expect(statements, hasLength(1));
    expect(statements.single, startsWith('CAUTION: EOGES ARE SHARP WHEN OPENED'));
    expect(statements.single, isNot(contains('DISTRIBUTED')));
  });

  test('a close-up rescan of the Homestyle Noodles ingredients reads each row once', () {
    // Held close, so rows came in at several heights and some were cut off
    // at the edge of the picture; the address sits under the list.
    final page = LivePageReader();
    final watch = LiveColumnWatch();
    var stoppedAt = -1;
    final frames = soupCan('live_scan_soup_can_homestyle_ingredients_2');
    for (final (index, frame) in frames.indexed) {
      page.add(frame);
      if (stoppedAt < 0 && watch.add(page.columnOf(LivePageReader.ingredientsHeading))) stoppedAt = index;
    }
    final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
    printOnFailure(column);
    final rows = column.split('\n');
    expect(rows.first, 'Ingredients: Chicken Broth, Carrots,');
    expect(rows.last, 'WHEAT INGREDIENTS.');
    var at = -1;
    for (final start in ['Noodle (semolina', 'white"), Celery', 'Contains less than 2%', 'Salt, Water',
        'Sugar, Cream', 'Chloride, Soy', 'Extract, Natural', 'Onion Powder', 'Concentrate, Soy',
        'Roasted Garlic', 'Parsley', 'Butter, Guar', 'CONTAINS EGG']) {
      final matching = [for (final (index, row) in rows.indexed) if (row.startsWith(start)) index];
      expect(matching, hasLength(1), reason: start);
      expect(matching.single, greaterThan(at), reason: '$start out of order');
      at = matching.single;
    }
    for (final other in ['DISTRIBUTED', 'MINNEAPOLIS', 'NOT USE', 'Celery, Modified Fo\n']) {
      expect(column, isNot(contains(other)));
    }
    // It may stop by itself only once the allergen sentence has been read.
    if (stoppedAt >= 0) {
      final early = LivePageReader();
      for (final frame in frames.take(stoppedAt + 1)) {
        early.add(frame);
      }
      expect(early.columnFrom(LivePageReader.ingredientsHeading), endsWith('WHEAT INGREDIENTS.'));
    }
    final statements = PantryLabelReport.statementLines(page.lines, skip: column);
    expect(statements.where((line) => line.startsWith('CAUTION')), hasLength(1));
  });

  test('a third Homestyle Noodles scan, held further back, reads every row whole', () {
    final page = LivePageReader();
    for (final frame in soupCan('live_scan_soup_can_homestyle_ingredients_3')) {
      page.add(frame);
    }
    final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
    printOnFailure(column);
    expect(column.split('\n'), [
      'Ingredients: Chicken Broth, Carrots,',
      'Cooked White Chicken Meat, Egg',
      'Noodle (semolina wheat, egg egg',
      'white"), Celery, Modified Food Starch.',
      'Contains less than 2% of: Soybean Oil,',
      'Salt, Water, Maltodextrin, Chicken Fat,',
      'Sugar, Cream, Flavoring, Potassium',
      'Chloride, Soy Protein Concentrate, Yeast',
      'Extract, Natural Flavor, Whey Powder,',
      'Onion Powder, Whey Protein',
      'Concentrate, Soy Protein Isolate,',
      'Roasted Garlic Sodium Phosphate,',
      'Parsley, Spice, Chickent, Buttermilk',
      'Butter, Guar Gum, Beta Carotene (cOl0',
      'CONTAINS EGG, MILK, SOY AND',
      'WHEAT INGREDIENTS',
    ]);
  });

  test('"Contains less than 2% of" is not the allergen statement, however it is cut', () {
    final report = PantryLabelReport.of(
        ingredients: 'Starch. Contains less than 2% of: Soybean Oil, Whey, Buttermilk (color) CONTAINS EGG, WHEAT INGREDIENTS');
    expect([for (final allergen in report.allergens) if (allergen.stated) allergen.name], ['Egg', 'Wheat']);
  });
}
