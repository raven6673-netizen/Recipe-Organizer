import 'package:flutter/material.dart';
import 'cookbook.dart';
import 'dietary_preferences.dart';
import 'pantry.dart';

void main() => runApp(const RecipeOrganizer());

class RecipeOrganizer extends StatefulWidget {
  const RecipeOrganizer({super.key});
  @override
  State<RecipeOrganizer> createState() => _RecipeOrganizerState();
}

class _RecipeOrganizerState extends State<RecipeOrganizer> {
  ThemeMode mode = ThemeMode.system;
  final dietary = DietaryPreferences();

  @override
  void initState() {
    super.initState();
    dietary.load();
  }

  @override
  void dispose() {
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
    home: KitchenHome(mode: mode, onTheme: (value) => setState(() => mode = value)),
  );
}

class KitchenHome extends StatefulWidget {
  const KitchenHome({super.key, required this.mode, required this.onTheme});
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
    final body = SafeArea(child: SingleChildScrollView(
      padding: EdgeInsets.all(wide ? 32 : 20),
      child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(selected == 0 ? "What's cooking?" : labels[selected], style: theme.textTheme.headlineMedium),
          const SizedBox(height: 8),
          Text(selected == 0 ? 'Good food, good company.' : selected == 1 ? 'Your personal cookbook' : selected == 2 ? 'Track what you have on hand offline.' : selected == 4 ? 'Set up preferences for your household.' : 'This module is not implemented yet.'),
          const SizedBox(height: 24),
          if (selected == 1) const Cookbook(),
          if (selected == 2) const Pantry(),
          if (selected == 4) Card(
            child: ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Allergens & sensitivities'),
              subtitle: const Text('Choose the flags shown in Pantry and Recipes'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DietaryScope.open(context),
            ),
          ),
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
          onPressed: () => DietaryScope.open(context),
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
