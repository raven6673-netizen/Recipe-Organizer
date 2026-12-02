import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:recipe_organizer/cookbook.dart';

void main() {
  test('Legacy recipe retains original ingredients and receives metadata defaults', () {
    final recipe = Recipe.fromJson({'id': 'old', 'title': 'Bread', 'ingredients': ['1/2 cup flour'], 'steps': ['Mix'], 'favorite': false});
    expect(recipe.ingredients, ['1/2 cup flour']);
    expect(recipe.servings, 0);
    expect(recipe.notes, isEmpty);
    expect(recipe.toggleFavorite().ingredients, recipe.ingredients);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Recipe store round trips ingredients, steps and favorites', () async {
    SharedPreferences.setMockInitialValues({});
    final store = RecipeStore();
    expect(await store.load(), isEmpty);
    const recipe = Recipe(id: '1', title: 'Bread', ingredients: ['2 cups flour'], steps: ['Mix'], servings: 4, prepMinutes: 10, cookMinutes: 30, category: 'Baking', notes: 'Family favorite');
    await store.save([recipe.toggleFavorite()]);
    final loaded = (await RecipeStore().load()).single;
    expect(loaded.toJson(), recipe.toggleFavorite().toJson());
  });
}
