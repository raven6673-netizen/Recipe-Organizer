import 'package:flutter/material.dart';

import 'cookbook.dart';
import 'grocery_checklist.dart';
import 'grocery_checklist_page.dart';
import 'meal_plan.dart';
import 'pantry_cooked_update.dart';
import 'pantry_database.dart';

enum _MealActionKind { assign, open, clear, markCooked, markNotCooked }

typedef _MealAction = ({String? recipeId, _MealActionKind kind});

class MealPlanner extends StatefulWidget {
  const MealPlanner({super.key, this.householdId = 0, this.store, this.today, this.openPantry});

  final int householdId;
  final MealPlanStore? store;
  final DateTime Function()? today;
  /// The pantry to update when a meal is marked cooked; defaults to the household's.
  final Future<PantryDatabase> Function()? openPantry;

  @override
  State<MealPlanner> createState() => _MealPlannerState();
}

class _MealPlannerState extends State<MealPlanner> {
  late final _store = widget.store ?? MealPlanStore(householdId: widget.householdId);
  DateTime _now() => widget.today?.call() ?? DateTime.now();
  late DateTime _monday = mealWeekStart(_now());
  late Future<MealWeek> _week = _store.week(_monday);
  bool _saving = false, _reviewingCopy = false;

  void _showWeek(DateTime start) {
    if (_saving) return;
    setState(() {
      _monday = start;
      _week = _store.week(start);
    });
  }

  Future<void> _reusePreviousWeek() async {
    if (_saving) return;
    final destination = _monday;
    setState(() {
      _saving = true;
      _reviewingCopy = true;
    });
    try {
      final preview = await _store.previewPreviousWeek(destination);
      if (!mounted) return;
      final dates = MaterialLocalizations.of(context);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Copy previous week'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Fill empty meal slots for the week of ${dates.formatShortDate(destination)}. '
                  'Existing meals stay as they are. Copied meals start as not cooked.'),
              const SizedBox(height: 12),
              if (preview.meals.isEmpty)
                const Text('No meals to copy into empty slots.'),
              for (final meal in preview.meals)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('${dates.formatShortDate(meal.day)} · ${meal.slot.label}: ${meal.title}'),
                ),
              if (preview.occupied > 0)
                Text('Occupied slots skipped: ${preview.occupied}'),
              if (preview.unavailable > 0)
                Text('Unavailable recipes skipped: ${preview.unavailable}'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(preview.meals.isEmpty ? 'Close' : 'Cancel'),
            ),
            if (preview.meals.isNotEmpty)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text('Copy ${preview.meals.length} ${preview.meals.length == 1 ? 'meal' : 'meals'}'),
              ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() => _reviewingCopy = false);
      final added = await _store.copyPreviousWeek(destination, preview.meals);
      if (!mounted) return;
      final skipped = preview.meals.length - added;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Copied $added ${added == 1 ? 'meal' : 'meals'}.'
            '${skipped > 0 ? ' Skipped $skipped that changed after review.' : ''}'),
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Couldn’t copy meals. Try again.'),
        ));
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _reviewingCopy = false;
          _week = _store.week(_monday);
        });
      }
    }
  }

  Future<void> _choose(MealWeek week, DateTime day, MealSlot slot) async {
    if (_saving) return;
    final current = MealPlanStore.at(week, day, slot);
    final label = MaterialLocalizations.of(context).formatFullDate(day);
    final action = await showDialog<_MealAction>(
      context: context,
      builder: (_) => _MealPicker(
        title: '${slot.label}: $label',
        recipes: week.cookbook,
        current: current,
      ),
    );
    if (action == null || !mounted) return;
    setState(() => _saving = true);
    List<String>? cookedIngredients;
    try {
      final recipeId = action.recipeId;
      if (action.kind == _MealActionKind.open && recipeId != null) {
        final recipe = await _store.openRecipe(recipeId);
        if (!mounted) return;
        if (recipe == null) throw StateError('The scheduled recipe was deleted.');
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => RecipeCardPage(
            recipe: recipe, cookingDatabase: _store.open,
            openPantry: () => PantryStore.open(householdId: _store.householdId),
          )),
        );
      } else if (action.kind == _MealActionKind.clear) {
        await _store.clear(day, slot);
      } else if (recipeId != null) {
        if (action.kind == _MealActionKind.assign) {
          await _store.assign(day, slot, recipeId);
        } else {
          final cooked = action.kind == _MealActionKind.markCooked;
          await _store.setCooked(day, slot, recipeId, cooked);
          if (cooked) cookedIngredients = (await _store.openRecipe(recipeId))?.ingredients;
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(action.kind == _MealActionKind.open
              ? 'This recipe is no longer available.'
              : 'Couldn’t save this meal. Try choosing a recipe again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _week = _store.week(_monday);
        });
      }
    }
    // Reporting a meal as made offers the same pantry update as cooking it,
    // once the plan is saved, so a slow pantry never holds the Planner.
    if (cookedIngredients != null && mounted) {
      await offerPantryUpdate(context, ingredients: cookedIngredients,
          openPantry: widget.openPantry ?? () => PantryStore.open(householdId: _store.householdId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final monday = _monday;
    final sunday = monday.add(const Duration(days: 6));
    final currentWeek = monday == mealWeekStart(_now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${dates.formatShortDate(monday)} to ${dates.formatShortDate(sunday)}',
                style: Theme.of(context).textTheme.titleLarge),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Previous week',
                  onPressed: _saving ? null : () => _showWeek(monday.subtract(const Duration(days: 7))),
                  icon: const Icon(Icons.chevron_left),
                ),
                TextButton(
                  onPressed: currentWeek || _saving ? null : () => _showWeek(mealWeekStart(_now())),
                  child: const Text('This week'),
                ),
                IconButton(
                  tooltip: 'Next week',
                  onPressed: _saving ? null : () => _showWeek(monday.add(const Duration(days: 7))),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.checklist),
            label: const Text('Grocery checklist'),
            onPressed: _saving ? null : () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => GroceryChecklistPage(
                  monday: monday, store: GroceryChecklistStore(_store),
                ),
              ),
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copy previous week'),
            onPressed: _saving ? null : _reusePreviousWeek,
          ),
        ),
        if (_saving && !_reviewingCopy) const LinearProgressIndicator(),
        FutureBuilder<MealWeek>(
          future: _week,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return Column(
                children: [
                  const Text('Could not open the meal plan.'),
                  TextButton(onPressed: () => _showWeek(monday), child: const Text('Retry')),
                ],
              );
            }
            final week = snapshot.data!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (week.cookbook.isEmpty)
                  const Text('Add a recipe in Recipes to start planning meals.'),
                for (var offset = 0; offset < 7; offset++)
                  _DayPlan(
                    day: monday.add(Duration(days: offset)), today: mealDate(_now()),
                    week: week, busy: _saving,
                    choose: (day, slot) => _choose(week, day, slot),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _DayPlan extends StatelessWidget {
  const _DayPlan({
    required this.day, required this.today, required this.week,
    required this.busy, required this.choose,
  });

  final DateTime day, today;
  final MealWeek week;
  final bool busy;
  final void Function(DateTime, MealSlot) choose;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Text(
            '${MaterialLocalizations.of(context).formatFullDate(day)}${day == today ? ' · Today' : ''}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final slot in MealSlot.values)
          _slot(slot, MealPlanStore.at(week, day, slot)),
      ],
    ),
  );

  Widget _slot(MealSlot slot, PlannedMeal? meal) => ListTile(
    key: ValueKey((day, slot)),
    dense: true,
    title: Text(slot.label),
    isThreeLine: meal?.cooked ?? false,
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(meal == null ? 'Not planned' :
            (meal.available ? meal.title : '${meal.title} (recipe unavailable)')),
        if (meal?.cooked ?? false) const Text('Cooked'),
      ],
    ),
    trailing: Icon(meal == null ? Icons.add : Icons.edit_outlined),
    onTap: busy || (meal == null && week.cookbook.isEmpty)
        ? null : () => choose(day, slot),
  );
}

class _MealPicker extends StatefulWidget {
  const _MealPicker({
    required this.title, required this.recipes, this.current,
  });
  final String title;
  final List<MealChoice> recipes;
  final PlannedMeal? current;

  @override
  State<_MealPicker> createState() => _MealPickerState();
}

class _MealPickerState extends State<_MealPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final recipes = widget.recipes
        .where((item) => item.title.toLowerCase().contains(_query))
        .toList();
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: MediaQuery.sizeOf(context).height * .36,
        child: Column(
          children: [
            if (current != null && (current.available || current.cooked))
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  icon: Icon(current.cooked ? Icons.undo : Icons.check),
                  label: Text(current.cooked ? 'Undo cooked' : 'Mark cooked'),
                  onPressed: () => Navigator.pop<_MealAction>(context, (
                    recipeId: current.id,
                    kind: current.cooked ? _MealActionKind.markNotCooked : _MealActionKind.markCooked,
                  )),
                ),
              ),
            TextField(
              decoration: const InputDecoration(labelText: 'Find a recipe'),
              onChanged: (text) => setState(() => _query = text.trim().toLowerCase()),
            ),
            Expanded(
              child: recipes.isEmpty
                  ? const Center(child: Text('No recipes match.'))
                  : ListView.builder(
                      itemCount: recipes.length,
                      itemBuilder: (context, index) {
                        final recipe = recipes[index];
                        return ListTile(
                          title: Text(recipe.title),
                          onTap: () => Navigator.pop<_MealAction>(context, (recipeId: recipe.id, kind: _MealActionKind.assign)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (current != null && current.available)
          TextButton(
            onPressed: () => Navigator.pop<_MealAction>(context, (recipeId: current.id, kind: _MealActionKind.open)),
            child: const Text('Open recipe card'),
          ),
        if (current != null)
          TextButton(
            onPressed: () => Navigator.pop<_MealAction>(context, (recipeId: null, kind: _MealActionKind.clear)),
            child: const Text('Clear meal'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ],
    );
  }
}
