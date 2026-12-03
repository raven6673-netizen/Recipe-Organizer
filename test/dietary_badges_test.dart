import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/dietary_symbols.dart';
import 'package:recipe_organizer/dietary_watch.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('badges convey status in ${brightness.name} mode', (
      tester,
    ) async {
      final colors = ColorScheme.fromSeed(
        seedColor: Colors.blue,
        brightness: brightness,
      );
      final checks = [
        DietaryCheck.fromLabel(DietaryWatch.gluten, ingredients: 'wheat'),
        DietaryCheck.fromLabel(DietaryWatch.dairy, claims: 'Dairy free'),
        DietaryCheck.fromLabel(DietaryWatch.egg, claims: 'May contain egg'),
        DietaryCheck.fromLabel(DietaryWatch.soy, claims: 'Soy free; contains soy'),
        DietaryCheck.fromRecipe(DietaryWatch.peanuts, ['salt']),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: colors),
          home: Scaffold(body: DietaryBadges(checks: checks)),
        ),
      );
      Text textOf(DietaryCheck check) => tester.widget<Text>(
        find.text(check.message),
      );
      BoxDecoration decorationOf(DietaryCheck check) =>
          tester.widget<DecoratedBox>(find.ancestor(
            of: find.text(check.message),
            matching: find.byType(DecoratedBox),
          ).first).decoration as BoxDecoration;

      for (final check in [checks[0], checks[3]]) {
        expect(textOf(check).style?.color, colors.onErrorContainer);
        expect(decorationOf(check).color, colors.errorContainer);
        expect((decorationOf(check).border! as Border).top.color, colors.error);
      }
      final freeInk = brightness == Brightness.dark
          ? const Color(0xFFA7EDB9)
          : const Color(0xFF1E6237);
      final freeFill = brightness == Brightness.dark
          ? const Color(0xFF123A24)
          : const Color(0xFFDEF5E3);
      expect(textOf(checks[1]).style?.color, freeInk);
      expect(decorationOf(checks[1]).color, freeFill);
      for (final check in [checks[2], checks[4]]) {
        expect(textOf(check).style?.color, isNull);
        expect(decorationOf(check).color, isNull);
        expect((decorationOf(check).border! as Border).top.color,
            colors.outlineVariant);
      }
    });
  }
}
