import 'package:flutter/material.dart';

void main() => runApp(const RecipeOrganizer());

class RecipeOrganizer extends StatelessWidget {
  const RecipeOrganizer({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Recipe Organizer',
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF42654B), surface: const Color(0xFFFAF7F0))),
    darkTheme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB5C9A8), brightness: Brightness.dark)),
    home: const KitchenHome(),
  );
}

class KitchenHome extends StatefulWidget {
  const KitchenHome({super.key});
  @override
  State<KitchenHome> createState() => _KitchenHomeState();
}

class _KitchenHomeState extends State<KitchenHome> {
  int selected = 0;
  static const labels = ['Home', 'Recipes', 'Pantry', 'Planner', 'Household'];
  static const icons = [Icons.home_outlined, Icons.menu_book_outlined, Icons.inventory_2_outlined, Icons.calendar_month_outlined, Icons.group_outlined];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recipe Organizer')),
    body: SafeArea(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(selected == 0 ? "What's cooking?" : labels[selected], style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        Text(selected == 0 ? 'Good food, good company.' : 'This module is not implemented yet.'),
        const SizedBox(height: 24),
        if (selected == 0) Wrap(spacing: 12, runSpacing: 12, children: [
          for (var i = 1; i < labels.length; i++)
            OutlinedButton.icon(onPressed: () => setState(() => selected = i), icon: Icon(icons[i]), label: Text(labels[i])),
        ]),
      ]),
    )),
    bottomNavigationBar: NavigationBar(selectedIndex: selected, onDestinationSelected: (i) => setState(() => selected = i), destinations: [
      for (var i = 0; i < labels.length; i++) NavigationDestination(icon: Icon(icons[i]), label: labels[i]),
    ]),
  );
}
