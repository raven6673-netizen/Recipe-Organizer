import 'dart:io';
import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'recipe_database.dart';
import 'ingredient.dart';
import 'recipe_pdf.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Recipe {
  const Recipe({required this.id, required this.title, required this.ingredients, required this.steps, this.favorite = false, this.servings = 0, this.prepMinutes = 0, this.cookMinutes = 0, this.category = '', this.notes = '', this.photoBase64 = '', this.originalSource = ''});
  final String id, title;
  final List<String> ingredients, steps;
  final bool favorite;
  final int servings, prepMinutes, cookMinutes;
  final String category, notes, photoBase64, originalSource;
  Map<String, Object> toJson() => {'id': id, 'title': title, 'ingredients': ingredients, 'steps': steps, 'favorite': favorite, 'servings': servings, 'prepMinutes': prepMinutes, 'cookMinutes': cookMinutes, 'category': category, 'notes': notes, 'photoBase64': photoBase64, 'originalSource': originalSource};
  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(id: json['id'] as String, title: json['title'] as String, ingredients: List<String>.from(json['ingredients'] as List), steps: List<String>.from(json['steps'] as List), favorite: json['favorite'] as bool, servings: json['servings'] as int? ?? 0, prepMinutes: json['prepMinutes'] as int? ?? 0, cookMinutes: json['cookMinutes'] as int? ?? 0, category: json['category'] as String? ?? '', notes: json['notes'] as String? ?? '', photoBase64: json['photoBase64'] as String? ?? '', originalSource: json['originalSource'] as String? ?? '');
  Recipe toggleFavorite() => Recipe(id: id, title: title, ingredients: ingredients, steps: steps, favorite: !favorite, servings: servings, prepMinutes: prepMinutes, cookMinutes: cookMinutes, category: category, notes: notes, photoBase64: photoBase64, originalSource: originalSource);
}

class RecipeTextDraft {
  const RecipeTextDraft(this.ingredients, this.steps);
  final List<String> ingredients, steps;
  factory RecipeTextDraft.parse(String source) {
    final ingredients = <String>[], steps = <String>[];
    var section = 0;
    for (final raw in source.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final heading = line.toLowerCase().replaceFirst(RegExp(r':
  static const key = 'cookbook_v1';
  static RecipeDatabase? testDatabase;
  static Future<RecipeDatabase>? _opening;
  Future<RecipeDatabase> database() async {
    if (testDatabase != null) return testDatabase!;
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }
  Future<RecipeDatabase> _open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final db = RecipeDatabase(sqlite3.open('${dir.path}${Platform.pathSeparator}cookbook.sqlite'));
    try {
      final prefs = await SharedPreferences.getInstance();
      db.migrate(prefs.getString(key));
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }
  Future<List<Recipe>> load({bool deleted = false}) async => (await database()).load(deleted: deleted).map(Recipe.fromJson).toList();
  Future<void> save(List<Recipe> recipes) async => (await database()).save(recipes.map((r) => r.toJson()).toList());
  Future<void> restore(String id) async => (await database()).restore(id);
}

class Cookbook extends StatefulWidget {
  const Cookbook({super.key});
  @override
  State<Cookbook> createState() => _CookbookState();
}

class _CookbookState extends State<Cookbook> {
  final store = RecipeStore();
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
  Future<void> persist(List<Recipe> next) async {
    if (busy || failed) return;
    setState(() => busy = true);
    try {
      await store.save(next);
      if (mounted) setState(() => recipes = next);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save recipes. Please retry.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Future<void> edit([Recipe? old]) async {
    final result = await Navigator.of(context).push<Recipe>(MaterialPageRoute(builder: (_) => RecipeEditor(recipe: old)));
    if (!mounted || result == null) return;
    await persist([for (final r in recipes) if (r.id != result.id) r, result]);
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
    if (mounted && confirmed == true) await persist(recipes.where((r) => r.id != recipe.id).toList());
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (failed) return Column(children: [const Text('Unable to read your cookbook. Existing data has not been replaced.'), TextButton(onPressed: load, child: const Text('Retry'))]);
    final visible = recipes.where((r) => (!favoritesOnly || r.favorite) && (r.title.toLowerCase().contains(query.toLowerCase()) || r.ingredients.any((i) => i.toLowerCase().contains(query.toLowerCase()))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(onPressed: busy ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('New recipe')),
      TextButton(onPressed: busy ? null : recover, child: const Text('Recently deleted')),
      const SizedBox(height: 16),
      TextField(decoration: const InputDecoration(labelText: 'Search recipes', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => query = v)),
      FilterChip(label: const Text('Favorites'), selected: favoritesOnly, onSelected: (v) => setState(() => favoritesOnly = v)),
      if (visible.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No recipes found. Add a family favorite to get started.')),
      for (final r in visible) Card(child: ListTile(
        title: Text(r.title), subtitle: Text('${r.ingredients.length} ingredients · ${r.steps.length} steps'),
        onTap: busy ? null : () => edit(r),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(tooltip: 'Scale recipe', onPressed: busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecipeScale(recipe: r))), icon: const Icon(Icons.calculate_outlined)), IconButton(tooltip: 'Delete recipe', onPressed: busy ? null : () => remove(r), icon: const Icon(Icons.delete_outline)), IconButton(tooltip: 'Toggle favorite', onPressed: busy ? null : () => persist([for (final item in recipes) item.id == r.id ? item.toggleFavorite() : item]), icon: Icon(r.favorite ? Icons.favorite : Icons.favorite_border))]),
      )),
    ]);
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
  Future<void> pickPhoto() async {
    try {
      final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Images', extensions: ['jpg','jpeg','png'], mimeTypes: ['image/jpeg','image/png'])]);
      if (file == null) return;
      if (await file.length() > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final bytes = await file.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final image = await decodeImageFromList(bytes);
      image.dispose();
      if (mounted) setState(() => photoBase64 = base64Encode(bytes));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a readable image under 10 MB.')));
    }
  }
  Future<void> extractSource() async {
    final draft = RecipeTextDraft.parse(widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text);
    if (draft.ingredients.isEmpty && draft.steps.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No recognized sections. Use Ingredients and Instructions headings, or transcribe manually.')));
      return;
    }
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Review extracted recipe'),
      content: SingleChildScrollView(child: Text('Ingredients:\n${draft.ingredients.join('\n')}\n\nInstructions:\n${draft.steps.join('\n')}\n\nApply nonempty sections, replacing their current editable text? Review all quantities and cooking instructions before saving.')),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Apply draft'))],
    ));
    if (!mounted || confirmed != true) return;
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
      if (photoBase64.isNotEmpty) Image.memory(base64Decode(photoBase64), height: 150, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('Photo unavailable')),
      TextButton(onPressed: pickPhoto, child: Text(photoBase64.isEmpty ? 'Add recipe photo' : 'Replace recipe photo')),
      if (photoBase64.isNotEmpty) TextButton(onPressed: () => setState(() => photoBase64 = ''), child: const Text('Remove recipe photo')),
      if (widget.recipe?.originalSource.isNotEmpty == true)
        ExpansionTile(title: const Text('Original recipe source'), children: [SelectableText(widget.recipe!.originalSource)])
      else
        TextFormField(controller: source, decoration: const InputDecoration(labelText: 'Original recipe text (optional)', helperText: 'Paste the original text before transcribing ingredients and instructions.'), minLines: 3, maxLines: 8, maxLength: 100000),
      TextButton(onPressed: extractSource, child: const Text('Extract ingredients and instructions')),
      numberField(servings, 'Servings (0 if unknown)'),
      numberField(prep, 'Preparation minutes'),
      numberField(cook, 'Cooking minutes'),
      TextFormField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
      TextFormField(controller: notes, decoration: const InputDecoration(labelText: 'Personal notes'), maxLines: 4),
      TextFormField(controller: ingredients, decoration: const InputDecoration(labelText: 'Ingredients (one per line)'), minLines: 4, maxLines: 12),
      TextFormField(controller: steps, decoration: const InputDecoration(labelText: 'Instructions (one step per line)'), minLines: 4, maxLines: 12),
      const SizedBox(height: 24),
      FilledButton(onPressed: () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Recipe(id: widget.recipe?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), title: title.text.trim(), ingredients: lines(ingredients.text), steps: lines(steps.text), favorite: widget.recipe?.favorite ?? false, servings: int.parse(servings.text), prepMinutes: int.parse(prep.text), cookMinutes: int.parse(cook.text), category: category.text.trim(), notes: notes.text.trim(), photoBase64: photoBase64, originalSource: widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text));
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
), '');
      if (heading == 'ingredients') { section = 1; continue; }
      if (['instructions','directions','method','preparation'].contains(heading)) { section = 2; continue; }
      if (['notes','tips','nutrition','servings','equipment'].contains(heading)) { section = 0; continue; }
      if (section == 1) ingredients.add(line);
      if (section == 2) steps.add(line);
    }
    return RecipeTextDraft(ingredients, steps);
  }
}

class RecipeStore {
  static const key = 'cookbook_v1';
  static RecipeDatabase? testDatabase;
  static Future<RecipeDatabase>? _opening;
  Future<RecipeDatabase> database() async {
    if (testDatabase != null) return testDatabase!;
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _opening = null;
      rethrow;
    }
  }
  Future<RecipeDatabase> _open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final db = RecipeDatabase(sqlite3.open('${dir.path}${Platform.pathSeparator}cookbook.sqlite'));
    try {
      final prefs = await SharedPreferences.getInstance();
      db.migrate(prefs.getString(key));
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }
  Future<List<Recipe>> load({bool deleted = false}) async => (await database()).load(deleted: deleted).map(Recipe.fromJson).toList();
  Future<void> save(List<Recipe> recipes) async => (await database()).save(recipes.map((r) => r.toJson()).toList());
  Future<void> restore(String id) async => (await database()).restore(id);
}

class Cookbook extends StatefulWidget {
  const Cookbook({super.key});
  @override
  State<Cookbook> createState() => _CookbookState();
}

class _CookbookState extends State<Cookbook> {
  final store = RecipeStore();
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
  Future<void> persist(List<Recipe> next) async {
    if (busy || failed) return;
    setState(() => busy = true);
    try {
      await store.save(next);
      if (mounted) setState(() => recipes = next);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save recipes. Please retry.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  Future<void> edit([Recipe? old]) async {
    final result = await Navigator.of(context).push<Recipe>(MaterialPageRoute(builder: (_) => RecipeEditor(recipe: old)));
    if (!mounted || result == null) return;
    await persist([for (final r in recipes) if (r.id != result.id) r, result]);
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
    if (mounted && confirmed == true) await persist(recipes.where((r) => r.id != recipe.id).toList());
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (failed) return Column(children: [const Text('Unable to read your cookbook. Existing data has not been replaced.'), TextButton(onPressed: load, child: const Text('Retry'))]);
    final visible = recipes.where((r) => (!favoritesOnly || r.favorite) && (r.title.toLowerCase().contains(query.toLowerCase()) || r.ingredients.any((i) => i.toLowerCase().contains(query.toLowerCase()))));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      FilledButton.icon(onPressed: busy ? null : () => edit(), icon: const Icon(Icons.add), label: const Text('New recipe')),
      TextButton(onPressed: busy ? null : recover, child: const Text('Recently deleted')),
      const SizedBox(height: 16),
      TextField(decoration: const InputDecoration(labelText: 'Search recipes', prefixIcon: Icon(Icons.search)), onChanged: (v) => setState(() => query = v)),
      FilterChip(label: const Text('Favorites'), selected: favoritesOnly, onSelected: (v) => setState(() => favoritesOnly = v)),
      if (visible.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No recipes found. Add a family favorite to get started.')),
      for (final r in visible) Card(child: ListTile(
        title: Text(r.title), subtitle: Text('${r.ingredients.length} ingredients · ${r.steps.length} steps'),
        onTap: busy ? null : () => edit(r),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(tooltip: 'Scale recipe', onPressed: busy ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecipeScale(recipe: r))), icon: const Icon(Icons.calculate_outlined)), IconButton(tooltip: 'Delete recipe', onPressed: busy ? null : () => remove(r), icon: const Icon(Icons.delete_outline)), IconButton(tooltip: 'Toggle favorite', onPressed: busy ? null : () => persist([for (final item in recipes) item.id == r.id ? item.toggleFavorite() : item]), icon: Icon(r.favorite ? Icons.favorite : Icons.favorite_border))]),
      )),
    ]);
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
  Future<void> pickPhoto() async {
    try {
      final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Images', extensions: ['jpg','jpeg','png'], mimeTypes: ['image/jpeg','image/png'])]);
      if (file == null) return;
      if (await file.length() > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final bytes = await file.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final image = await decodeImageFromList(bytes);
      image.dispose();
      if (mounted) setState(() => photoBase64 = base64Encode(bytes));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a readable image under 10 MB.')));
    }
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
      if (photoBase64.isNotEmpty) Image.memory(base64Decode(photoBase64), height: 150, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('Photo unavailable')),
      TextButton(onPressed: pickPhoto, child: Text(photoBase64.isEmpty ? 'Add recipe photo' : 'Replace recipe photo')),
      if (photoBase64.isNotEmpty) TextButton(onPressed: () => setState(() => photoBase64 = ''), child: const Text('Remove recipe photo')),
      if (widget.recipe?.originalSource.isNotEmpty == true)
        ExpansionTile(title: const Text('Original recipe source'), children: [SelectableText(widget.recipe!.originalSource)])
      else
        TextFormField(controller: source, decoration: const InputDecoration(labelText: 'Original recipe text (optional)', helperText: 'Paste the original text before transcribing ingredients and instructions.'), minLines: 3, maxLines: 8, maxLength: 100000),
      numberField(servings, 'Servings (0 if unknown)'),
      numberField(prep, 'Preparation minutes'),
      numberField(cook, 'Cooking minutes'),
      TextFormField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
      TextFormField(controller: notes, decoration: const InputDecoration(labelText: 'Personal notes'), maxLines: 4),
      TextFormField(controller: ingredients, decoration: const InputDecoration(labelText: 'Ingredients (one per line)'), minLines: 4, maxLines: 12),
      TextFormField(controller: steps, decoration: const InputDecoration(labelText: 'Instructions (one step per line)'), minLines: 4, maxLines: 12),
      const SizedBox(height: 24),
      FilledButton(onPressed: () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Recipe(id: widget.recipe?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), title: title.text.trim(), ingredients: lines(ingredients.text), steps: lines(steps.text), favorite: widget.recipe?.favorite ?? false, servings: int.parse(servings.text), prepMinutes: int.parse(prep.text), cookMinutes: int.parse(cook.text), category: category.text.trim(), notes: notes.text.trim(), photoBase64: photoBase64, originalSource: widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text));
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
