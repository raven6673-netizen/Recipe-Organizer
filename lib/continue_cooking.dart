import 'package:flutter/material.dart';

import 'cookbook.dart';
import 'pantry_cooked_update.dart';
import 'pantry_database.dart';
import 'recipe_cook_page.dart';
import 'recipe_database.dart';

/// An offline shortcut into the active household's existing saved steps.
class ContinueCooking extends StatefulWidget {
  const ContinueCooking({super.key, required this.householdId, this.openDatabase, this.openPantry});

  final int householdId;
  final Future<RecipeDatabase> Function()? openDatabase;
  final Future<PantryDatabase> Function()? openPantry;

  @override
  State<ContinueCooking> createState() => _ContinueCookingState();
}

class _ContinueCookingState extends State<ContinueCooking> {
  late Future<List<CookingBookmark>> _bookmarks = _load();
  bool _opening = false;

  Future<RecipeDatabase> _openDatabase() =>
      widget.openDatabase?.call() ?? RecipeStore(householdId: widget.householdId).database();

  Future<List<CookingBookmark>> _load() async => (await _openDatabase()).cookingBookmarks();

  @override
  void didUpdateWidget(covariant ContinueCooking oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.householdId != widget.householdId) {
      _opening = false;
      _bookmarks = _load();
    }
  }

  Future<void> _resume(CookingBookmark bookmark) async {
    if (_opening) return;
    final householdId = widget.householdId;
    setState(() => _opening = true);
    List<String>? cooked;
    try {
      final db = await _openDatabase();
      if (!mounted || widget.householdId != householdId) return;
      final row = db.loadActiveRecipe(bookmark.recipeId);
      if (row == null) throw StateError('Recipe removed');
      final recipe = Recipe.fromJson(row);
      final revision = RecipeDatabase.cookingRevision(recipe.ingredients, recipe.steps);
      final count = recipe.steps.where((s) => s.trim().isNotEmpty).length;
      final step = db.cookingStep(recipe.id, revision, count);
      if (step == null) throw StateError('Saved step no longer available');
      final finished = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => RecipeCookPage(
          title: recipe.title,
          steps: recipe.steps,
          ingredients: recipe.ingredients,
          initialStep: step,
          saveStep: (next) => db.setCookingStep(recipe.id, revision, next),
        ),
      ));
      if (finished == true) cooked = recipe.ingredients;
    } catch (_) {
      if (mounted && widget.householdId == householdId) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Couldn’t open that saved step. Check the recipe in your cookbook.'),
        ));
      }
    } finally {
      if (mounted && widget.householdId == householdId) {
        setState(() {
          _opening = false;
          _bookmarks = _load();
        });
      }
    }
    // After the list refreshes, so a slow pantry never holds it up.
    if (cooked != null && mounted && widget.householdId == householdId) {
      await offerPantryUpdate(context, ingredients: cooked,
          openPantry: widget.openPantry ?? () => PantryStore.open(householdId: householdId));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<CookingBookmark>>(
    future: _bookmarks,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      if (snapshot.hasError) {
        return Card(child: ListTile(
          title: const Text('Couldn’t load saved cooking steps'),
          trailing: TextButton(
            onPressed: () => setState(() => _bookmarks = _load()),
            child: const Text('Retry'),
          ),
        ));
      }
      final bookmarks = snapshot.data ?? const <CookingBookmark>[];
      if (bookmarks.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(
              'Continue cooking',
              style: Theme.of(context).textTheme.titleLarge,
            )),
            const SizedBox(height: 8),
            for (final entry in bookmarks)
              Card(child: ListTile(
                leading: const Icon(Icons.restaurant_outlined),
                title: Text(entry.title),
                subtitle: Text('Resume at step ${entry.step + 1} of ${entry.totalSteps}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _opening ? null : () => _resume(entry),
              )),
          ],
        ),
      );
    },
  );
}
