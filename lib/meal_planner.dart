import 'package:flutter/material.dart';

import 'cookbook.dart';
import 'grocery_checklist.dart';
import 'grocery_checklist_page.dart';
import 'meal_plan.dart';

typedef _MealAction = ({String? recipeId, bool view});

class MealPlanner extends StatefulWidget {
  const MealPlanner({super.key, this.householdId = 0, this.store, this.today});

  final int householdId;
  final MealPlanStore? store;
  final DateTime Function()? today;

  @override
  State<MealPlanner> createState() => _MealPlannerState();
}

class _MealPlannerState extends State<MealPlanner> {
  late final _store = widget.store ?? MealPlanStore(householdId: widget.householdId);
  DateTime _now() => widget.today?.call() ?? DateTime.now();
  late DateTime _monday = mealWeekStart(_now());
  late Future<MealWeek> _week = _store.week(_monday);
  bool _saving = false;

  void _showWeek(DateTime start) {
    if (_saving) return;
    setState(() {
      _monday = start;
      _week = _store.week(start);
    });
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
        canClear: current != null,
        openRecipeId: current != null && current.available ? current.id : null,
      ),
    );
    if (action == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final recipeId = action.recipeId;
      if (action.view && recipeId != null) {
        final recipe = await _store.openRecipe(recipeId);
        if (!mounted) return;
        if (recipe == null) throw StateError('The scheduled recipe was deleted.');
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => RecipeCardPage(
            recipe: recipe, cookingDatabase: _store.open,
          )),
        );
      } else if (recipeId == null) {
        await _store.clear(day, slot);
      } else {
        await _store.assign(day, slot, recipeId);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(action.view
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
        if (_saving) const LinearProgressIndicator(),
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
    subtitle: Text(meal == null ? 'Not planned' :
        (meal.available ? meal.title : '${meal.title} (recipe unavailable)')),
    trailing: Icon(meal == null ? Icons.add : Icons.edit_outlined),
    onTap: busy || (meal == null && week.cookbook.isEmpty)
        ? null : () => choose(day, slot),
  );
}

class _MealPicker extends StatefulWidget {
  const _MealPicker({
    required this.title, required this.recipes, required this.canClear, this.openRecipeId,
  });
  final String title;
  final List<MealChoice> recipes;
  final bool canClear;
  final String? openRecipeId;

  @override
  State<_MealPicker> createState() => _MealPickerState();
}

class _MealPickerState extends State<_MealPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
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
                          onTap: () => Navigator.pop<_MealAction>(context, (recipeId: recipe.id, view: false)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (widget.openRecipeId case final id?)
          TextButton(
            onPressed: () => Navigator.pop<_MealAction>(context, (recipeId: id, view: true)),
            child: const Text('Open recipe card'),
          ),
        if (widget.canClear)
          TextButton(
            onPressed: () => Navigator.pop<_MealAction>(context, (recipeId: null, view: false)),
            child: const Text('Clear meal'),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ],
    );
  }
}
