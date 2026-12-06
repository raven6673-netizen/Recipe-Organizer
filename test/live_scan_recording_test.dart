import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_nutrition_reader.dart';
import 'package:recipe_organizer/live_text_engine.dart';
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
    expect(text, isNot(contains('Saturated Fat 4%')), reason: 'that percent is the Total Fat row');
    expect(text, isNot(contains('Total Sugars 3%')), reason: 'Total Sugars has no % Daily Value');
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
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
      onPressed: () async => result = await PantryLabelScanner.capture(context: context, alignNutrition: true),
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

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PantryPanelReview(
      panel: PantryPackagePanel.nutrition, recognized: result!.text,
      alignedNutrition: result!.alignedNutrition, votedNutrition: result!.votedNutrition,
    ))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Total Carbohydrate 15g 5%'), findsOneWidget);
  });
}
