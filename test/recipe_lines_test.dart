import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/ingredient.dart';
import 'package:recipe_organizer/recipe_lines.dart';

void main() {
  test('removes bullets from ingredients but never the amount', () {
    expect(RecipeLines.ingredient('• 1 cup flour'), '1 cup flour');
    expect(RecipeLines.ingredient('- 2 eggs'), '2 eggs');
    expect(RecipeLines.ingredient('* ½ tsp salt'), '½ tsp salt');
    expect(RecipeLines.ingredient('•• ▪ 3 cloves garlic'), '3 cloves garlic');
    expect(RecipeLines.ingredient('✓ butter'), 'butter');
    expect(RecipeLines.ingredient('2 eggs'), '2 eggs');
    expect(RecipeLines.ingredient('1. 5 cups water'), '1. 5 cups water', reason: 'a number is the amount');
    expect(RecipeLines.ingredient('-1 cup'), '-1 cup', reason: 'no space: not a list marker');
    expect(RecipeLines.ingredients(['•', ' - ', '1 cup oats', '']), ['1 cup oats']);
  });

  test('removes bullets and own numbering from steps', () {
    expect(RecipeLines.step('1. Mix the flour.'), 'Mix the flour.');
    expect(RecipeLines.step('2) Bake'), 'Bake');
    expect(RecipeLines.step('Step 3: Cool'), 'Cool');
    expect(RecipeLines.step('(4) Serve'), 'Serve');
    expect(RecipeLines.step('• 5. Stir'), 'Stir');
    expect(RecipeLines.step('Bake 20 minutes.'), 'Bake 20 minutes.');
    expect(RecipeLines.step('350 degrees is hot'), '350 degrees is hot');
    expect(RecipeLines.step('1.5 cups of water go in next'), '1.5 cups of water go in next');
    expect(RecipeLines.step('2:30 is when it is done'), '2:30 is when it is done');
    expect(RecipeLines.steps(['1.', '•', 'Mix']), ['Mix']);
  });

  test('imported text no longer keeps markers', () {
    final draft = RecipeTextDraft.parse('Bread\n## Ingredients\n- 1 cup flour\n• 2 eggs\n•\n'
        '## Instructions\n1. Mix.\n2. Bake at 350°F for 20 minutes.');
    expect(draft.ingredients, ['1 cup flour', '2 eggs']);
    expect(draft.steps, ['Mix.', 'Bake at 350°F for 20 minutes.']);
  });

  test('lines saved with markers still scale', () {
    final ingredient = Ingredient.parse('• 1 cup flour');
    expect(ingredient.quantity, 1);
    expect(ingredient.unit, 'cup');
    expect(ingredient.name, 'flour');
    expect(ingredient.display(2, 4), '2 cup flour');
    expect(Ingredient.parse('- pinch of salt').display(2, 4), 'pinch of salt');
  });

  testWidgets('the card shows one bullet and one number per line', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RecipeCardPage(recipe: Recipe(
      id: 'old', title: 'Old import', ingredients: ['• 1 cup flour', '•'], steps: ['1. Mix.', 'Bake.'],
    ))));
    await tester.pumpAndSettle();
    expect(find.text('• 1 cup flour'), findsOneWidget);
    expect(find.textContaining('• •'), findsNothing);
    expect(find.text('1. Mix.'), findsOneWidget);
    expect(find.text('2. Bake.'), findsOneWidget);
  });
}
