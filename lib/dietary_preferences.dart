import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dietary_symbols.dart';
import 'dietary_watch.dart';
import 'local_households.dart';

class DietaryPreferences extends ChangeNotifier {
  static const storageKey = 'household.dietaryWatch.v1';
  DietaryPreferences({int householdId = 0})
    : _key = HouseholdStorage.preferenceKey(storageKey, householdId);
  final String _key;

  Set<DietaryWatch> _selected = DietaryWatch.defaults;
  Set<DietaryWatch> get selected => _selected;
  bool ready = false;
  bool readFailed = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final values = prefs.getStringList(_key);
      if (values != null) {
        _selected = Set.unmodifiable(
          DietaryWatch.values.where((w) => values.contains(w.name)),
        );
      }
      ready = true;
    } catch (_) {
      readFailed = true;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> save(Set<DietaryWatch> selection) async {
    if (!ready) throw StateError('Preferences were not loaded.');
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_key, [
      for (final w in DietaryWatch.values)
        if (selection.contains(w)) w.name,
    ])) {
      throw StateError('Preferences could not be saved.');
    }
    _selected = Set.unmodifiable(selection);
    if (!_disposed) notifyListeners();
  }
}

class DietaryScope extends InheritedNotifier<DietaryPreferences> {
  const DietaryScope({
    super.key,
    required DietaryPreferences preferences,
    required super.child,
  }) : super(notifier: preferences);

  static DietaryPreferences? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DietaryScope>()?.notifier;

  static Set<DietaryWatch> selection(BuildContext context) =>
      watch(context)?.selected ?? DietaryWatch.defaults;

  static void open(BuildContext context) {
    final preferences = context
        .getInheritedWidgetOfExactType<DietaryScope>()
        ?.notifier;
    if (preferences == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DietarySetupPage(preferences: preferences),
      ),
    );
  }
}

class DietarySetupPage extends StatefulWidget {
  const DietarySetupPage({super.key, required this.preferences});
  final DietaryPreferences preferences;

  @override
  State<DietarySetupPage> createState() => _DietarySetupPageState();
}

class _DietarySetupPageState extends State<DietarySetupPage> {
  Set<DietaryWatch>? _draft;
  bool _saving = false;

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || _saving) return;
    setState(() => _saving = true);
    try {
      await widget.preferences.save(draft);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save your selections. Try again.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.preferences,
    builder: (context, _) {
      final prefs = widget.preferences;
      if (prefs.ready) _draft ??= {...prefs.selected};
      final draft = _draft;
      return PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(title: const Text('Allergens & sensitivities')),
          body: SafeArea(
            child: draft == null
                ? Center(
                    child: prefs.readFailed
                        ? const Text(
                            'Could not load household selections. Reopen the app to retry.',
                          )
                        : const CircularProgressIndicator(),
                  )
                : ListView(
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          'Choose what your household wants to watch in Pantry and Recipes. '
                          'Selections stay on this device. Missing flags do not mean a food is safe.',
                        ),
                      ),
                      for (final category in DietaryWatch.values)
                        CheckboxListTile(
                          key: ValueKey('watch-${category.name}'),
                          title: Text(category.label),
                          secondary: DietarySymbol(category: category),
                          value: draft.contains(category),
                          onChanged: _saving
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    draft.add(category);
                                  } else {
                                    draft.remove(category);
                                  }
                                }),
                        ),
                    ],
                  ),
          ),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: draft == null || _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save selections'),
            ),
          ),
        ),
      );
    },
  );
}
