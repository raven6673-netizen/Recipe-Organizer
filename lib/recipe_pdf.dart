import 'recipe_lines.dart';
import 'recipe_cook_estimate.dart';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:io' show File, Platform;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'cookbook.dart';
import 'ingredient.dart';

class RecipePdf {
  static Future<Uint8List> generate(Recipe recipe, PdfPageFormat format, {int? servings, String units = 'Original', bool notes = true, bool classic = false, int accentColor = 0xff42654b, double fontSize = 11, bool details = true, Uint8List? photo}) async {
    final target = servings ?? recipe.servings;
    final cookEstimate = RecipeCookEstimate.fromSteps(recipe.steps);
    final accent = classic ? PdfColors.black : PdfColor.fromInt(accentColor);
    final doc = pw.Document(theme: pw.ThemeData(defaultTextStyle: pw.TextStyle(fontSize: fontSize)));
    pw.Widget heading(String text) => pw.Padding(padding: const pw.EdgeInsets.only(top: 10, bottom: 5), child: pw.Text(text, style: pw.TextStyle(color: accent, fontSize: 13, fontWeight: pw.FontWeight.bold)));
    // Built-in PDF fonts support Latin text; normalize common recipe fractions.
    String safe(String text) {
      const replacements = {'½':'1/2','¼':'1/4','¾':'3/4','⅓':'1/3','⅔':'2/3','⅛':'1/8','⅜':'3/8','⅝':'5/8','⅞':'7/8','–':'-','—':'-','’':"'",'“':'"','”':'"'};
      replacements.forEach((key,value) { text = text.replaceAll(key,value); });
      if (text.runes.any((r) => r > 255)) throw const FormatException('Recipe contains characters requiring a Unicode font.');
      return text;
    }
    doc.addPage(pw.MultiPage(
      maxPages: 200,
      pageFormat: format,
      margin: const pw.EdgeInsets.all(20),
      footer: (context) => pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('${context.pageNumber} / ${context.pagesCount}', style: const pw.TextStyle(fontSize: 9))),
      build: (_) => [
        pw.Text(safe(recipe.title), style: pw.TextStyle(fontSize: 21, color: accent, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        if (photo != null) pw.Container(height: 90, child: pw.Image(pw.MemoryImage(photo), fit: pw.BoxFit.contain)),
        if (details) pw.Text(safe([if (recipe.category.isNotEmpty) recipe.category, if (target > 0) '$target servings', if (recipe.prepMinutes > 0) 'Prep: ${recipe.prepMinutes} min', if (recipe.cookMinutes > 0) 'Cook: ${recipe.cookMinutes} min'].join(' | '))),
        if (details && cookEstimate != null) pw.Text(safe(cookEstimate.summary)),
        if (target != recipe.servings || units != 'Original') pw.Text('Adjusted ingredients; review instructions and unrecognized amounts before cooking.', style: const pw.TextStyle(fontSize: 9)),
        heading('Ingredients'),
        for (final line in recipe.ingredients) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 3), child: pw.Text('- ${safe(Ingredient.parse(line).display(recipe.servings, target, metric: units == 'Metric', us: units == 'US'))}')),
        heading('Instructions'),
        for (var i = 0; i < recipe.steps.length; i++) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 5), child: pw.Text('${i+1}. ${safe(RecipeLines.step(recipe.steps[i]))}')),
        if (notes && recipe.notes.isNotEmpty) ...[heading('Personal notes'), pw.Text(safe(recipe.notes))],
      ],
    ));
    return doc.save();
  }
}

class PdfTemplateDefaults {
  PdfTemplateDefaults.read(SharedPreferences p)
      : size = ['4 x 6 in','5 x 7 in','Letter','A4','Custom'].contains(p.get('pdf.size')) ? p.get('pdf.size') as String : '5 x 7 in',
        units = ['Original','Metric','US'].contains(p.get('pdf.units')) ? p.get('pdf.units') as String : 'Original',
        width = _number(p.get('pdf.width'), 5, 3, 16),
        height = _number(p.get('pdf.height'), 7, 3, 20),
        fontSize = _number(p.get('pdf.fontSize'), 11, 9, 15),
        accentColor = [0xff42654b,0xff9a5038,0xff345d75].contains(p.get('pdf.accent')) ? p.get('pdf.accent') as int : 0xff42654b,
        notes = p.get('pdf.notes') != false,
        classic = p.get('pdf.classic') == true,
        landscape = p.get('pdf.landscape') == true,
        details = p.get('pdf.details') != false;
  final String size, units;
  final double width, height, fontSize;
  final int accentColor;
  final bool notes, classic, landscape, details;
  static double _number(Object? value, double fallback, double min, double max) =>
      value is num && value.isFinite ? value.clamp(min,max).toDouble() : fallback;
}

class RecipePdfScreen extends StatefulWidget {
  const RecipePdfScreen({super.key, required this.recipe});
  final Recipe recipe;
  @override
  State<RecipePdfScreen> createState() => _RecipePdfScreenState();
}
class _RecipePdfScreenState extends State<RecipePdfScreen> {
  static final formats = <String,PdfPageFormat>{
    '4 x 6 in': PdfPageFormat(4*PdfPageFormat.inch,6*PdfPageFormat.inch),
    '5 x 7 in': PdfPageFormat(5*PdfPageFormat.inch,7*PdfPageFormat.inch),
    'Letter': PdfPageFormat.letter,
    'A4': PdfPageFormat.a4,
  };
  String size = '5 x 7 in', units = 'Original';
  bool notes = true, classic = false, landscape = false, details = true;
  double width = 5, height = 7, fontSize = 11;
  int accentColor = 0xff42654b;
  late Uint8List? photo = widget.recipe.photoBase64.isEmpty ? null : base64Decode(widget.recipe.photoBase64);
  PdfPageFormat get format {
    final base = size == 'Custom' ? PdfPageFormat(width * 72, height * 72) : formats[size]!;
    return landscape ? base.landscape : base.portrait;
  }
  Future<Uint8List> generate() => RecipePdf.generate(widget.recipe, format, servings: servings, units: units, notes: notes, classic: classic, accentColor: accentColor, fontSize: fontSize, details: details, photo: photo);
  Future<void> pickPhoto() async {
    try {
      final file = await openFile(acceptedTypeGroups: [const XTypeGroup(label: 'Images', extensions: ['jpg','jpeg','png'])]);
      if (file == null) return;
      if (await file.length() > 10 * 1024 * 1024) throw const FormatException('Image exceeds 10 MB');
      final bytes = await file.readAsBytes();
      if (mounted) setState(() => photo = bytes);
    } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to load photo. Choose a JPEG or PNG under 10 MB.'))); }
  }
  Future<void> savePdf() async {
    try {
      final bytes = await generate();
      final location = await getSaveLocation(suggestedName: 'recipe-card.pdf', acceptedTypeGroups: [const XTypeGroup(label: 'PDF', extensions: ['pdf'])]);
      if (location == null) return;
      await File(location.path).writeAsBytes(bytes, flush: true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PDF saved.')));
    } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save directly. Try the share or print option.'))); }
  }
  late int servings = widget.recipe.servings;
  bool loadingPreferences = true;
  @override
  void initState() {
    super.initState();
    loadPreferences();
  }
  Future<void> loadPreferences() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        final saved = PdfTemplateDefaults.read(p);
        size = saved.size; units = saved.units; width = saved.width; height = saved.height;
        fontSize = saved.fontSize; accentColor = saved.accentColor; notes = saved.notes;
        classic = saved.classic; landscape = saved.landscape; details = saved.details;
      });
    } catch (_) {
      // Keep built-in defaults if preferences cannot be read.
    } finally {
      if (mounted) setState(() => loadingPreferences = false);
    }
  }
  Future<void> savePreferences() async {
    try {
      final p = await SharedPreferences.getInstance();
      final results = await Future.wait([
        p.setString('pdf.size', size), p.setString('pdf.units', units),
        p.setDouble('pdf.width', width), p.setDouble('pdf.height', height),
        p.setDouble('pdf.fontSize', fontSize), p.setInt('pdf.accent', accentColor),
        p.setBool('pdf.notes', notes), p.setBool('pdf.classic', classic),
        p.setBool('pdf.landscape', landscape), p.setBool('pdf.details', details),
      ]);
      if (results.contains(false)) throw StateError('Preference write failed');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Template defaults saved.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save template defaults.')));
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recipe card')),
    body: loadingPreferences ? const Center(child: CircularProgressIndicator()) : Column(children: [
      Flexible(child: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        DropdownButton<String>(value: size, items: [for (final name in [...formats.keys, 'Custom']) DropdownMenuItem(value: name, child: Text(name))], onChanged: (v) => setState(() => size = v!)),
        DropdownButton<String>(value: units, items: [for (final name in ['Original','Metric','US']) DropdownMenuItem(value: name, child: Text(name))], onChanged: (v) => setState(() => units = v!)),
        if (size == 'Custom') ...[
          Text('Width: ${width.toStringAsFixed(1)} in'),
          SizedBox(width: 140, child: Slider(value: width, min: 3, max: 16, divisions: 130, onChanged: (v) => setState(() => width = v))),
          Text('Height: ${height.toStringAsFixed(1)} in'),
          SizedBox(width: 140, child: Slider(value: height, min: 3, max: 20, divisions: 170, onChanged: (v) => setState(() => height = v))),
        ],
        FilterChip(label: const Text('Landscape'), selected: landscape, onSelected: (v) => setState(() => landscape = v)),
        FilterChip(label: const Text('Recipe details'), selected: details, onSelected: (v) => setState(() => details = v)),
        DropdownButton<int>(value: accentColor, items: const [DropdownMenuItem(value: 0xff42654b, child: Text('Sage')), DropdownMenuItem(value: 0xff9a5038, child: Text('Terracotta')), DropdownMenuItem(value: 0xff345d75, child: Text('Blue'))], onChanged: (v) => setState(() => accentColor = v!)),
        Text('Text: ${fontSize.toInt()} pt'),
        SizedBox(width: 120, child: Slider(value: fontSize, min: 9, max: 15, divisions: 6, onChanged: (v) => setState(() => fontSize = v))),
        TextButton(onPressed: savePreferences, child: const Text('Save template defaults')),
        TextButton(onPressed: pickPhoto, child: const Text('Add photo')),
        if (photo != null) TextButton(onPressed: () => setState(() => photo = null), child: const Text('Remove photo')),
        if (Platform.isWindows) TextButton(onPressed: savePdf, child: const Text('Save PDF')),
        FilterChip(label: const Text('Include notes'), selected: notes, onSelected: (v) => setState(() => notes = v)),
        FilterChip(label: const Text('Ink saver'), selected: classic, onSelected: (v) => setState(() => classic = v)),
        if (widget.recipe.servings > 0) ...[
          IconButton(tooltip: 'Fewer servings', onPressed: servings > 1 ? () => setState(() => servings--) : null, icon: const Icon(Icons.remove)),
          Text('$servings servings'),
          IconButton(tooltip: 'More servings', onPressed: servings < 10000 ? () => setState(() => servings++) : null, icon: const Icon(Icons.add)),
        ],
      ])))),
      Expanded(flex: 2, child: PdfPreview(
        key: ValueKey('$size/$units/$notes/$classic/$servings/$width/$height/$landscape/$details/$accentColor/$fontSize/${photo.hashCode}'),
        initialPageFormat: format,
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        pdfFileName: 'recipe-card.pdf',
        build: (_) => generate(),
      )),
    ]),
  );
}
