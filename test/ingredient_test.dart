import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/ingredient.dart';
void main() {
  test('Mixed and Unicode fractions scale', () {
    expect(Ingredient.parse('1½ cups flour').display(4, 8), '3 cup flour');
    expect(Ingredient.parse('1/2 cup milk').display(4, 2), '0.25 cup milk');
  });
  test('Metric and US conversions preserve dimensions', () {
    expect(Ingredient.parse('1 cup milk').display(4, 4, metric: true), '236.588 ml milk');
    expect(Ingredient.parse('1 lb flour').display(4, 4, metric: true), '453.592 g flour');
    expect(Ingredient.parse('1000 ml water').display(4, 4, us: true), '33.814 fl oz water');
  });
  test('Original and ambiguous amounts remain unchanged', () {
    for (final line in ['salt to taste', '1/0 cup flour', '1 to 2 cups milk', '1-2 cups milk']) {
      expect(Ingredient.parse(line).display(4, 8), line);
    }
    expect(Ingredient.parse('2 cups flour').display(4, 4), '2 cups flour');
    expect(Ingredient.parse('2 cups flour').display(0, 4), '2 cups flour');
  });
}
