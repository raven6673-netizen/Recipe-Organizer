import 'package:flutter/material.dart';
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
import 'offline_sync_demo_page.dart';

void main() => runApp(const RecipeOrganizer());

class RecipeOrganizer extends StatefulWidget {
  const RecipeOrganizer({super.key});
  @override
  State<RecipeOrganizer> createState() => _RecipeOrganizerState();
}

class _RecipeOrganizerState extends State<RecipeOrganizer> {
  ThemeMode mode = ThemeMode.system;
  final households = LocalHouseholds();
  DietaryPreferences dietary = DietaryPreferences();
  int dietaryHousehold = 0;
  bool opened = false;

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
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF42654B), surface: const Color(0xFFFAF7F0))),
    darkTheme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB5C9A8), brightness: Brightness.dark)),
    home: KitchenHome(
      mode: mode,
      households: households,
      onTheme: (value) => setState(() => mode = value),
    ),
  );
}

class KitchenHome extends StatefulWidget {
  const KitchenHome({
    super.key,
    required this.mode,
    required this.onTheme,
    required this.households,
  });
  final LocalHouseholds households;
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onTheme;
  @override
  State<KitchenHome> createState() => _KitchenHomeState();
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
            child: ListTile(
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
          ),
          if (households.ready && selected == 0)
            ContinueCooking(key: ValueKey(id), householdId: id),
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
        PopupMenuButton<ThemeMode>(
          tooltip: 'Appearance',
          initialValue: widget.mode,
          onSelected: widget.onTheme,
          icon: const Icon(Icons.palette_outlined),
          itemBuilder: (context) => const [
            PopupMenuItem(value: ThemeMode.system, child: Text('System theme')),
            PopupMenuItem(value: ThemeMode.light, child: Text('Light theme')),
            PopupMenuItem(value: ThemeMode.dark, child: Text('Dark theme')),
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
