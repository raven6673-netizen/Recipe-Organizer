import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/recipe_ocr_cleanup.dart';

String clean(String text) => RecipeOcrCleanup.apply(text).text;

void main() {
  test('reads a letter or bar before a unit as the digit 1', () {
    expect(clean('I cup butter, softened'), '1 cup butter, softened');
    expect(clean('Icup buttec softenc'), '1 cup buttec softenc');
    expect(clean('legg'), '1 egg');
    expect(clean('| teaspoon vanilla'), '1 teaspoon vanilla');
    expect(clean('I Tablespoon milk'), '1 Tablespoon milk');
    expect(clean('I tablespoon plus I teaspoon poppyseeds'), '1 tablespoon plus 1 teaspoon poppyseeds');
    expect(clean('Lteaspoon salt'), 'Lteaspoon salt', reason: 'capital L is not read as 1');
  });

  test('leaves letters that belong to words, or are not before a unit', () {
    for (final line in [
      'I usually add more sugar',
      'Add the small egg last',
      'fill cups halfway',
      'all eggs at room temperature',
      'Icing sugar',
      'I cupcake liner',
      'Preheat oven to 350 degrees F',
      'Sliced almonds to garnish',
    ]) {
      expect(clean(line), line, reason: line);
    }
  });

  test('reads a raised 1 before a slash as a mixed number', () {
    expect(clean("1'/2 cups sugar"), '1 1/2 cups sugar');
    expect(clean('2’/4 cups flour'), '2 1/4 cups flour');
    expect(clean("1' / 3 cup oil"), '1 1/3 cup oil');
  });

  test('leaves ambiguous quantities for the reviewer', () {
    for (final line in [
      '2/4 cups flouc',
      '14 teaspoon vanilla',
      '1/2 teaspoon salt',
      "1'/5 cups",
      "12'/2/3",
      "Grandma Kira's Almond Poppy Seed Cookies",
      '(flip oved)',
    ]) {
      expect(clean(line), line, reason: line);
    }
  });

  test('lists every change in reading order, line by line', () {
    final result = RecipeOcrCleanup.apply("I cup butter\n1'/2 cups sugar\nlegg\n1/2 teaspoon salt");
    expect(result.text, '1 cup butter\n1 1/2 cups sugar\n1 egg\n1/2 teaspoon salt');
    expect(result.fixes, [
      (from: 'I cup', to: '1 cup'),
      (from: "1'/2", to: '1 1/2'),
      (from: 'legg', to: '1 egg'),
    ]);
    expect(RecipeOcrCleanup.apply('Mix well').fixes, isEmpty);
  });

  test('the handwriting reader output from the owner card', () {
    // The reader's output for a real card (Dec 2026), with the fixes applied.
    const read = "I cup butter, softened\nI teaspoon Vanilla\n1'/2 cups sugar\nlegg\n"
        '2/4 cups flouc\nI tablespoon plus I teaspoon poppyseeds Sliced almonds to garnish\n'
        "1'/2 cups powdered sugar\n14 teaspoon vanilla";
    expect(clean(read),
        '1 cup butter, softened\n1 teaspoon Vanilla\n1 1/2 cups sugar\n1 egg\n'
        '2/4 cups flouc\n1 tablespoon plus 1 teaspoon poppyseeds Sliced almonds to garnish\n'
        '1 1/2 cups powdered sugar\n14 teaspoon vanilla');
  });

  test('describes the fixes for the review, at most three by name', () {
    expect(RecipeOcrCleanup.describe([(from: 'legg', to: '1 egg')]),
        'Fixed 1 likely misread: “legg” → “1 egg”. Check them against the original.');
    final five = RecipeOcrCleanup.apply("I cup\nlegg\n1'/2 cups\nI tsp\n| oz").fixes;
    expect(RecipeOcrCleanup.describe(five),
        "Fixed 5 likely misreads: “I cup” → “1 cup”, “legg” → “1 egg”, “1'/2” → “1 1/2”, and 2 more. "
        'Check them against the original.');
  });
}
