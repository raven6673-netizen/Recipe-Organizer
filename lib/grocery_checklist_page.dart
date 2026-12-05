import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dietary_preferences.dart';
import 'grocery_checklist.dart';
import 'grocery_store_review.dart';

class GroceryChecklistPage extends StatefulWidget {
  const GroceryChecklistPage({super.key, required this.monday, required this.store});
  final DateTime monday;
  final GroceryChecklistStore store;

  @override
  State<GroceryChecklistPage> createState() => _GroceryChecklistPageState();
}

class _GroceryChecklistPageState extends State<GroceryChecklistPage> {
  late Future<GroceryWeek> _items = _loadWeek();
  /// Line key to the pantry product that probably covers it.
  Map<String, String> _inPantry = const {};

  Future<GroceryWeek> _loadWeek() {
    final week = widget.store.load(widget.monday);
    week.then((loaded) async {
      try {
        final found = await widget.store.pantryMatches(loaded.lines, DateTime.now());
        if (mounted) setState(() => _inPantry = found);
      } catch (_) {
        // Without a readable pantry the list simply shows every line.
      }
    }, onError: (_) {});
    return week;
  }
  bool _busy = false, _hideChecked = false;
  final _search = TextEditingController();
  static final _whitespace = RegExp(r'\s+');

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() => _items = _loadWeek());

  Widget _lineRow(GroceryLine item) => Row(
    children: [
      Expanded(child: CheckboxListTile(
        key: ValueKey(item.key),
        title: Text(item.text),
        subtitle: Text([
          if (_inPantry[item.key] case final product?) 'In pantry: $product',
          if (item.uses > 1) '${item.uses} uses',
          ...item.recipes,
        ].join(' · ')),
        value: item.checked,
        onChanged: _busy ? null : (checked) => _mark(item, checked == true),
      )),
      _storeButton(item.text),
    ],
  );

  Future<void> _copyRemaining(String text) async {
    if (_busy || text.isEmpty) return;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Remaining groceries copied.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t copy groceries to the clipboard.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addManual() async {
    final text = await showDialog<String>(
      context: context, builder: (_) => const _ManualGroceryDialog(),
    );
    if (text == null || !mounted) return;
    await _change(() async {
      final added = await widget.store.addManual(widget.monday, text);
      return added ? null : 'That item is already on this week’s list.';
    });
  }

  Future<void> _addRestock() async {
    final selection = await showDialog<List<GroceryRestock>>(
      context: context,
      builder: (_) => _RestockDialog(store: widget.store),
    );
    if (selection == null || !mounted) return;
    await _change(() async {
      final added = await widget.store.addRestock(widget.monday, selection);
      return 'Added $added pantry items. ${selection.length - added} already on this week’s list.';
    });
  }

  Future<void> _change(Future<String?> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final message = await operation();
      if (mounted && message != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t update the list. Check your entries and try again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _items = _loadWeek();
        });
      }
    }
  }

  Future<void> _mark(GroceryLine item, bool checked) => _change(() async {
    await widget.store.mark(widget.monday, item.key, checked);
    return null;
  });

  void _checkStores(String ingredient) {
    final watches = DietaryScope.selection(context);
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      GroceryStoreReview(ingredient: ingredient, watches: watches),
    ));
  }

  Widget _storeButton(String ingredient) => IconButton(
    tooltip: 'Check stores for $ingredient',
    icon: const Icon(Icons.storefront_outlined),
    onPressed: () => _checkStores(ingredient),
  );

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final last = widget.monday.add(const Duration(days: 6));
    return Scaffold(
      appBar: AppBar(title: const Text('Grocery checklist')),
      body: FutureBuilder<GroceryWeek>(
        future: _items,
        builder: (context, snapshot) {
          final result = snapshot.data;
          final copyText = result == null || snapshot.connectionState != ConnectionState.done
              ? '' : remainingGroceryText(result, skip: _inPantry.keys.toSet());
          final skipped = (result?.lines ?? const <GroceryLine>[])
              .where((line) => !line.checked && _inPantry.containsKey(line.key)).length;
          final lines = result?.lines ?? const <GroceryLine>[];
          final extras = result?.extras ?? const <GroceryExtra>[];
          final count = lines.length + extras.length;
          final checked = lines.where((item) => item.checked).length
              + extras.where((item) => item.checked).length;
          final query = _search.text.trim().toLowerCase();
          final terms = query.isEmpty ? const <String>[] : query.split(_whitespace);
          bool matches(String label, bool checked) =>
              (!_hideChecked || !checked) && terms.every(label.toLowerCase().contains);
          final visibleLines = lines.where((item) => matches(item.text, item.checked));
          final visibleExtras = extras.where((item) => matches(item.text, item.checked));
          final allHidden = _hideChecked && count > 0 && checked == count;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('${dates.formatShortDate(widget.monday)} to ${dates.formatShortDate(last)}',
                  style: Theme.of(context).textTheme.titleLarge),
              const Text('Amounts are kept as written. Repeated lines show the number of uses. Ingredients found in your pantry are listed last; check the amount you have.'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addManual,
                    icon: const Icon(Icons.add),
                    label: const Text('Add grocery'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addRestock,
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('Pick from pantry'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || copyText.isEmpty ? null : () => _copyRemaining(copyText),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('Copy remaining groceries'),
                  ),
                ],
              ),
              if (_busy || snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator(),
              if (snapshot.hasError) ...[
                const Text('Could not read planned ingredients.'),
                TextButton(onPressed: _reload, child: const Text('Retry')),
              ] else if (result != null) ...[
                if (count > 0 || _search.text.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Find groceries',
                      prefixIcon: const Icon(Icons.search),
                      helperText: terms.isEmpty ? null : 'Copy still includes all unchecked items not found in your pantry.',
                      suffixIcon: _search.text.isEmpty ? null : IconButton(
                        tooltip: 'Clear grocery search',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _search.clear();
                          setState(() {});
                        },
                      ),
                    ),
                  ),
                ],
                if (count > 0) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      label: const Text('Hide checked items'),
                      selected: _hideChecked,
                      onSelected: _busy ? null : (hide) => setState(() => _hideChecked = hide),
                    ),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text('$checked of $count checked'),
                  ),
                  if (skipped > 0)
                    Text('Copy leaves out $skipped ${skipped == 1 ? 'item' : 'items'} found in your pantry.'),
                  if (terms.isNotEmpty && visibleLines.isEmpty && visibleExtras.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_hideChecked ? 'No unchecked groceries match.' : 'No groceries match.'),
                    )
                  else if (allHidden)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('All listed groceries are checked. Turn off the filter to see them.'),
                    ),
                ],
                if (visibleExtras.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Extra groceries', style: Theme.of(context).textTheme.titleMedium),
                  for (final item in visibleExtras)
                    Row(
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            key: ValueKey('extra-${item.id}'),
                            title: Text(item.text),
                            subtitle: Text(item.fromPantry ? 'Pantry restock' : 'Added by hand'),
                            contentPadding: EdgeInsets.zero,
                            value: item.checked,
                            onChanged: _busy ? null : (checked) => _change(() async {
                              await widget.store.checkExtra(widget.monday, item.id, checked == true);
                              return null;
                            }),
                          ),
                        ),
                        _storeButton(item.text),
                        IconButton(
                          tooltip: 'Remove ${item.text} from checklist',
                          icon: const Icon(Icons.close),
                          onPressed: _busy ? null : () => _change(() async {
                            await widget.store.removeExtra(widget.monday, item.id);
                            return null;
                          }),
                        ),
                      ],
                    ),
                ],
                if (visibleExtras.isNotEmpty && visibleLines.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('From planned meals', style: Theme.of(context).textTheme.titleMedium),
                ],
                if (result.unavailableMeals != 0)
                  Text('${result.unavailableMeals} planned meals are missing a recipe.'),
                if (result.mealsWithoutIngredients != 0)
                  Text('${result.mealsWithoutIngredients} planned meals list no ingredients.'),
                if (lines.isEmpty && !allHidden)
                  const Text('No ingredients yet. Schedule a recipe with ingredients in Planner.'),
                if (visibleLines.isNotEmpty) ...[
                  for (final item in visibleLines.where((line) => !_inPantry.containsKey(line.key)))
                    _lineRow(item),
                  if (visibleLines.any((line) => _inPantry.containsKey(line.key))) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text('Probably in your pantry', style: Theme.of(context).textTheme.titleMedium),
                    ),
                    for (final item in visibleLines.where((line) => _inPantry.containsKey(line.key)))
                      _lineRow(item),
                  ],
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ManualGroceryDialog extends StatefulWidget {
  const _ManualGroceryDialog();

  @override
  State<_ManualGroceryDialog> createState() => _ManualGroceryDialogState();
}

class _ManualGroceryDialogState extends State<_ManualGroceryDialog> {
  String _text = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a grocery item'),
    content: TextField(
      autofocus: true,
      maxLength: GroceryChecklistStore.maxManualLength,
      decoration: const InputDecoration(labelText: 'Item and amount'),
      onChanged: (text) => setState(() => _text = text.trim()),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _text.isEmpty ? null : () => Navigator.pop(context, _text),
        child: const Text('Add to checklist'),
      ),
    ],
  );
}

class _RestockDialog extends StatefulWidget {
  const _RestockDialog({required this.store});
  final GroceryChecklistStore store;

  @override
  State<_RestockDialog> createState() => _RestockDialogState();
}

class _RestockDialogState extends State<_RestockDialog> {
  late final _products = widget.store.restockChoices();
  final _selected = <int, GroceryRestock>{};
  String _query = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Pick pantry entries at zero'),
    content: SizedBox(
      width: 420,
      height: MediaQuery.sizeOf(context).height * .40,
      child: FutureBuilder<List<GroceryRestock>>(
        future: _products,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('Could not read the pantry.');
          final products = snapshot.data;
          if (products == null) return const Center(child: CircularProgressIndicator());
          if (products.isEmpty) return const Text('No pantry entries are at zero stock.');
          final visible = products.where((item) =>
              GroceryChecklistStore.restockLabel(item).toLowerCase().contains(_query)).toList();
          return Column(
            children: [
              const Text('Only selected entries are added. Pantry quantities won’t change.'),
              TextField(
                decoration: const InputDecoration(labelText: 'Find an out-of-stock entry'),
                onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
              ),
              Expanded(
                child: visible.isEmpty
                    ? const Center(child: Text('No entries match.'))
                    : ListView.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final item = visible[index];
                          return CheckboxListTile(
                            title: Text(GroceryChecklistStore.restockLabel(item)),
                            contentPadding: EdgeInsets.zero,
                            value: _selected.containsKey(item.id),
                            onChanged: _selected.length >= GroceryChecklistStore.maxRestockBatch &&
                                    !_selected.containsKey(item.id)
                                ? null : (checked) => setState(() {
                                      if (checked == true) {
                                        _selected[item.id] = item;
                                      } else {
                                        _selected.remove(item.id);
                                      }
                                    }),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _selected.isEmpty ? null :
            () => Navigator.pop(context, _selected.values.toList()),
        child: const Text('Add selected to checklist'),
      ),
    ],
  );
}
