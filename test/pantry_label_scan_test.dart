import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry_label_scan.dart';

void main() {
  test('net weight keeps both amounts exactly as printed and skips nutrition', () {
    final options = PantryLabelOptions.fromText(
      'EXAMPLE MILL\nPasta spirals\nServing size 56 g\nNET WT 12 OZ (340 g)',
    );
    expect(options.textLines, containsAll(['EXAMPLE MILL', 'Pasta spirals']));
    expect(options.sizes, ['12 OZ (340 g)']);
    expect(options.printedSize, '12 OZ (340 g)');
    expect(PantryLabelOptions.fromText('NET WT\n12 OZ\n(340 g)').printedSize,
        '12 OZ (340 g)');
  });

  test('ambiguous sizes are offered without a default', () {
    final options = PantryLabelOptions.fromText('100 g\n200 g\nCalories 100');
    expect(options.sizes, ['100 g', '200 g']);
    expect(options.printedSize, isNull);
    expect(PantryLabelOptions.fromText('NET WEIGHT\n1.5 L').printedSize, '1.5 L');
  });

  testWidgets('review needs explicit approval and can keep the other fields', (tester) async {
    PantryLabelDetails? chosen;
    final options = PantryLabelOptions.fromText('Example Mill\nPasta\nNET WT 12 OZ (340 g)');
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return TextButton(
        onPressed: () async {
          chosen = await showDialog<PantryLabelDetails>(
            context: context, builder: (_) => PantryLabelReview(options: options),
          );
        },
        child: const Text('Open review'),
      );
    })));
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    await tester.tap(find.text('Use selected details'));
    await tester.pumpAndSettle();
    expect(chosen?.size, '12 OZ (340 g)');
    expect(chosen?.name, isNull);
    expect(chosen?.brand, isNull);
  });
}
