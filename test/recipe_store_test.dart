import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:recipe_organizer/cookbook.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Recipe store round trips ingredients, steps and favorites', () async {
    SharedPreferences.setMockInitialValues({});
    final store = RecipeStore();
    expect(await store.load(), isEmpty);
    const recipe = Recipe(id: '1', title: 'Bread', ingredients: ['2 cups flour'], steps: ['Mix']);
    await store.save([recipe.toggleFavorite()]);
    final loaded = (await RecipeStore().load()).single;
    expect(loaded.toJson(), recipe.toggleFavorite().toJson());
  });
}
