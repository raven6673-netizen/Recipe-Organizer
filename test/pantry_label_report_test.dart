import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/live_text_engine.dart';
import 'package:recipe_organizer/pantry_catalog.dart';
import 'package:recipe_organizer/pantry_label_report.dart';
import 'package:recipe_organizer/pantry_label_report_view.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';

LiveResultLine row(String text, double left, double top, {bool settled = true}) =>
    (text: text, box: LiveBox(left, top, left + 0.4, top + 0.03), settled: settled, block: null);

void main() {
  group('label report', () {
    test('names stated allergens and the words that name them', () {
      final report = PantryLabelReport.of(
        ingredients: 'Chicken Stock, Enriched Egg Noodles (Semolina, Wheat Flour, Egg), Cream, Whey, '
            'Soy Protein Isolate. Contains less than 2% of: Salt, Butter.',
        statements: 'CONTAINS: EGG, MILK, SOY AND WHEAT INGREDIENTS.',
      );
      expect([for (final a in report.allergens) a.name], ['Milk', 'Egg', 'Wheat', 'Soy']);
      expect(report.allergens.every((a) => a.stated), isTrue);
      final milk = report.allergens.first;
      expect(milk.evidence, containsAll(['Cream', 'Whey']));
    });

    test('"contains less than 2%" is not an allergen statement', () {
      final report = PantryLabelReport.of(ingredients: 'Tomatoes, Water. Contains less than 2% of: Salt, Citric Acid.');
      expect(report.allergens, isEmpty);
      expect(report.isEmpty, isTrue);
    });

    test('sorts cross-contact, warnings and claims; claims only from statements', () {
      final report = PantryLabelReport.of(
        ingredients: 'Oats, Natural Flavor, Organic Cane Sugar.',
        statements: 'Made in a facility that also processes peanuts. Caution: edges are sharp when opened. '
            'Gluten free. No artificial colors.',
      );
      expect(report.mayContain, ['Made in a facility that also processes peanuts.']);
      expect(report.warnings, ['Caution: edges are sharp when opened.']);
      expect(report.claims, ['Gluten free.', 'No artificial colors.']);
      // A cross-contact statement is not a stated allergen.
      expect(report.allergens.where((a) => a.name == 'Peanuts'), isEmpty);
    });

    test('a statement runs on to the line below it until the sentence ends', () {
      final lines = [
        row('INGREDIENTS: WATER, SALT.', 0.05, 0.10),
        row('CAUTION: EDGES ARE', 0.55, 0.20),
        row('SHARP WHEN OPENED.', 0.55, 0.235),
        row('Distributed by Example Co.', 0.55, 0.40),
        row('KEEP REFRIGERATED', 0.05, 0.60, settled: false),
      ];
      expect(PantryLabelReport.statementLines(lines, skip: 'INGREDIENTS: WATER, SALT.'),
          ['CAUTION: EDGES ARE SHARP WHEN OPENED.']);
    });

    test('reads the soup can sweep', () {
      final frames = [
        for (final line in const LineSplitter().convert(utf8.decode(
            gzip.decode(File('test/fixtures/live_sweep_soup_can_3.jsonl.gz').readAsBytesSync()))))
          LiveFrame.fromJson(jsonDecode(line) as Map<String, dynamic>),
      ];
      final page = LivePageReader();
      for (final frame in frames) {
        page.add(frame);
      }
      final column = page.columnFrom(LivePageReader.ingredientsHeading)!;
      final statements = PantryLabelReport.statementLines(page.lines, skip: column);
      final parsed = PantryPrintedLabel.ingredientsPhoto('$column\n${statements.join('\n')}');
      final report = PantryLabelReport.of(
          ingredients: parsed.ingredients, statements: [parsed.warnings, ...statements].join('\n'));
      expect([for (final a in report.allergens) a.name], ['Milk', 'Egg', 'Wheat', 'Soy']);
      expect(report.allergens.firstWhere((a) => a.name == 'Milk').evidence, contains('Cream'));
    });

    testWidgets('the panel updates as the text is edited', (tester) async {
      final ingredients = TextEditingController(text: 'Water, Salt.');
      final claims = TextEditingController();
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: PantryLabelReportView.of({PantryLabelField.ingredients: ingredients, PantryLabelField.claims: claims}),
      ))));
      expect(find.text('No allergens, warnings or claims found in this text.'), findsOneWidget);
      ingredients.text = 'Water, Peanuts, Salt.';
      claims.text = 'Keep refrigerated.';
      await tester.pump();
      expect(find.text('Peanuts'), findsOneWidget);
      expect(find.text('Listed as Peanuts'), findsOneWidget);
      expect(find.text('Keep refrigerated.'), findsOneWidget);
      expect(find.text('Read from the scan. Check the package before relying on it.'), findsOneWidget);
    });
  });

  group('package size', () {
    test('a lookup size with no unit, or the serving size, is dropped', () {
      expect(packageSizeOrEmpty('170'), '');
      expect(packageSizeOrEmpty('15 ml', serving: '1 Tbsp (15 ml)'), '');
      expect(packageSizeOrEmpty('1.2 g', serving: '1/4 tsp (1.2 g)'), '');
      expect(packageSizeOrEmpty('28 g', serving: '1/3 cup (28g)'), '');
      // The whole can entered as one serving: the size is real.
      expect(packageSizeOrEmpty('524g', serving: '1 portion (524 g)'), '524g');
      expect(packageSizeOrEmpty('1 oz', serving: '1 oz'), '1 oz');
      expect(packageSizeOrEmpty('500 ml', serving: '1 Tbsp (15 ml)'), '500 ml');
      expect(packageSizeOrEmpty('12 oz (340 g)', serving: '28 g'), '12 oz (340 g)');
      expect(packageSizeOrEmpty('6 ct'), '6 ct');
    });

    test('a lookup keeps a real size and drops a serving size', () {
      Map<String, dynamic> response(String quantity) => {
            'status': 1,
            'code': '0036000291452',
            'product': {'product_name': 'Olive Oil', 'quantity': quantity, 'serving_size': '1 Tbsp (15 ml)'},
          };
      expect(PantryCatalog.parseResponse(response('15 ml'), '036000291452')?.packageSize, '');
      expect(PantryCatalog.parseResponse(response('750 ml'), '036000291452')?.packageSize, '750 ml');
    });

    test('compound net weights are read whole', () {
      expect(PantryLabelOptions.fromText('NET WT 18.5 OZ (1 LB 2.5 OZ) 524g').printedSize,
          '18.5 OZ (1 LB 2.5 OZ) 524g');
      expect(PantryLabelOptions.fromText('NET WT 16 OZ (1 LB) 454g').printedSize, '16 OZ (1 LB) 454g');
    });
  });
}
