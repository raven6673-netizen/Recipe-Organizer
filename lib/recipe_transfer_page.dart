import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' show FilePicker;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'local_households.dart';
import 'recipe_transfer.dart';

class RecipeTransferIO {
  const RecipeTransferIO();

  Future<Uint8List?> open() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Recipe transfer JSON', extensions: ['json'],
        mimeTypes: ['application/json', 'text/plain', 'application/octet-stream']),
    ]);
    if (file == null) return null;
    return RecipeTransferFile.readBounded(file.openRead());
  }

  Future<bool> save(Uint8List bytes) async {
    const name = RecipeTransferFile.fileName;
    if (Platform.isAndroid) {
      // Android's document picker writes only to the location the user chooses.
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: 'Save recipe transfer file',
        fileName: name,
        bytes: bytes,
      );
      return saved != null;
    }
    final location = await getSaveLocation(suggestedName: name);
    if (location == null) return false;
    await XFile.fromData(bytes, mimeType: 'application/json', name: name)
        .saveTo(location.path);
    return true;
  }
}

class RecipeTransferPage extends StatefulWidget {
  const RecipeTransferPage({
    super.key, required this.households, this.store, this.files = const RecipeTransferIO(),
  });

  final LocalHouseholds households;
  final RecipeTransferStore? store;
  final RecipeTransferIO files;

  @override
  State<RecipeTransferPage> createState() => _RecipeTransferPageState();
}

class _RecipeTransferPageState extends State<RecipeTransferPage> {
  late final _household = widget.households.active;
  late final _store = widget.store ?? RecipeTransferStore(widget.households);
  Future<TransferCatalog>? _catalog;
  final _selected = <String>{};
  String? _status;
  bool _busy = false;

  void _load() => setState(() {
    _selected.clear();
    _status = null;
    _catalog = _store.catalog(_household);
  });

  Future<bool> _review(List<TransferRecipe> recipes, {required bool importing}) async =>
      await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => _TransferReview(
          recipes: recipes, importing: importing, household: _household.name,
        ),
      )) == true;

  Future<void> _export(List<TransferCandidate> catalog) async {
    if (_busy || _selected.isEmpty) return;
    final reviewed = catalog.where((value) => _selected.contains(value.id)).toList();
    final approved = await _review(reviewed.map((item) => item.recipe).toList(), importing: false);
    if (!mounted || !approved) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final file = await _store.prepareExport(_household, reviewed);
      if (!mounted) return;
      final saved = await widget.files.save(file);
      if (mounted && saved) {
        setState(() {
          _selected.clear();
          _status = 'Recipe transfer file saved.';
        });
      }
    } on FormatException {
      if (mounted) setState(() => _status = 'File too large. Select fewer recipes.');
    } catch (_) {
      if (mounted) setState(() => _status = 'File not saved. Reload the cookbook and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final bytes = await widget.files.open();
      if (!mounted || bytes == null) return;
      final reviewed = Uint8List.fromList(bytes);
      final recipes = RecipeTransferFile.decode(reviewed);
      final approved = await _review(recipes, importing: true);
      if (!mounted || !approved) return;
      final result = await _store.importReviewed(_household, reviewed);
      if (!mounted) return;
      setState(() {
        _status = 'Added ${result.added}. Skipped ${result.skipped} already present or previously imported.';
        _selected.clear();
        if (_catalog != null) _catalog = _store.catalog(_household);
      });
    } on FormatException {
      if (mounted) {
        setState(() => _status =
            'This isn’t a supported recipe transfer file, or it exceeds the limits. Nothing was imported.');
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Nothing was imported. Try reopening the file.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Recipe transfer files')),
      body: FutureBuilder<TransferCatalog>(
        future: _catalog,
        builder: (context, snapshot) {
          final catalog = snapshot.data;
          final recipes = catalog?.recipes ?? const <TransferCandidate>[];
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Active household: ${_household.name}'),
              const Text('Move recipes between devices using a text-only file. The app does not upload it. Anyone with the file can read it.'),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : _import,
                child: const Text('Open recipe transfer file'),
              ),
              if (_catalog == null)
                FilledButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('Choose recipes to export'),
                )
              else if (snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator()
              else if (snapshot.hasError)
                TextButton(onPressed: _busy ? null : _load, child: const Text('Retry cookbook'))
              else if (catalog != null) ...[
                if (catalog.unavailable != 0)
                  Text('${catalog.unavailable} recipes exceed the supported text limits.'),
                if (recipes.isEmpty) const Text('No recipes available to export.'),
                if (recipes.isNotEmpty) ...[
                  Text('${_selected.length} selected. Choose up to ${RecipeTransferFile.maxRecipes}.'),
                  for (final item in recipes)
                    CheckboxListTile(
                      key: ValueKey(item.id),
                      title: Text(item.recipe.title),
                      value: _selected.contains(item.id),
                      onChanged: _busy || (_selected.length >= RecipeTransferFile.maxRecipes &&
                          !_selected.contains(item.id))
                          ? null : (checked) => setState(() {
                            if (checked == true) {
                              _selected.add(item.id);
                            } else {
                              _selected.remove(item.id);
                            }
                          }),
                    ),
                  FilledButton(
                    onPressed: _busy || _selected.isEmpty ? null : () => _export(recipes),
                    child: const Text('Review export'),
                  ),
                  TextButton(onPressed: _busy ? null : _load, child: const Text('Reload cookbook')),
                ],
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_status case final status?)
                Semantics(liveRegion: true, child: Text(status)),
            ],
          );
        },
      ),
    ),
  );
}

class _TransferReview extends StatelessWidget {
  const _TransferReview({
    required this.recipes, required this.importing, required this.household,
  });

  final List<TransferRecipe> recipes;
  final bool importing;
  final String household;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(importing ? 'Review import' : 'Review recipe file')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(importing ? 'Import to: $household' : 'Export from: $household'),
        Text(importing
            ? 'Recipes in this file are unverified. Import adds only these titles, ingredients, and steps and never replaces an existing recipe.'
            : 'Only the titles, ingredients, and steps shown here go in the file. Photos, PDFs, notes, timings, and household settings are excluded.'),
        for (final recipe in recipes)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(recipe.title, style: Theme.of(context).textTheme.titleMedium),
                  const Text('Ingredients'),
                  for (final line in recipe.ingredients) Text(line),
                  const Text('Steps'),
                  for (final line in recipe.steps) Text(line),
                ],
              ),
            ),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(importing ? 'Import these recipes' : 'Save recipe transfer file'),
        ),
      ],
    ),
  );
}
