import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_cook_estimate.dart';

void main() {
  test('sums step timings and keeps the range without claiming elapsed time', () {
    final estimate = RecipeCookEstimate.fromSteps([
      '1 Toast grains 7 min Follow the packet timing, one minute less.',
      '2 Heat oil 1–2 min Warm gently.',
      '3 Roast 5 min Check closely.',
      '4 Mix together.',
      '5 Bake 8 min Remove from oven.',
      '6 Finish 1 min Stir before serving.',
      '7 Season to taste.',
      '8 Plate.',
      '9 Brown 5 min Serve warm.',
      '10 Garnish.',
    ])!;
    expect(estimate.duration, '27–28 min');
    expect(estimate.timedSteps, 6);
    expect(estimate.totalSteps, 10);
  });

  test('counts compound or sequential durations, not duplicate badges', () {
    expect(RecipeCookEstimate.fromSteps(['Bake for 1 hr 30 min then rest for 45 sec'])?.duration,
        '1 hr 30 min 45 sec');
    expect(RecipeCookEstimate.fromSteps(['Bake 8 min Keep baking for 8 minutes'])?.duration,
        '8 min');
    expect(RecipeCookEstimate.fromSteps(['Rest 5 minutes before serving'])?.duration,
        '5 min');
  });

  test('skips untimed, relative, per-side and competing durations', () {
    expect(RecipeCookEstimate.fromSteps([
      'Use 5 g salt.',
      'Remove it 1 min less than the packet says.',
      'Turn the pan after 4 minutes.',
      'Cook for 3 min per side.',
      'Bake for 20 min or broil for 8 minutes.',
      'Bake for 20 min while simmering for 10 minutes.',
    ]), isNull);
  });

  testWidgets('card shows a separate estimate without changing the saved cook time', (tester) async {
    const recipe = Recipe(id: 'fixture', title: 'Example bake', ingredients: [],
        steps: ['Bake 20 min', 'Cool on a rack.'], cookMinutes: 25);
    await tester.pumpWidget(MaterialApp(home: RecipeCardPage(recipe: recipe, save: (_) async => true)));
    expect(find.text('Cook: 25 min'), findsOneWidget);
    expect(find.text('Cook estimate from timed steps: 20 min (1 of 2 steps)'), findsOneWidget);
  });
}
