import 'live_text_scan_page.dart';
import 'recipe_lines.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:convert';
import 'dart:typed_data';
import 'package:printing/printing.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:file_selector/file_selector.dart';
import 'package:image_picker/image_picker.dart' as camera;
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'base64_image_cache.dart';
import 'dietary_preferences.dart';
import 'local_households.dart';
import 'dietary_symbols.dart';
import 'dietary_watch.dart';
import 'recipe_database.dart';
import 'recipe_cook_estimate.dart';
import 'recipe_cook_page.dart';
import 'ingredient.dart';
import 'pantry_database.dart';
import 'pantry_cooked_update.dart';
import 'pantry_recipe_match.dart';
import 'recipe_pdf.dart';
import 'recipe_lookup.dart';
import 'recipe_pdf_reading_order.dart';
import 'recipe_pdf_text_layer.dart';
import 'recipe_ocr_cleanup.dart';
import 'recipe_scan_review.dart';
import 'package:recipe_handwriting/recipe_handwriting.dart';
import 'website_recipe_import.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Recipe {
  const Recipe({required this.id, required this.title, required this.ingredients, required this.steps, this.favorite = false, this.servings = 0, this.prepMinutes = 0, this.cookMinutes = 0, this.category = '', this.notes = '', this.photoBase64 = '', this.originalSource = '', this.sourceImageBase64 = '', this.sourceImageExtraBase64 = const [], this.sourceImageQuarterTurns = const [], this.sourcePdfBase64 = ''});
  final String id, title;
  final List<String> ingredients, steps;
  final bool favorite;
  final int servings, prepMinutes, cookMinutes;
  final String category, notes, photoBase64, originalSource, sourceImageBase64, sourcePdfBase64;
  final List<String> sourceImageExtraBase64;
  final List<int> sourceImageQuarterTurns;
  List<String> get sourceScanPages => [if (sourceImageBase64.isNotEmpty) sourceImageBase64, ...sourceImageExtraBase64];
  Map<String, Object> toJson() => {'id': id, 'title': title, 'ingredients': ingredients, 'steps': steps, 'favorite': favorite, 'servings': servings, 'prepMinutes': prepMinutes, 'cookMinutes': cookMinutes, 'category': category, 'notes': notes, 'photoBase64': photoBase64, 'originalSource': originalSource, 'sourceImageBase64': sourceImageBase64, 'sourceImageExtraBase64': sourceImageExtraBase64, 'sourceImageQuarterTurns': sourceImageQuarterTurns, 'sourcePdfBase64': sourcePdfBase64};
  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(id: json['id'] as String, title: json['title'] as String, ingredients: List<String>.from(json['ingredients'] as List), steps: List<String>.from(json['steps'] as List), favorite: json['favorite'] as bool, servings: json['servings'] as int? ?? 0, prepMinutes: json['prepMinutes'] as int? ?? 0, cookMinutes: json['cookMinutes'] as int? ?? 0, category: json['category'] as String? ?? '', notes: json['notes'] as String? ?? '', photoBase64: json['photoBase64'] as String? ?? '', originalSource: json['originalSource'] as String? ?? '', sourceImageBase64: json['sourceImageBase64'] as String? ?? '', sourceImageExtraBase64: List<String>.from(json['sourceImageExtraBase64'] as List? ?? const []), sourceImageQuarterTurns: List<int>.from(json['sourceImageQuarterTurns'] as List? ?? const []), sourcePdfBase64: json['sourcePdfBase64'] as String? ?? '');
  Recipe toggleFavorite() => Recipe(id: id, title: title, ingredients: ingredients, steps: steps, favorite: !favorite, servings: servings, prepMinutes: prepMinutes, cookMinutes: cookMinutes, category: category, notes: notes, photoBase64: photoBase64, originalSource: originalSource, sourceImageBase64: sourceImageBase64, sourceImageExtraBase64: sourceImageExtraBase64, sourceImageQuarterTurns: sourceImageQuarterTurns, sourcePdfBase64: sourcePdfBase64);
}

/// Shows a base64 attachment without decoding it again on every rebuild.
Widget _base64Image(String base64, {required double height, required String unavailable, int? cacheWidth}) {
  final bytes = Base64ImageCache.shared.bytes(base64);
  if (bytes == null) return Text(unavailable);
  return Image.memory(bytes, height: height, cacheWidth: cacheWidth, fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Text(unavailable));
}

class RecipePdfSource {
  static String encode(List<int> bytes) {
    const header = [37, 80, 68, 70, 45];
    if (bytes.length < header.length || bytes.length > 10 * 1024 * 1024 ||
        List.generate(header.length, (i) => bytes[i] == header[i]).contains(false)) {
      throw const FormatException('Invalid PDF header or size');
    }
    return base64Encode(bytes);
  }
}

class RecipeTextDraft {
  const RecipeTextDraft(this.ingredients, this.steps, {this.title});
  final List<String> ingredients, steps;
  final String? title;
  static String decodeSource(List<int> bytes) {
    if (bytes.length > 400000) throw const FormatException('File too large');
    final original = utf8.decode(bytes);
    if (original.length > 100000 || original.trim().isEmpty) throw const FormatException('Invalid text length');
    return original;
  }
  factory RecipeTextDraft.parse(String source) {
    final ingredients = <String>[], steps = <String>[];
    var section = 0;
    var sawRecipeHeading = false;
    String? firstLine, explicitTitle;
    for (final raw in source.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final lower = line.replaceFirst(RegExp(r'^#{1,6}\s+'), '').trim().toLowerCase();
      final heading = lower.endsWith(':') ? lower.substring(0, lower.length - 1) : lower;
      if (heading == 'ingredients') { section = 1; sawRecipeHeading = true; continue; }
      if (['instructions','steps','directions','method','preparation'].contains(heading)) { section = 2; sawRecipeHeading = true; continue; }
      if (['notes','tips','nutrition','servings','equipment'].contains(heading)) { section = 0; continue; }
      if (!sawRecipeHeading) {
        final labeled = RegExp(r'^(?:recipe name|title)\s*:\s*(.+)$', caseSensitive: false).firstMatch(line);
        if (labeled != null) {
          final candidate = labeled.group(1)!.trim();
          if (_plausibleTitle(candidate)) explicitTitle ??= candidate;
        } else if (firstLine == null && !['recipe', 'recipe card', 'recipes'].contains(heading)) {
          firstLine = line.replaceFirst(RegExp(r'^#{1,6}\s+'), '').trim();
        }
      }
      if (section == 1 && RecipeLines.ingredient(line).isNotEmpty) ingredients.add(RecipeLines.ingredient(line));
      if (section == 2 && RecipeLines.step(line).isNotEmpty) steps.add(RecipeLines.step(line));
    }
    final candidate = explicitTitle ?? firstLine;
    final useTitle = (ingredients.isNotEmpty || steps.isNotEmpty) && candidate != null &&
        _plausibleTitle(candidate);
    return RecipeTextDraft(ingredients, steps, title: useTitle ? candidate : null);
  }

  static bool _plausibleTitle(String line) {
    if (line.length < 2 || line.length > 120 || line.split(RegExp(r'\s+')).length > 16) return false;
    return !RegExp(
      r'^(?:[-*•]|\d|page\b|https?://|www\.|about\s+\d|(?:serves|servings|yield|prep(?:aration)?(?: time)?|cook(?:ing)?(?: time)?|total(?: time)?|by)\s*[:\d])|[.!?;:]$',
      caseSensitive: false,
    ).hasMatch(line);
  }
}

class RecipeStore {
  const RecipeStore({this.householdId = 0});

  static const key = 'cookbook_v1';
  static RecipeDatabase? testDatabase;
  static final _opening = <int, Future<RecipeDatabase>>{};
  final int householdId;

  Future<RecipeDatabase> database() async {
    final override = testDatabase;
    if (householdId == 0 && override != null) return override;
    if (HouseholdStorage.usingTestDirectory) return _open();
    final pending = _opening.putIfAbsent(householdId, _open);
    try {
      return await pending;
    } catch (_) {
      if (identical(_opening[householdId], pending)) {
        _opening.remove(householdId);
      }
      rethrow;
    }
  }

  Future<RecipeDatabase> _open() async {
    final dir = await HouseholdStorage.directory(householdId);
    final db = RecipeDatabase(sqlite3.open('${dir.path}${Platform.pathSeparator}cookbook.sqlite'));
    try {
      if (householdId == 0) {
        final prefs = await SharedPreferences.getInstance();
        db.migrate(prefs.getString(key));
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }
  Future<List<Recipe>> load({bool deleted = false}) async => (await database()).load(deleted: deleted).map(Recipe.fromJson).toList();
  Future<void> save(List<Recipe> recipes) async => (await database()).save(recipes.map((r) => r.toJson()).toList());
  Future<void> upsert(Recipe recipe) async => (await database()).upsert(recipe.toJson());
  Future<void> delete(String id) async => (await database()).delete(id);
  Future<void> restore(String id) async => (await database()).restore(id);
}

class Cookbook extends StatefulWidget {
  const Cookbook({super.key, this.householdId = 0});
  final int householdId;
  @override
  State<Cookbook> createState() => _CookbookState();
}

class _CookbookState extends State<Cookbook> {
  late final store = RecipeStore(householdId: widget.householdId);
  List<Recipe> recipes = [];
  String query = '';
  bool loading = true, busy = false, failed = false, favoritesOnly = false;
  @override
  void initState() {
    super.initState();
    load();
  }
  Future<void> load() async {
    try {
      final result = await store.load();
      if (mounted) setState(() { recipes = result; loading = false; failed = false; });
    } catch (_) {
      if (mounted) setState(() { loading = false; failed = true; });
    }
  }
  /// Writes only the changed recipe, then updates the in-memory list.
  Future<bool> _persist(Future<void> Function() write, List<Recipe> Function() next) async {
    if (busy || failed) return false;
    setState(() => busy = true);
    try {
      await write();
      if (mounted) setState(() => recipes = next());
      return true;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save recipes. Please retry.')));
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Future<void> edit([Recipe? old]) async {
    final result = await Navigator.of(context).push<Recipe>(MaterialPageRoute(builder: (_) => RecipeEditor(recipe: old)));
    if (!mounted || result == null) return;
    await _saveRecipe(result);
  }
  Future<bool> _saveRecipe(Recipe updated) => _persist(() => store.upsert(updated), () {
    final exists = recipes.any((recipe) => recipe.id == updated.id);
    return [
      for (final recipe in recipes) recipe.id == updated.id ? updated : recipe,
      if (!exists) updated,
    ];
  });
  Future<void> _openCard(Recipe recipe) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => RecipeCardPage(recipe: recipe, save: _saveRecipe,
          openPantry: () => PantryStore.open(householdId: widget.householdId),
          cookingDatabase: store.database),
    ));
  }
  Future<void> recover() async {
    setState(() => busy = true);
    try {
      final deleted = await store.load(deleted: true);
      if (!mounted) return;
      final id = await showDialog<String>(context: context, builder: (context) => SimpleDialog(title: const Text('Recently deleted'), children: [
        if (deleted.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No deleted recipes')),
        for (final recipe in deleted) SimpleDialogOption(onPressed: () => Navigator.pop(context, recipe.id), child: Text('Restore ${recipe.title}')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ]));
      if (id != null) { await store.restore(id); await load(); }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to recover recipe.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Future<void> remove(Recipe recipe) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(title: const Text('Delete recipe?'), content: Text('Remove ${recipe.title} from this cookbook?'), actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete'))]));
    if (mounted && confirmed == true) {
      await _persist(() => store.delete(recipe.id), () => recipes.where((r) => r.id != recipe.id).toList());
    }
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (failed) return Column(children: [const Text('Unable to read your cookbook. Existing data has not been replaced.'), TextButton(onPressed: load, child: const Text('Retry'))]);
    final watches = DietaryScope.selection(context);
    final visible = recipes.where((r) => (!favoritesOnly || r.favorite) && (r.title.toLowerCase().contains(query.toLowerCase()) || r.ingredients.any((i) => i.toLowerCase().contains(query.toLowerCase()))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(onPressed: busy ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('New recipe')),
      OutlinedButton.icon(
        onPressed: busy ? null : () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => _CookFromPantryPage(
            householdId: widget.householdId, recipes: () => recipes, openRecipe: _openCard,
          )),
        ),
        icon: const Icon(Icons.kitchen_outlined),
        label: const Text('Cook from pantry'),
      ),
      TextButton(onPressed: busy ? null : recover, child: const Text('Recently deleted')),
      const SizedBox(height: 16),
      TextField(decoration: const InputDecoration(labelText: 'Search recipes', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => query = v)),
      FilterChip(label: const Text('Favorites'), selected: favoritesOnly, onSelected: (v) => setState(() => favoritesOnly = v)),
      if (visible.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No recipes found. Add a family favorite to get started.')),
      for (final r in visible) Card(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
        title: Text(r.title), subtitle: Text('${r.ingredients.length} ingredients · ${r.steps.length} steps'),
        onTap: busy ? null : () => _openCard(r),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(tooltip: 'Scale recipe', onPressed: busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecipeScale(recipe: r))), icon: const Icon(Icons.calculate_outlined)), IconButton(tooltip: 'Delete recipe', onPressed: busy ? null : () => remove(r), icon: const Icon(Icons.delete_outline)), IconButton(tooltip: 'Toggle favorite', onPressed: busy ? null : () => _saveRecipe(r.toggleFavorite()), icon: Icon(r.favorite ? Icons.favorite : Icons.favorite_border))]),
          ),
          if (watches.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: DietaryBadges(checks: _recipeChecks(watches, r)
                  .where((check) => check.status != DietaryStatus.unknown)),
            ),
        ],
      )),
    ]);
  }
}

/// "3 of 5 ingredients on hand · 1 more in your pantry, check the amount".
String _pantrySummary(_PantrySuggestion match) {
  if (match.ready) return 'All ingredients on hand';
  final found = match.ingredients.length - match.onHand - match.missing;
  final onHand = '${match.onHand} of ${match.ingredients.length} ingredients on hand';
  if (found == 0) return onHand;
  return '$onHand · $found more in your pantry, check the '
      '${found == 1 ? 'amount' : 'amounts'}';
}

class _PantrySuggestion {
  _PantrySuggestion(this.recipe, this.ingredients)
      : onHand = ingredients.where((item) => item.status == PantryIngredientStatus.onHand).length,
        missing = ingredients.where((item) => item.status == PantryIngredientStatus.missing).length;

  final Recipe recipe;
  final List<PantryIngredientMatch> ingredients;
  final int onHand, missing;

  bool get ready => onHand == ingredients.length;
  double get coverage => onHand / ingredients.length;
}

class _CookFromPantryPage extends StatefulWidget {
  const _CookFromPantryPage({
    required this.householdId, required this.recipes, required this.openRecipe,
  });

  final int householdId;
  final List<Recipe> Function() recipes;
  final Future<void> Function(Recipe) openRecipe;

  @override
  State<_CookFromPantryPage> createState() => _CookFromPantryPageState();
}

typedef _PantrySuggestions = ({List<_PantrySuggestion> matches, String lookupPrompt});

class _CookFromPantryPageState extends State<_CookFromPantryPage> {
  late var _suggestions = _load();

  Future<_PantrySuggestions> _load() async {
    final pantry = await PantryStore.open(householdId: widget.householdId);
    final stock = pantry.load();
    final today = DateTime.now();
    final matcher = PantryRecipeMatcher(stock, today);
    final results = [
      for (final recipe in widget.recipes())
        _PantrySuggestion(recipe, matcher.match(recipe.ingredients)),
    ].where((result) => result.missing < result.ingredients.length).toList();
    results.sort((a, b) {
      final coverage = b.coverage.compareTo(a.coverage);
      if (coverage != 0) return coverage;
      final missing = a.missing.compareTo(b.missing);
      return missing != 0 ? missing : a.recipe.title.compareTo(b.recipe.title);
    });
    return (
      matches: results,
      lookupPrompt: recipeLookupPrompt([
        for (final item in stock)
          if (PantryRecipeMatcher.isOnHand(item, today)) item.name,
      ]),
    );
  }

  String _statusLabel(PantryIngredientStatus status) => switch (status) {
    PantryIngredientStatus.onHand => 'On hand',
    PantryIngredientStatus.checkAmount => 'Check amount',
    PantryIngredientStatus.needMore => 'Need more',
    PantryIngredientStatus.missing => 'Missing',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cook from pantry')),
    body: SafeArea(
      child: FutureBuilder<_PantrySuggestions>(
        future: _suggestions,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Could not load your pantry.'),
                TextButton(
                  onPressed: () => setState(() => _suggestions = _load()),
                  child: const Text('Retry'),
                ),
              ],
            ));
          }
          final result = snapshot.data;
          if (result == null) return const Center(child: CircularProgressIndicator());
          final suggestions = result.matches;
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: suggestions.isEmpty ? 2 : suggestions.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: OutlinedButton.icon(
                    onPressed: () => openRecipeLookup(context, result.lookupPrompt),
                    icon: const Icon(Icons.search),
                    label: const Text('Look up recipes with AI'),
                  ),
                );
              }
              if (suggestions.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No saved recipes match the ingredients in this pantry yet.'),
                );
              }
              final match = suggestions[index - 1];
              final watches = DietaryScope.selection(context);
              return Card(child: ExpansionTile(
                title: Text(match.recipe.title),
                subtitle: Text(_pantrySummary(match)),
                children: [
                  if (watches.isNotEmpty)
                    DietaryBadges(checks: _recipeChecks(watches, match.recipe)
                        .where((check) => check.status != DietaryStatus.unknown)),
                  for (final ingredient in match.ingredients)
                    ListTile(
                      title: Text(ingredient.ingredient),
                      subtitle: Text(_statusLabel(ingredient.status)),
                    ),
                  TextButton(
                    onPressed: () async {
                      await widget.openRecipe(match.recipe);
                      if (mounted) setState(() => _suggestions = _load());
                    },
                    child: const Text('Open recipe'),
                  ),
                ],
              ));
            },
          );
        },
      ),
    ),
  );
}

Iterable<DietaryCheck> _recipeChecks(Set<DietaryWatch> watches, Recipe recipe) =>
    watches.map((watch) => DietaryCheck.fromRecipe(watch, recipe.ingredients));

/// A read-only card for cooking. Editing is a separate, explicit action.
class RecipeCardPage extends StatefulWidget {
  const RecipeCardPage({super.key, required this.recipe, this.save, this.cookingDatabase, this.openPantry});
  final Recipe recipe;
  final Future<bool> Function(Recipe)? save;
  final Future<RecipeDatabase> Function()? cookingDatabase;
  /// When given, finishing cooking offers to lower used pantry items.
  final Future<PantryDatabase> Function()? openPantry;

  @override
  State<RecipeCardPage> createState() => _RecipeCardPageState();
}

class _RecipeCardPageState extends State<RecipeCardPage> {
  late Recipe _recipe = widget.recipe;
  bool _saving = false, _cookingOpen = false;
  late Future<({RecipeDatabase? db, int? step})> _progress = _loadProgress(_recipe);

  Future<({RecipeDatabase? db, int? step})> _loadProgress(Recipe recipe) async {
    final open = widget.cookingDatabase;
    if (open == null || !recipe.steps.any((s) => s.trim().isNotEmpty)) {
      return (db: null, step: null);
    }
    try {
      final db = await open();
      final revision = RecipeDatabase.cookingRevision(recipe.ingredients, recipe.steps);
      final count = recipe.steps.where((s) => s.trim().isNotEmpty).length;
      return (db: db, step: db.cookingStep(recipe.id, revision, count));
    } catch (_) {
      return (db: null, step: null);
    }
  }

  Future<void> _cook(Recipe recipe, RecipeDatabase? db, int? step, {bool restart = false}) async {
    if (_cookingOpen || _saving) return;
    final revision = RecipeDatabase.cookingRevision(recipe.ingredients, recipe.steps);
    bool saveStep(int? next) => db?.setCookingStep(recipe.id, revision, next) ?? false;
    if (restart) {
      var cleared = false;
      try {
        cleared = saveStep(null);
      } catch (_) {
        // A temporary storage failure must not discard the original bookmark.
      }
      if (!cleared) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Couldn’t clear saved progress. Try again.'),
        ));
        return;
      }
    }
    setState(() => _cookingOpen = true);
    var finished = false;
    try {
      finished = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => RecipeCookPage(
          title: recipe.title, steps: recipe.steps, ingredients: recipe.ingredients,
          initialStep: step ?? 0,
          saveStep: widget.cookingDatabase == null ? null : saveStep,
        ),
      )) == true;
    } finally {
      if (mounted) {
        setState(() {
          _cookingOpen = false;
          _progress = _loadProgress(_recipe);
        });
      }
    }
    // After the card is usable again, so a slow pantry never holds it up.
    final openPantry = widget.openPantry;
    if (finished && openPantry != null && mounted) {
      await offerPantryUpdate(context, ingredients: recipe.ingredients, openPantry: openPantry);
    }
  }

  Future<void> _edit() async {
    final save = widget.save;
    if (save == null) return;
    final updated = await Navigator.of(context).push<Recipe>(
      MaterialPageRoute(builder: (_) => RecipeEditor(recipe: _recipe)),
    );
    if (!mounted || updated == null) return;
    setState(() => _saving = true);
    try {
      if (await save(updated) && mounted) {
        setState(() {
          _recipe = updated;
          _progress = _loadProgress(updated);
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget? _cover() {
    final bytes = Base64ImageCache.shared.bytes(_recipe.photoBase64);
    if (bytes == null) return null;
    return Image.memory(bytes, height: 220,
        width: double.infinity, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Text('Cover photo unavailable'));
  }

  Widget _section(BuildContext context, String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: 8),
        ...children,
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cover = _cover();
    final recipe = _recipe;
    final watches = DietaryScope.selection(context);
    final cookEstimate = RecipeCookEstimate.fromSteps(recipe.steps);
    final details = [
      if (recipe.servings > 0) '${recipe.servings} servings',
      if (recipe.prepMinutes > 0) 'Prep: ${recipe.prepMinutes} min',
      if (recipe.cookMinutes > 0) 'Cook: ${recipe.cookMinutes} min',
      if (recipe.category.isNotEmpty) recipe.category,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Recipe card'), actions: [
        if (DietaryScope.watch(context) != null)
          IconButton(
            tooltip: 'Allergen preferences',
            icon: const Icon(Icons.tune),
            onPressed: () => DietaryScope.open(context),
          ),
        if (widget.save != null)
          TextButton.icon(onPressed: _saving ? null : _edit,
              icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
      ]),
      body: SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (cover != null) ClipRRect(borderRadius: BorderRadius.circular(12), child: cover),
            const SizedBox(height: 8),
            Semantics(header: true, child: SelectableText(recipe.title,
                style: Theme.of(context).textTheme.headlineMedium)),
            if (details.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(details.join(' · '))),
            if (cookEstimate != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(cookEstimate.summary)),
            Wrap(spacing: 8, children: [
              if (recipe.steps.any((line) => line.trim().isNotEmpty))
                FutureBuilder<({RecipeDatabase? db, int? step})>(
                  future: _progress,
                  builder: (context, snapshot) {
                    final ready = snapshot.connectionState == ConnectionState.done;
                    final progress = ready ? snapshot.data : null;
                    final step = progress?.step;
                    return Wrap(spacing: 8, children: [
                      FilledButton.icon(
                        onPressed: ready && !_cookingOpen && !_saving
                            ? () => _cook(recipe, progress?.db, step) : null,
                        icon: const Icon(Icons.restaurant_outlined),
                        label: Text(step == null ? 'Start cooking' : 'Resume cooking: step ${step + 1}'),
                      ),
                      if (step != null)
                        TextButton(
                          onPressed: _cookingOpen || _saving ? null
                              : () => _cook(recipe, progress?.db, null, restart: true),
                          child: const Text('Start over'),
                        ),
                    ]);
                  },
                ),
              TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RecipeScale(recipe: recipe))),
                  icon: const Icon(Icons.calculate_outlined), label: const Text('Scale recipe')),
              TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RecipePdfScreen(recipe: recipe))),
                  icon: const Icon(Icons.picture_as_pdf_outlined), label: const Text('Printable card')),
            ]),
            _section(context, 'Ingredients', [
              if (recipe.ingredients.isEmpty) const Text('No ingredients added.'),
              for (final line in RecipeLines.ingredients(recipe.ingredients))
                Padding(padding: const EdgeInsets.symmetric(vertical: 4),
                    child: SelectableText('• $line')),
            ]),
            if (watches.isNotEmpty)
              _section(context, 'Allergens & sensitivities', [
                DietaryBadges(checks: _recipeChecks(watches, recipe)),
                const SizedBox(height: 8),
                const Text('Checks the recipe ingredient text only. Review every package and shared equipment.'),
              ]),
            _section(context, 'Instructions', [
              if (recipe.steps.isEmpty) const Text('No instructions added.'),
              for (final (index, line) in RecipeLines.steps(recipe.steps).indexed)
                Padding(padding: const EdgeInsets.symmetric(vertical: 6),
                    child: SelectableText('${index + 1}. $line')),
            ]),
            if (recipe.notes.isNotEmpty)
              _section(context, 'Notes', [SelectableText(recipe.notes)]),
          ]),
        )),
      )),
    );
  }
}

class RecipeEditor extends StatefulWidget {
  const RecipeEditor({super.key, this.recipe});
  final Recipe? recipe;
  @override
  State<RecipeEditor> createState() => _RecipeEditorState();
}
class _RecipeEditorState extends State<RecipeEditor> {
  final form = GlobalKey<FormState>();
  late final title = TextEditingController(text: widget.recipe?.title);
  late final ingredients = TextEditingController(text: widget.recipe?.ingredients.join('\n'));
  late final steps = TextEditingController(text: widget.recipe?.steps.join('\n'));
  late final servings = TextEditingController(text: '${widget.recipe?.servings ?? 0}');
  late final prep = TextEditingController(text: '${widget.recipe?.prepMinutes ?? 0}');
  late final cook = TextEditingController(text: '${widget.recipe?.cookMinutes ?? 0}');
  late final category = TextEditingController(text: widget.recipe?.category);
  late final notes = TextEditingController(text: widget.recipe?.notes);
  late final source = TextEditingController(text: widget.recipe?.originalSource);
  late String photoBase64 = widget.recipe?.photoBase64 ?? '';
  late final List<String> scanPages = widget.recipe?.sourceScanPages ?? [];
  late final List<int> scanTurns = List.generate(widget.recipe?.sourceScanPages.length ?? 0, (index) {
    final saved = widget.recipe?.sourceImageQuarterTurns ?? const <int>[];
    return index < saved.length ? saved[index] % 4 : 0;
  });
  static const maxScanPages = 6;
  static const maxImageBytes = 10 * 1024 * 1024;
  static const maxScanEncodedLength = 32 * 1024 * 1024;
  static const imageTypes = [XTypeGroup(label: 'Images', extensions: ['jpg', 'jpeg', 'png'], mimeTypes: ['image/jpeg', 'image/png'])];
  bool acquiringScans = false;

  Future<String> _readImage(XFile file) async {
    if (await file.length() > maxImageBytes) throw const FormatException('Photo too large');
    final bytes = await file.readAsBytes();
    if (bytes.length > maxImageBytes) throw const FormatException('Photo too large');
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 128, allowUpscaling: false);
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
    return base64Encode(bytes);
  }

  Future<void> pickPhoto() async {
    try {
      final file = await openFile(acceptedTypeGroups: imageTypes);
      if (file == null || !mounted) return;
      final encoded = await _readImage(file);
      if (mounted) setState(() => photoBase64 = encoded);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a readable image under 10 MB.')));
    }
  }

  Future<void> addScanPages({bool capture = false}) async {
    if (acquiringScans || recognizing || scanPages.length >= maxScanPages) return;
    setState(() => acquiringScans = true);
    try {
      final List<XFile> selected;
      String? livePhoto;
      if (capture && Platform.isAndroid) {
        // Held over the page, the camera takes the photo itself once the
        // picture is still and sharp: the handwriting and print readers
        // both read one photo, and a blurred one is their main source of
        // misreads.
        final live = await Navigator.of(context).push<LiveScanResult>(MaterialPageRoute(
          builder: (_) => const LiveTextScanPage(
            mode: LiveScanMode.steady,
            title: 'Photograph recipe page',
            hint: 'Hold the phone over the whole page in good light. The photo is taken by itself '
                'when the picture is steady and sharp.',
          ),
        ));
        if (live == null || !mounted) return;
        livePhoto = live.photoPath;
        if (live.usePhotoInstead) {
          final file = await camera.ImagePicker().pickImage(source: camera.ImageSource.camera);
          selected = file == null ? [] : [file];
        } else {
          selected = livePhoto == null ? [] : [XFile(livePhoto)];
        }
      } else if (capture) {
        final file = await camera.ImagePicker().pickImage(source: camera.ImageSource.camera);
        selected = file == null ? [] : [file];
      } else {
        selected = await openFiles(acceptedTypeGroups: imageTypes);
      }
      if (selected.isEmpty || !mounted) return;
      if (scanPages.length + selected.length > maxScanPages) {
        throw const FormatException('Too many scan pages');
      }
      final staged = <String>[];
      var length = scanPages.fold(0, (sum, page) => sum + page.length);
      for (final file in selected) {
        final data = await _readImage(file);
        length += data.length;
        if (length > maxScanEncodedLength) throw const FormatException('Scan images too large');
        staged.add(data);
      }
      if (livePhoto != null) {
        try {
          await File(livePhoto).delete();
        } on FileSystemException {
          // A temporary camera file; the OS clears leftovers.
        }
      }
      if (!mounted) return;
      setState(() {
        scanPages.addAll(staged);
        scanTurns.addAll(List.filled(staged.length, 0));
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Use up to 6 readable scan images, under 10 MB each and about 24 MB total. No pages were added.'),
        ));
      }
    } finally {
      if (mounted) setState(() => acquiringScans = false);
    }
  }

  Future<Uint8List> _scanForRecognition(Uint8List bytes, int turns, {bool normalize = false}) async {
    if (turns == 0 && !normalize) return bytes;
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 2200, allowUpscaling: false);
    try {
      final frame = await codec.getNextFrame();
      final original = frame.image;
      try {
        final width = turns.isOdd ? original.height : original.width;
        final height = turns.isOdd ? original.width : original.height;
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.translate(width / 2, height / 2);
        canvas.rotate(turns * math.pi / 2);
        canvas.drawImage(original, Offset(-original.width / 2, -original.height / 2), ui.Paint());
        final picture = recorder.endRecording();
        try {
          final rotated = await picture.toImage(width, height);
          try {
            final data = await rotated.toByteData(format: ui.ImageByteFormat.png);
            if (data == null) throw const FormatException('Unable to rotate scan');
            return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
          } finally {
            rotated.dispose();
          }
        } finally {
          picture.dispose();
        }
      } finally {
        original.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  late String sourcePdfBase64 = widget.recipe?.sourcePdfBase64 ?? '';
  static const maxPdfBytes = 10 * 1024 * 1024;
  Future<void> attachPdf() async {
    try {
      final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'PDF', extensions: ['pdf'], mimeTypes: ['application/pdf'])]);
      if (file == null || !mounted) return;
      if (await file.length() > maxPdfBytes) throw const FormatException('PDF too large');
      final bytes = await file.readAsBytes();
      final encoded = RecipePdfSource.encode(bytes);
      if (!mounted || sourcePdfBase64.isNotEmpty) return;
      setState(() => sourcePdfBase64 = encoded);
      final message = Platform.isAndroid
          ? 'PDF attached. Select Recognize PDF text to import the text for review.'
          : 'PDF attached. Paste or transcribe the recipe text for review.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a PDF file under 10 MB.')));
    }
  }
  Future<void> viewOriginalPdf() async {
    try {
      final bytes = Uint8List.fromList(base64Decode(sourcePdfBase64));
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Original recipe PDF')),
        body: PdfPreview(
          build: (_) async => bytes,
          allowPrinting: false,
          allowSharing: false,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
        ),
      )));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to open original PDF.')));
    }
  }
  Future<void> shareOriginalPdf() async {
    try {
      await Printing.sharePdf(bytes: Uint8List.fromList(base64Decode(sourcePdfBase64)), filename: 'original-recipe.pdf');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to export original PDF.')));
    }
  }
  Future<void> recognizePdf() async {
    if (recognizing || acquiringScans || sourcePdfBase64.isEmpty || !Platform.isAndroid ||
        widget.recipe?.originalSource.isNotEmpty == true) {
      return;
    }
    setState(() => recognizing = true);
    Directory? temporary;
    TextRecognizer? recognizer;
    try {
      final bytes = base64Decode(sourcePdfBase64);
      var pages = await RecipePdfTextLayer.tryRead(bytes);
      if (!mounted) return;
      if (pages == null) {
        final folder = await Directory.systemTemp.createTemp('recipe_pdf_ocr_');
        temporary = folder;
        final ocr = TextRecognizer(script: TextRecognitionScript.latin);
        recognizer = ocr;
        final scanned = <String>[];
        var length = 0;
        await for (final page in Printing.raster(bytes, dpi: 150)) {
          if (scanned.length >= 20) throw const FormatException('PDF exceeds page limit');
          if (!mounted) return;
          final file = await File('${folder.path}/page.png').writeAsBytes(await page.toPng());
          final result = await ocr.processImage(InputImage.fromFilePath(file.path));
          if (result.text.length > 100000) throw const FormatException('Text exceeds limit');
          final text = RecipePdfReadingOrder.arrange(result.text, [
            for (final block in result.blocks)
              for (final line in block.lines)
                for (final word in line.elements)
                  RecipeOcrWord(word.text, word.boundingBox),
          ]);
          length += text.length + 1;
          if (length > 100000) throw const FormatException('Text exceeds limit');
          scanned.add(text);
        }
        pages = scanned;
      }
      final recognized = RecipeTextDraft.decodeSource(utf8.encode(pages.join('\n')));
      if (!mounted) return;
      final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Review imported PDF text'),
        content: SingleChildScrollView(child: SelectableText('Check quantities, temperatures and instructions. Applying replaces unsaved source text.\n\n$recognized')),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Use text in editor'))],
      ));
      if (!mounted || accepted != true) return;
      source.text = recognized;
      await extractSource();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to import PDF text. Use a readable PDF of up to 20 pages, or transcribe manually.')));
    } finally {
      try {
        await recognizer?.close();
      } finally {
        try {
          if (temporary != null) await temporary.delete(recursive: true);
        } finally {
          if (mounted) setState(() => recognizing = false);
        }
      }
    }
  }
  bool recognizing = false;
  RecipeScanQuality _scanQuality(RecognizedText result) => RecipeScanQuality.measure([
    for (final block in result.blocks)
      for (final line in block.lines)
        ScanLineEvidence(line.text.trim().length, line.angle, line.confidence),
  ]);

  Future<void> recognizeScan({bool handwriting = false}) async {
    if (recognizing || acquiringScans || importingWebsite || scanPages.isEmpty ||
        widget.recipe?.originalSource.isNotEmpty == true) {
      return;
    }
    if (handwriting) {
      final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Try offline handwriting recognition?'),
        content: const Text('This experimental reader can miss or change fractions, amounts, and the order of instructions. Your photos stay on this device. You’ll compare the result with every original page before using it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Read handwritten card')),
        ],
      ));
      if (!mounted || confirmed != true) return;
    }
    setState(() => recognizing = true);
    Directory? temporary;
    var useTranscriptionFile = false;
    var tryHandwriting = false;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final folder = await Directory.systemTemp.createTemp('recipe_ocr_');
      temporary = folder;
      final drafts = <String>[];
      final qualities = <RecipeScanQuality>[];
      final fixes = <List<OcrFix>>[];
      final displayTurns = List<int>.of(scanTurns);
      var length = 0;
      for (var index = 0; index < scanPages.length; index++) {
        final original = base64Decode(scanPages[index]);
        Future<RecognizedText> detect(int turns) async {
          final bytes = await _scanForRecognition(original, turns);
          final png = bytes.length > 8 && bytes[0] == 137 && bytes[1] == 80;
          final file = await File('${folder.path}/scan-$index-$turns.${png ? 'png' : 'jpg'}')
              .writeAsBytes(bytes);
          return recognizer.processImage(InputImage.fromFilePath(file.path));
        }

        if (!mounted) return;
        var result = await detect(displayTurns[index]);
        var quality = _scanQuality(result);
        // A manually rotated original stays under the user's control.
        final suggested = quality.suggestedQuarterTurns;
        if (displayTurns[index] == 0 && suggested != 0 && mounted) {
          try {
            final trial = await detect(suggested);
            final trialQuality = _scanQuality(trial);
            if (quality.prefers(trialQuality)) {
              result = trial;
              quality = trialQuality;
              displayTurns[index] = suggested;
            }
          } catch (_) {
            // Keep the first pass for review when the rotation retry cannot run.
          }
        }
        if (!mounted) return;

        final String text;
        if (handwriting) {
          final upright = await _scanForRecognition(original, displayTurns[index], normalize: true);
          if (!mounted) return;
          final lines = await RecipeHandwriting.readPage(upright);
          if (!mounted) return;
          quality = RecipeScanQuality.measure(
            lines.map((line) => ScanLineEvidence(line.text.length, 0, line.confidence)),
          );
          text = RecipePdfReadingOrder.arrange(lines.map((line) => line.text).join('\n'), [
            for (final line in lines) RecipeOcrWord(line.text, line.bounds),
          ]);
        } else {
          text = RecipePdfReadingOrder.arrange(result.text, [
            for (final block in result.blocks)
              for (final line in block.lines)
                for (final word in line.elements)
                  RecipeOcrWord(word.text, word.boundingBox),
          ]);
        }
        final cleaned = RecipeOcrCleanup.apply(text);
        length += cleaned.text.length + 2;
        if (length > 100000) throw const FormatException('Text exceeds limit');
        drafts.add(cleaned.text);
        fixes.add(cleaned.fixes);
        qualities.add(quality);
      }
      if (!mounted) return;
      var acknowledged = false;
      final reviewed = await showDialog<({String? text, bool useFile, bool tryHandwriting})>(context: context, builder: (context) =>
        StatefulBuilder(builder: (context, updateDialog) => AlertDialog(
          title: Text(handwriting ? 'Review handwritten text' : 'Review scanned text'),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Match the text to each original before using it. Check amounts, temperatures, times, and the order of the steps. Add Ingredients and Instructions headings where needed.'),
                if (handwriting)
                  const Text('Handwriting mode can confidently misread a fraction. Correct missing or wrong values before checking the review box.'),
                for (var index = 0; index < drafts.length; index++) ...[
                  const SizedBox(height: 16),
                  Text('Page ${index + 1}', style: Theme.of(context).textTheme.titleMedium),
                  if (qualities[index].needsCare)
                    const Text('Unclear scan. Correct or transcribe this page rather than relying on the recognized text.'),
                  if (qualities[index].needsCare && !handwriting)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: () => Navigator.pop(context, (text: null, useFile: false, tryHandwriting: true)),
                        icon: const Icon(Icons.draw_outlined),
                        label: const Text('Handwritten card? Try handwritten text instead'),
                      ),
                    ),
                  if (fixes[index].isNotEmpty)
                    Text(RecipeOcrCleanup.describe(fixes[index])),
                  if (displayTurns[index] != scanTurns[index])
                    const Text('The app rotated this page for recognition. Check that it is upright.'),
                  Semantics(
                    label: 'Original scan page ${index + 1}',
                    image: true,
                    child: RotatedBox(
                      quarterTurns: displayTurns[index],
                      child: _base64Image(scanPages[index], height: 146,
                          cacheWidth: 720, unavailable: 'Scan unavailable'),
                    ),
                  ),
                  TextFormField(
                    initialValue: drafts[index],
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(labelText: 'Correct or transcribe this page'),
                    onChanged: (value) => updateDialog(() {
                      drafts[index] = value;
                      acknowledged = false;
                    }),
                  ),
                ],
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('I checked the text against the original pages'),
                  value: acknowledged,
                  onChanged: (value) => updateDialog(() => acknowledged = value == true),
                ),
              ],
            )),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(context, (text: null, useFile: true, tryHandwriting: false)),
              child: const Text('Import transcription'),
            ),
            FilledButton(
              onPressed: acknowledged && drafts.any((page) => page.trim().isNotEmpty)
                  ? () => Navigator.pop(context, (text: drafts.join('\n\n'), useFile: false, tryHandwriting: false))
                  : null,
              child: const Text('Use reviewed text'),
            ),
          ],
        )));
      if (!mounted || reviewed == null) return;
      if (reviewed.tryHandwriting) {
        tryHandwriting = true;
      } else if (reviewed.useFile) {
        useTranscriptionFile = true;
      } else {
        final accepted = RecipeTextDraft.decodeSource(utf8.encode(reviewed.text ?? ''));
        if (source.text.isNotEmpty) {
          final replace = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
            title: const Text('Replace unsaved source text?'),
            actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace'))],
          ));
          if (!mounted || replace != true) return;
        }
        source.text = accepted;
        setState(() => scanTurns.setAll(0, displayTurns));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Reviewed text is in the editor. Add section headings before extracting the recipe if needed.'),
        ));
      }
    } catch (_) {
      if (mounted) {
        final message = handwriting
            ? 'Handwriting recognition could not run. Try standard scan text or import a transcription.'
            : 'Text recognition failed or the text is too long. Transcribe the scan manually.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      try {
        await recognizer.close();
      } finally {
        try {
          if (temporary != null) await temporary.delete(recursive: true);
        } finally {
          if (mounted) setState(() => recognizing = false);
        }
      }
    }
    if (mounted && useTranscriptionFile) await importTextFile();
    // Runs after `recognizing` is reset; it shows the handwriting warning first.
    if (mounted && tryHandwriting) await recognizeScan(handwriting: true);
  }

  bool importingWebsite = false;
  String? get _savedWebsite {
    final original = widget.recipe?.originalSource ?? '';
    final match = RegExp(r'^[^\n]+\nSource: (https://[^\s]+)', multiLine: false).firstMatch(original);
    return match?.group(1);
  }

  Future<void> importWebsite({String? savedLink}) async {
    if (importingWebsite || recognizing || acquiringScans) return;
    final detailsOnly = savedLink != null;
    var link = savedLink ?? '';
    final ask = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(detailsOnly ? 'Import website details' : 'Import from website'),
      content: TextFormField(
        initialValue: link,
        keyboardType: TextInputType.url,
        autofocus: !detailsOnly,
        decoration: const InputDecoration(labelText: 'Public HTTPS recipe link'),
        onChanged: (value) => link = value,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Fetch recipe')),
      ],
    ));
    if (!mounted || ask != true) return;
    setState(() => importingWebsite = true);
    try {
      final draft = await WebsiteRecipeImport.fetch(link);
      final prepared = RecipeTextDraft.decodeSource(utf8.encode(
        detailsOnly ? draft.detailsText : draft.reviewText,
      ));
      if (!mounted) return;
      final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Review website recipe'),
        content: SingleChildScrollView(child: SelectableText(
          '$prepared\n\n${detailsOnly ? 'Apply the website servings, times, and notes?' : 'Use this recipe in the editor?'}'
          ' Select Save recipe to keep the changes.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(detailsOnly ? 'Use details' : 'Use recipe')),
        ],
      ));
      if (!mounted || accepted != true) return;
      if (!detailsOnly) {
        source.text = prepared;
        if (title.text.trim().isEmpty) title.text = draft.title;
        ingredients.text = draft.ingredients.join('\n');
        steps.text = draft.steps.join('\n');
      }
      if (draft.servings case final count?) servings.text = '$count';
      if (draft.prepMinutes case final minutes?) prep.text = '$minutes';
      if (draft.cookMinutes case final minutes?) cook.text = '$minutes';
      final websiteNotes = 'From the recipe website\n${draft.notes}';
      if (draft.notes.isNotEmpty && !notes.text.contains(websiteNotes)) {
        notes.text = [if (notes.text.trim().isNotEmpty) notes.text.trim(), websiteNotes].join('\n\n');
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not reach this website. Check the connection or import the recipe as text.'),
        ));
      }
    } finally {
      if (mounted) setState(() => importingWebsite = false);
    }
  }

  Future<void> importTextFile() async {
    try {
      final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Recipe text', extensions: ['txt','md'], mimeTypes: ['text/plain','text/markdown'])]);
      if (file == null || !mounted) return;
      if (await file.length() > 400000) throw const FormatException('File too large');
      final bytes = await file.readAsBytes();
      final original = RecipeTextDraft.decodeSource(bytes);
      if (!mounted) return;
      if (source.text.isNotEmpty) {
        final replace = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
          title: const Text('Replace unsaved source text?'),
          actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace'))],
        ));
        if (!mounted || replace != true) return;
      }
      source.text = original;
      await extractSource();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a nonempty UTF-8 text file under 100,000 characters.')));
    }
  }
  Future<void> extractSource() async {
    final draft = RecipeTextDraft.parse(widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text);
    if (draft.ingredients.isEmpty && draft.steps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No recognized sections. Use Ingredients and Instructions headings, or transcribe manually.')));
      return;
    }
    final suggestedTitle = draft.title;
    final currentTitle = title.text.trim();
    final canApplyTitle = suggestedTitle != null && suggestedTitle != currentTitle;
    var useTitle = canApplyTitle && currentTitle.isEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, updateChoice) => AlertDialog(
        title: const Text('Review extracted recipe'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (canApplyTitle)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Use recipe name: $suggestedTitle'),
                subtitle: currentTitle.isEmpty ? null : Text('Current name: $currentTitle'),
                value: useTitle,
                onChanged: (value) => updateChoice(() => useTitle = value ?? false),
              ),
            Text('Ingredients:\n${draft.ingredients.join('\n')}\n\nInstructions:\n${draft.steps.join('\n')}\n\nApply nonempty sections, replacing their current editable text? Review all quantities and cooking instructions before saving.'),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Apply draft')),
        ],
      )),
    );
    if (!mounted || confirmed != true) return;
    if (useTitle && suggestedTitle != null) title.text = suggestedTitle;
    if (draft.ingredients.isNotEmpty) ingredients.text = draft.ingredients.join('\n');
    if (draft.steps.isNotEmpty) steps.text = draft.steps.join('\n');
  }
  Widget numberField(TextEditingController controller, String label) => TextFormField(controller: controller, decoration: InputDecoration(labelText: label), keyboardType: TextInputType.number, validator: (v) { final n = int.tryParse(v ?? ''); return n == null || n < 0 ? 'Enter a nonnegative whole number' : null; });
  List<String> lines(String value) => value.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  @override
  void dispose() { title.dispose(); ingredients.dispose(); steps.dispose(); servings.dispose(); prep.dispose(); cook.dispose(); category.dispose(); notes.dispose(); source.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.recipe == null ? 'New recipe' : 'Edit recipe')),
    body: SingleChildScrollView(padding: const EdgeInsets.all(24), child: Form(key: form, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Recipe name'), validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a recipe name' : null),
      if (photoBase64.isNotEmpty) _base64Image(photoBase64, height: 150, unavailable: 'Photo unavailable'),
      TextButton(onPressed: pickPhoto, child: Text(photoBase64.isEmpty ? 'Add cover photo' : 'Replace cover photo')),
      if (photoBase64.isNotEmpty) TextButton(onPressed: () => setState(() => photoBase64 = ''), child: const Text('Remove recipe photo')),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('A cover photo is for display. Attach the front and back of a recipe card as scan pages.'),
      ),
      if (scanPages.isNotEmpty)
        ExpansionTile(
          title: Text('Original recipe scans (${scanPages.length})'),
          children: [
            for (var index = 0; index < scanPages.length; index++)
              Column(children: [
                Text('Page ${index + 1}'),
                RotatedBox(
                  quarterTurns: scanTurns[index],
                  child: _base64Image(scanPages[index], height: 200, unavailable: 'Scan unavailable'),
                ),
                Wrap(children: [
                  TextButton(
                    onPressed: recognizing || acquiringScans ? null :
                        () => setState(() => scanTurns[index] = (scanTurns[index] + 3) % 4),
                    child: const Text('Rotate left'),
                  ),
                  if (index > 0)
                    TextButton(
                      onPressed: recognizing || acquiringScans ? null : () => setState(() {
                        final page = scanPages.removeAt(index);
                        final turns = scanTurns.removeAt(index);
                        scanPages.insert(index - 1, page);
                        scanTurns.insert(index - 1, turns);
                      }),
                      child: const Text('Move earlier'),
                    ),
                  TextButton(
                    onPressed: recognizing || acquiringScans ? null : () => setState(() {
                      scanPages.removeAt(index);
                      scanTurns.removeAt(index);
                    }),
                    child: const Text('Remove page'),
                  ),
                ]),
              ]),
          ],
        ),
      if (Platform.isAndroid && scanPages.isNotEmpty && widget.recipe?.originalSource.isNotEmpty != true)
        TextButton(onPressed: recognizing || acquiringScans ? null : recognizeScan,
            child: Text(recognizing ? 'Recognizing text…' : 'Recognize scan text')),
      if (Platform.isAndroid && scanPages.isNotEmpty && widget.recipe?.originalSource.isNotEmpty != true)
        TextButton(onPressed: recognizing || acquiringScans || importingWebsite ? null :
            () => recognizeScan(handwriting: true),
            child: const Text('Try handwritten text (offline)')),
      if (scanPages.isNotEmpty && widget.recipe?.originalSource.isNotEmpty != true)
        TextButton(onPressed: recognizing || acquiringScans || importingWebsite ? null : importTextFile,
            child: const Text('Import transcription for these scans')),
      if (scanPages.length < maxScanPages)
        TextButton(onPressed: recognizing || acquiringScans ? null : addScanPages,
            child: const Text('Attach scan photos')),
      if (Platform.isAndroid && scanPages.length < maxScanPages)
        TextButton(onPressed: recognizing || acquiringScans ? null : () => addScanPages(capture: true),
            child: const Text('Photograph scan page')),
      if (widget.recipe?.originalSource.isNotEmpty == true)
        ExpansionTile(title: const Text('Original recipe source'), children: [SelectableText(widget.recipe!.originalSource)])
      else
        TextFormField(controller: source, decoration: const InputDecoration(labelText: 'Original recipe text (optional)', helperText: 'Paste the original text before transcribing ingredients and instructions.'), minLines: 3, maxLines: 8, maxLength: 100000),
      if (widget.recipe?.originalSource.isNotEmpty != true) ...[
        TextButton(onPressed: importingWebsite ? null : importTextFile, child: const Text('Import text file')),
        TextButton(onPressed: importingWebsite || recognizing || acquiringScans ? null : importWebsite,
            child: Text(importingWebsite ? 'Fetching recipe…' : 'Import from website')),
      ] else if (_savedWebsite case final link?)
        TextButton(
          onPressed: importingWebsite || recognizing || acquiringScans
              ? null : () => importWebsite(savedLink: link),
          child: Text(importingWebsite ? 'Fetching recipe…' : 'Import website details'),
        ),
      if (sourcePdfBase64.isEmpty)
        TextButton(onPressed: attachPdf, child: const Text('Attach original PDF'))
      else ...[
        const ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('Original PDF attached'), subtitle: Text('Preserved with recipe; Android supports printed-text recognition.')),
        if (Platform.isAndroid && widget.recipe?.originalSource.isNotEmpty != true)
          TextButton(onPressed: recognizing ? null : recognizePdf, child: Text(recognizing ? 'Recognizing text…' : 'Recognize PDF text')),
        TextButton(onPressed: viewOriginalPdf, child: const Text('View original PDF')),
        TextButton(onPressed: shareOriginalPdf, child: const Text('Export original PDF')),
      ],
      TextButton(onPressed: extractSource, child: const Text('Extract recipe details')),
      numberField(servings, 'Servings (0 if unknown)'),
      numberField(prep, 'Preparation minutes'),
      numberField(cook, 'Cooking minutes'),
      ListenableBuilder(
        listenable: steps,
        builder: (context, _) {
          final estimate = RecipeCookEstimate.fromSteps(lines(steps.text));
          if (estimate == null) return const SizedBox.shrink();
          return Padding(padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('${estimate.summary}. Untimed steps are not included.'),
          );
        },
      ),
      TextFormField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
      TextFormField(controller: notes, decoration: const InputDecoration(labelText: 'Notes'), maxLines: 4),
      TextFormField(controller: ingredients, decoration: const InputDecoration(labelText: 'Ingredients (one per line)'), minLines: 4, maxLines: 12),
      TextFormField(controller: steps, decoration: const InputDecoration(labelText: 'Instructions (one step per line)'), minLines: 4, maxLines: 12),
      const SizedBox(height: 24),
      FilledButton(onPressed: recognizing || acquiringScans || importingWebsite ? null : () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Recipe(id: widget.recipe?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), title: title.text.trim(), ingredients: RecipeLines.ingredients(lines(ingredients.text)), steps: RecipeLines.steps(lines(steps.text)), favorite: widget.recipe?.favorite ?? false, servings: int.parse(servings.text), prepMinutes: int.parse(prep.text), cookMinutes: int.parse(cook.text), category: category.text.trim(), notes: notes.text.trim(), photoBase64: photoBase64, originalSource: widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text, sourceImageBase64: scanPages.isEmpty ? '' : scanPages.first, sourceImageExtraBase64: scanPages.skip(1).toList(), sourceImageQuarterTurns: List.of(scanTurns), sourcePdfBase64: sourcePdfBase64));
      }, child: const Text('Save recipe')),
    ]))),
  );
}

class RecipeScale extends StatefulWidget {
  const RecipeScale({super.key, required this.recipe});
  final Recipe recipe;
  @override
  State<RecipeScale> createState() => _RecipeScaleState();
}
class _RecipeScaleState extends State<RecipeScale> {
  late int target = widget.recipe.servings;
  String units = 'Original';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.recipe.title), actions: [IconButton(tooltip: 'PDF recipe card', icon: const Icon(Icons.picture_as_pdf_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecipePdfScreen(recipe: widget.recipe))))]),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('Preview only — original recipe is unchanged.'),
      if (widget.recipe.servings <= 0) const Text('Set the original serving count in the recipe editor to enable scaling.') else ...[
        Row(children: [
          IconButton(onPressed: target > 1 ? () => setState(() => target--) : null, icon: const Icon(Icons.remove)),
          Text('$target servings'),
          IconButton(onPressed: target < 10000 ? () => setState(() => target++) : null, icon: const Icon(Icons.add)),
          TextButton(onPressed: () => setState(() { target = widget.recipe.servings; units = 'Original'; }), child: const Text('Reset')),
        ]),
        Wrap(spacing: 8, children: [for (final option in ['Original', 'Metric', 'US']) ChoiceChip(label: Text(option), selected: units == option, onSelected: (_) => setState(() => units = option))]),
      ],
      const Text('Ingredients (unrecognized amounts remain unchanged)'),
      for (final line in widget.recipe.ingredients) ListTile(title: Text(Ingredient.parse(line).display(widget.recipe.servings, target, metric: units == 'Metric', us: units == 'US'))),
    ]),
  );
}
