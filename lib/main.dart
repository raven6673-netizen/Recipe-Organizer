import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cloud_households_page.dart';
import 'cookbook.dart';
import 'continue_cooking.dart';
import 'dietary_preferences.dart';
import 'household_share_review.dart';
import 'local_households.dart';
import 'local_households_page.dart';
import 'local_recipe_copy_page.dart';
import 'local_pantry_copy_page.dart';
import 'recipe_transfer_page.dart';
import 'pantry_transfer_page.dart';
import 'meal_planner.dart';
import 'pantry.dart';
import 'recipe_theme.dart';
import 'offline_sync_demo_page.dart';

void main() => runApp(const RecipeOrganizer());

class RecipeOrganizer extends StatefulWidget {
  const RecipeOrganizer({super.key});
  @override
  State<RecipeOrganizer> createState() => _RecipeOrganizerState();
}

class _RecipeOrganizerState extends State<RecipeOrganizer> {
  static const _modeKey = 'appearance.mode';
  static const _paletteKey = 'appearance.palette';
  late final _preferences = SharedPreferences.getInstance();
  ThemeMode mode = ThemeMode.system;
  RecipeTheme palette = RecipeTheme.sageLinen;
  bool _modeChanged = false;
  bool _paletteChanged = false;
  final households = LocalHouseholds();
  DietaryPreferences dietary = DietaryPreferences();
  int dietaryHousehold = 0;
  bool opened = false;

  Future<void> _loadAppearance() async {
    try {
      final preferences = await _preferences;
      if (!mounted) return;
      final savedMode = preferences.get(_modeKey);
      final savedPalette = preferences.get(_paletteKey);
      setState(() {
        if (!_modeChanged) {
          mode = ThemeMode.values.firstWhere(
            (candidate) => candidate.name == savedMode,
            orElse: () => ThemeMode.system,
          );
        }
        if (!_paletteChanged) {
          palette = RecipeTheme.values.firstWhere(
            (candidate) => candidate.name == savedPalette,
            orElse: () => RecipeTheme.sageLinen,
          );
        }
      });
    } catch (error) {
      debugPrint('Could not load appearance preferences: $error');
    }
  }

  Future<void> _saveAppearance(String key, String value) async {
    try {
      final preferences = await _preferences;
      await preferences.setString(key, value);
    } catch (error) {
      debugPrint('Could not save appearance preferences: $error');
    }
  }

  void _changeMode(ThemeMode value) {
    _modeChanged = true;
    setState(() => mode = value);
    _saveAppearance(_modeKey, value.name);
  }

  void _changePalette(RecipeTheme value) {
    _paletteChanged = true;
    setState(() => palette = value);
    _saveAppearance(_paletteKey, value.name);
  }

  void _householdsChanged() {
    final id = households.active.id;
    if (households.ready && (!opened || dietaryHousehold != id)) {
      opened = true;
      dietaryHousehold = id;
      final previous = dietary;
      dietary = DietaryPreferences(householdId: id);
      previous.dispose();
      dietary.load();
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    households.addListener(_householdsChanged);
    households.load();
    _loadAppearance();
  }

  @override
  void dispose() {
    households.removeListener(_householdsChanged);
    households.dispose();
    dietary.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Recipe Organizer',
    builder: (_, child) => DietaryScope(preferences: dietary, child: child!),
    themeMode: mode,
    theme: palette.theme(Brightness.light),
    darkTheme: palette.theme(Brightness.dark),
    home: KitchenHome(
      mode: mode,
      households: households,
      onTheme: _changeMode,
      palette: palette,
      onPalette: _changePalette,
    ),
  );
}

class KitchenHome extends StatefulWidget {
  const KitchenHome({
    super.key,
    required this.mode,
    required this.onTheme,
    required this.palette,
    required this.onPalette,
    required this.households,
  });
  final LocalHouseholds households;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  final RecipeTheme palette;
  final ValueChanged<RecipeTheme> onPalette;
  @override
  State<KitchenHome> createState() => _KitchenHomeState();
}

enum _AppearanceChoice {
  system('System theme', ThemeMode.system),
  light('Light theme', ThemeMode.light),
  dark('Dark theme', ThemeMode.dark),
  palette('Color themes');

  const _AppearanceChoice(this.label, [this.mode]);
  final String label;
  final ThemeMode? mode;
}

class _KitchenHomeState extends State<KitchenHome> {
  int selected = 0;
  static const labels = ['Home', 'Recipes', 'Pantry', 'Planner', 'Household'];
  static const icons = [Icons.home_outlined, Icons.menu_book_outlined, Icons.inventory_2_outlined, Icons.calendar_month_outlined, Icons.group_outlined];
  static const descriptions = ['Your kitchen at a glance', 'Collect your favorite recipes', 'Know what is in your kitchen', 'Plan something delicious', 'Share with your household'];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final theme = Theme.of(context);
    final households = widget.households;
    final id = households.active.id;
    final body = SafeArea(child: SingleChildScrollView(
      padding: EdgeInsets.all(wide ? 32 : 20),
      child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(selected == 0 ? "What's cooking?" : labels[selected], style: theme.textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text(selected == 0 ? 'Good food, good company.' : selected == 1 ? 'Your personal cookbook' : selected == 2 ? 'Track what you have on hand offline.' : selected == 4 ? 'Set up preferences for your household.' : 'Plan meals from your cookbook, one week at a time.'),
          const SizedBox(height: 24),
          if (!households.ready) ...[
            if (households.failed) ...[
              const Text('Could not open local households. No data was moved.'),
              TextButton(onPressed: households.load, child: const Text('Retry')),
            ] else
              const Center(child: CircularProgressIndicator()),
          ],
          if (households.ready && (selected == 1 || selected == 2 || selected == 3))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('Household: ${households.active.name}'),
            ),
          if (households.ready && selected == 1)
            Cookbook(key: ValueKey(id), householdId: id),
          if (households.ready && selected == 2)
            Pantry(key: ValueKey(id), householdId: id),
          if (households.ready && selected == 3)
            MealPlanner(key: ValueKey(id), householdId: id),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.group_outlined),
              title: const Text('Local households'),
              subtitle: Text('Active: ${households.active.name}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => LocalHouseholdsPage(households: households),
                ),
              ),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Allergens & sensitivities'),
              subtitle: const Text('Choose the flags shown in Pantry and Recipes'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DietaryScope.open(context),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Copy recipes on this device'),
              subtitle: const Text('Review and copy selected recipes between local households'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => LocalRecipeCopyPage(households: households),
                ),
              ),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: const Text('Copy pantry products on this device'),
              subtitle: const Text('Start an out-of-stock list in another local household'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => LocalPantryCopyPage(households: households),
                ),
              ),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('Recipe transfer files'),
              subtitle: const Text('Export or import selected recipe text between devices'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => RecipeTransferPage(households: households),
                ),
              ),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.playlist_add_outlined),
              title: const Text('Pantry restock files'),
              subtitle: const Text('Export or import a list of products between devices'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PantryTransferPage(households: households),
                ),
              ),
            ),
          ),
          if (households.ready && selected == 4) Card(
            child: ExpansionTile(
              key: const PageStorageKey('previews-for-testing'),
              leading: const Icon(Icons.science_outlined),
              title: const Text('Previews for testing'),
              subtitle: const Text('Demos that do not use your recipes or pantry'),
              children: [
                ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: const Text('Shared households preview'),
                  subtitle: const Text('Try invitations without sharing your local data'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const CloudHouseholdsPage(),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.sync_problem_outlined),
                  title: const Text('Offline sync demo'),
                  subtitle: const Text('Queue an edit and compare conflicting versions'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const OfflineSyncDemoPage(),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('Share review demo'),
                  subtitle: const Text('Review exactly which records would be copied'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => const HouseholdShareReviewDemo(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (households.ready && selected == 0)
            ContinueCooking(key: ValueKey(id), householdId: id),
          if (households.ready && selected == 0)
            PantryWebReviewHome(key: ValueKey(('pantry-web-review', id)), householdId: id),
          if (selected == 0) ...[
            Card(color: theme.colorScheme.primaryContainer, child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Make something wonderful today', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text('Start with your cookbook and build your kitchen collection.'),
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: () => setState(() => selected = 1), icon: const Icon(Icons.menu_book_outlined), label: const Text('Open cookbook')),
              ]),
            )),
            const SizedBox(height: 24),
            Text('Your kitchen', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (context, constraints) {
              final columns = constraints.maxWidth >= 760 ? 4 : constraints.maxWidth >= 340 ? 2 : 1;
              return Wrap(spacing: 12, runSpacing: 12, children: [
                for (var i = 1; i < labels.length; i++)
                  SizedBox(width: (constraints.maxWidth - (columns - 1) * 12) / columns,
                    child: Card(child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => selected = i),
                      child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(icons[i], color: theme.colorScheme.primary, size: 30),
                        const SizedBox(height: 12),
                        Text(labels[i], style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(descriptions[i]),
                      ])),
                    )),
                  ),
              ]);
            }),
          ],
        ]),
      )),
    ));
    return Scaffold(
      appBar: AppBar(title: const Text('Recipe Organizer'), actions: [
        IconButton(
          tooltip: 'Allergen preferences',
          icon: const Icon(Icons.tune),
          onPressed: households.ready ? () => DietaryScope.open(context) : null,
        ),
        PopupMenuButton<_AppearanceChoice>(
          tooltip: 'Appearance',
          initialValue: _AppearanceChoice.values.firstWhere((choice) => choice.mode == widget.mode),
          onSelected: (choice) async {
            final mode = choice.mode;
            if (mode != null) {
              widget.onTheme(mode);
              return;
            }
            final palette = await chooseRecipeTheme(context, widget.palette);
            if (mounted && palette != null) widget.onPalette(palette);
          },
          icon: const Icon(Icons.palette_outlined),
          itemBuilder: (context) => [
            for (final choice in _AppearanceChoice.values) ...[
              if (choice.mode == null) const PopupMenuDivider(),
              PopupMenuItem(value: choice, child: Text(choice.label)),
            ],
          ],
        ),
      ]),
      body: wide ? Row(children: [
        NavigationRail(
          extended: true, selectedIndex: selected,
          onDestinationSelected: (i) => setState(() => selected = i),
          destinations: [for (var i = 0; i < labels.length; i++) NavigationRailDestination(icon: Icon(icons[i]), label: Text(labels[i]))],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: body),
      ]) : body,
      bottomNavigationBar: wide ? null : NavigationBar(selectedIndex: selected, onDestinationSelected: (i) => setState(() => selected = i), destinations: [
        for (var i = 0; i < labels.length; i++) NavigationDestination(icon: Icon(icons[i]), label: labels[i]),
      ]),
    );
  }
}
