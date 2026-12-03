import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:printing/printing.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:file_selector/file_selector.dart';
import 'package:image_picker/image_picker.dart' as camera;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'recipe_database.dart';
import 'ingredient.dart';
import 'recipe_pdf.dart';
import 'recipe_pdf_reading_order.dart';
import 'recipe_pdf_text_layer.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Recipe {
  const Recipe({required this.id, required this.title, required this.ingredients, required this.steps, this.favorite = false, this.servings = 0, this.prepMinutes = 0, this.cookMinutes = 0, this.category = '', this.notes = '', this.photoBase64 = '', this.originalSource = '', this.sourceImageBase64 = '', this.sourcePdfBase64 = ''});
  final String id, title;
  final List<String> ingredients, steps;
  final bool favorite;
  final int servings, prepMinutes, cookMinutes;
  final String category, notes, photoBase64, originalSource, sourceImageBase64, sourcePdfBase64;
  Map<String, Object> toJson() => {'id': id, 'title': title, 'ingredients': ingredients, 'steps': steps, 'favorite': favorite, 'servings': servings, 'prepMinutes': prepMinutes, 'cookMinutes': cookMinutes, 'category': category, 'notes': notes, 'photoBase64': photoBase64, 'originalSource': originalSource, 'sourceImageBase64': sourceImageBase64, 'sourcePdfBase64': sourcePdfBase64};
  factory Recipe.fromJson(Map<String, dynamic> json) => Recipe(id: json['id'] as String, title: json['title'] as String, ingredients: List<String>.from(json['ingredients'] as List), steps: List<String>.from(json['steps'] as List), favorite: json['favorite'] as bool, servings: json['servings'] as int? ?? 0, prepMinutes: json['prepMinutes'] as int? ?? 0, cookMinutes: json['cookMinutes'] as int? ?? 0, category: json['category'] as String? ?? '', notes: json['notes'] as String? ?? '', photoBase64: json['photoBase64'] as String? ?? '', originalSource: json['originalSource'] as String? ?? '', sourceImageBase64: json['sourceImageBase64'] as String? ?? '', sourcePdfBase64: json['sourcePdfBase64'] as String? ?? '');
  Recipe toggleFavorite() => Recipe(id: id, title: title, ingredients: ingredients, steps: steps, favorite: !favorite, servings: servings, prepMinutes: prepMinutes, cookMinutes: cookMinutes, category: category, notes: notes, photoBase64: photoBase64, originalSource: originalSource, sourceImageBase64: sourceImageBase64, sourcePdfBase64: sourcePdfBase64);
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
  const RecipeTextDraft(this.ingredients, this.steps);
  final List<String> ingredients, steps;
  static String decodeSource(List<int> bytes) {
    if (bytes.length > 400000) throw const FormatException('File too large');
    final original = utf8.decode(bytes);
    if (original.length > 100000 || original.trim().isEmpty) throw const FormatException('Invalid text length');
    return original;
  }
  factory RecipeTextDraft.parse(String source) {
    final ingredients = <String>[], steps = <String>[];
    var section = 0;
    for (final raw in source.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final lower = line.replaceFirst(RegExp(r'^#{1,6}\s+'), '').trim().toLowerCase();
      final heading = lower.endsWith(':') ? lower.substring(0, lower.length - 1) : lower;
      if (heading == 'ingredients') { section = 1; continue; }
      if (['instructions','steps','directions','method','preparation'].contains(heading)) { section = 2; continue; }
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
  late String sourceImageBase64 = widget.recipe?.sourceImageBase64 ?? '';
  Future<void> pickPhoto({bool sourceImage = false, bool capture = false}) async {
    try {
      final file = capture
          ? await camera.ImagePicker().pickImage(source: camera.ImageSource.camera)
          : await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Images', extensions: ['jpg','jpeg','png'], mimeTypes: ['image/jpeg','image/png'])]);
      if (file == null) return;
      if (await file.length() > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final bytes = await file.readAsBytes();
      if (bytes.length > 10 * 1024 * 1024) throw const FormatException('Photo too large');
      final image = await decodeImageFromList(bytes);
      image.dispose();
      if (mounted) {
        setState(() {
          if (sourceImage) { sourceImageBase64 = base64Encode(bytes); } else { photoBase64 = base64Encode(bytes); }
        });
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a readable image under 10 MB.')));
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
    if (recognizing || sourcePdfBase64.isEmpty || !Platform.isAndroid ||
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
  Future<void> recognizeScan() async {
    if (recognizing || sourceImageBase64.isEmpty || widget.recipe?.originalSource.isNotEmpty == true) return;
    setState(() => recognizing = true);
    Directory? temporary;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      temporary = await Directory.systemTemp.createTemp('recipe_ocr_');
      final bytes = base64Decode(sourceImageBase64);
      final png = bytes.length > 8 && bytes[0] == 137 && bytes[1] == 80;
      final file = await File('${temporary.path}/scan.${png ? 'png' : 'jpg'}').writeAsBytes(bytes);
      final result = await recognizer.processImage(InputImage.fromFilePath(file.path));
      if (!mounted) return;
      final recognized = RecipeTextDraft.decodeSource(utf8.encode(result.text));
      final accepted = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Review recognized text'),
        content: SingleChildScrollView(child: SelectableText(recognized)),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Use text in editor'))],
      ));
      if (!mounted || accepted != true) return;
      if (source.text.isNotEmpty) {
        final replace = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
          title: const Text('Replace unsaved source text?'),
          actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace'))],
        ));
        if (!mounted || replace != true) return;
      }
      source.text = recognized;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Review and correct recognized text before extracting ingredients and instructions.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Text recognition failed or no readable text was found. Transcribe the scan manually.')));
    } finally {
      try {
        await recognizer.close();
      } finally {
        try {
          if (temporary != null) {
            await temporary.delete(recursive: true);
          }
        } finally {
          if (mounted) setState(() => recognizing = false);
        }
      }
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
      if (sourceImageBase64.isNotEmpty)
        ExpansionTile(title: const Text('Original recipe scan'), children: [Image.memory(base64Decode(sourceImageBase64), height: 240, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('Scan unavailable'))]),
      if (Platform.isAndroid && sourceImageBase64.isNotEmpty && widget.recipe?.originalSource.isNotEmpty != true)
        TextButton(onPressed: recognizing ? null : recognizeScan, child: Text(recognizing ? 'Recognizing text…' : 'Recognize printed text')),
      if (sourceImageBase64.isEmpty)
        TextButton(onPressed: () => pickPhoto(sourceImage: true), child: const Text('Attach original recipe scan')),
      if (Platform.isAndroid && sourceImageBase64.isEmpty)
        TextButton(onPressed: () => pickPhoto(sourceImage: true, capture: true), child: const Text('Photograph original recipe')),
      if (widget.recipe?.originalSource.isNotEmpty == true)
        ExpansionTile(title: const Text('Original recipe source'), children: [SelectableText(widget.recipe!.originalSource)])
      else
        TextFormField(controller: source, decoration: const InputDecoration(labelText: 'Original recipe text (optional)', helperText: 'Paste the original text before transcribing ingredients and instructions.'), minLines: 3, maxLines: 8, maxLength: 100000),
      if (widget.recipe?.originalSource.isNotEmpty != true)
        TextButton(onPressed: importTextFile, child: const Text('Import text file')),
      if (sourcePdfBase64.isEmpty)
        TextButton(onPressed: attachPdf, child: const Text('Attach original PDF'))
      else ...[
        const ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('Original PDF attached'), subtitle: Text('Preserved with recipe; Android supports printed-text recognition.')),
        if (Platform.isAndroid && widget.recipe?.originalSource.isNotEmpty != true)
          TextButton(onPressed: recognizing ? null : recognizePdf, child: Text(recognizing ? 'Recognizing text…' : 'Recognize PDF text')),
        TextButton(onPressed: viewOriginalPdf, child: const Text('View original PDF')),
        TextButton(onPressed: shareOriginalPdf, child: const Text('Export original PDF')),
      ],
      TextButton(onPressed: extractSource, child: const Text('Extract ingredients and instructions')),
      numberField(servings, 'Servings (0 if unknown)'),
      numberField(prep, 'Preparation minutes'),
      numberField(cook, 'Cooking minutes'),
      TextFormField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
      TextFormField(controller: notes, decoration: const InputDecoration(labelText: 'Personal notes'), maxLines: 4),
      TextFormField(controller: ingredients, decoration: const InputDecoration(labelText: 'Ingredients (one per line)'), minLines: 4, maxLines: 12),
      TextFormField(controller: steps, decoration: const InputDecoration(labelText: 'Instructions (one step per line)'), minLines: 4, maxLines: 12),
      const SizedBox(height: 24),
      FilledButton(onPressed: recognizing ? null : () {
        if (!form.currentState!.validate()) return;
        Navigator.pop(context, Recipe(id: widget.recipe?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), title: title.text.trim(), ingredients: lines(ingredients.text), steps: lines(steps.text), favorite: widget.recipe?.favorite ?? false, servings: int.parse(servings.text), prepMinutes: int.parse(prep.text), cookMinutes: int.parse(cook.text), category: category.text.trim(), notes: notes.text.trim(), photoBase64: photoBase64, originalSource: widget.recipe?.originalSource.isNotEmpty == true ? widget.recipe!.originalSource : source.text, sourceImageBase64: sourceImageBase64, sourcePdfBase64: sourcePdfBase64));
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
