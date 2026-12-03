import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_pdf_reading_order.dart';

RecipeOcrWord word(String text, double x, double y, [double width = 30]) =>
    RecipeOcrWord(text, Rect.fromLTWH(x, y, width, 10));

void main() {
  test('separates side-by-side section text, preserving quantities and step order', () {
    final words = [
      word('Test', 20, 10), word('Bread', 52, 10),
      word('3 steps', 220, 25, 40),
      word('Ingredients', 20, 40, 65), word('Steps', 220, 40),
      word('½ cup', 20, 60, 34), word('flour', 80, 61),
      word('1', 220, 59, 7), word('Mix', 243, 59),
      word('sifted', 80, 73), word('Combine gently.', 245, 73, 85),
      word('1 tsp', 20, 87), word('oil', 80, 88),
      word('2', 220, 87, 7), word('Bake', 243, 87),
      word('Bake at 350°F.', 245, 102, 80),
      word('Tips', 30, 125), word('Let cool.', 30, 143, 50),
    ];
    final ordered = RecipePdfReadingOrder.arrange(
      'Test Bread\nIngredients Steps\n½ cup flour 1 Mix', words.reversed);
    final draft = RecipeTextDraft.parse(ordered);
    expect(ordered, startsWith('Test Bread\n3 steps\nIngredients\n'));
    expect(ordered, endsWith('\nTips\nLet cool.'));
    expect(draft.ingredients, ['½ cup flour sifted', '1 tsp oil']);
    expect(draft.steps, ['1 Mix Combine gently.', '2 Bake Bake at 350°F.']);
  });

  test('leaves single-column and unlabeled layouts in their existing order', () {
    const raw = 'Ingredients\n1 cup flour\nSteps\nMix well.';
    final words = [
      word('Ingredients', 20, 10), word('flour', 72, 32),
      word('Steps', 20, 52), word('Mix', 20, 68),
    ];
    expect(RecipePdfReadingOrder.arrange(raw, words), raw);
    expect(RecipeTextDraft.parse(raw).steps, ['Mix well.']);
    expect(RecipePdfReadingOrder.arrange(raw, [word('Steps', 220, 10)]), raw);
  });
}
