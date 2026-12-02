import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'cookbook.dart';
import 'ingredient.dart';

class RecipePdf {
  static Future<Uint8List> generate(Recipe recipe, PdfPageFormat format, {int? servings, String units = 'Original', bool notes = true, bool classic = false}) async {
    final target = servings ?? recipe.servings;
    final accent = classic ? PdfColors.black : PdfColor.fromInt(0xff42654b);
    final doc = pw.Document();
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
        pw.Text(safe([if (recipe.category.isNotEmpty) recipe.category, if (target > 0) '$target servings', if (recipe.prepMinutes > 0) 'Prep: ${recipe.prepMinutes} min', if (recipe.cookMinutes > 0) 'Cook: ${recipe.cookMinutes} min'].join(' | '))),
        if (target != recipe.servings || units != 'Original') pw.Text('Adjusted ingredients; review instructions and unrecognized amounts before cooking.', style: const pw.TextStyle(fontSize: 9)),
        heading('Ingredients'),
        for (final line in recipe.ingredients) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 3), child: pw.Text('- ${safe(Ingredient.parse(line).display(recipe.servings, target, metric: units == 'Metric', us: units == 'US'))}')),
        heading('Instructions'),
        for (var i = 0; i < recipe.steps.length; i++) pw.Padding(padding: const pw.EdgeInsets.only(bottom: 5), child: pw.Text('${i+1}. ${safe(recipe.steps[i])}')),
        if (notes && recipe.notes.isNotEmpty) ...[heading('Personal notes'), pw.Text(safe(recipe.notes))],
      ],
    ));
    return doc.save();
  }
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
  bool notes = true, classic = false;
  late int servings = widget.recipe.servings;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recipe card')),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        DropdownButton<String>(value: size, items: [for (final name in formats.keys) DropdownMenuItem(value: name, child: Text(name))], onChanged: (v) => setState(() => size = v!)),
        DropdownButton<String>(value: units, items: [for (final name in ['Original','Metric','US']) DropdownMenuItem(value: name, child: Text(name))], onChanged: (v) => setState(() => units = v!)),
        FilterChip(label: const Text('Include notes'), selected: notes, onSelected: (v) => setState(() => notes = v)),
        FilterChip(label: const Text('Ink saver'), selected: classic, onSelected: (v) => setState(() => classic = v)),
        if (widget.recipe.servings > 0) ...[
          IconButton(tooltip: 'Fewer servings', onPressed: servings > 1 ? () => setState(() => servings--) : null, icon: const Icon(Icons.remove)),
          Text('$servings servings'),
          IconButton(tooltip: 'More servings', onPressed: servings < 10000 ? () => setState(() => servings++) : null, icon: const Icon(Icons.add)),
        ],
      ])),
      Expanded(child: PdfPreview(
        key: ValueKey('$size/$units/$notes/$classic/$servings'),
        initialPageFormat: formats[size]!,
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        pdfFileName: 'recipe-card.pdf',
        build: (_) => RecipePdf.generate(widget.recipe, formats[size]!, servings: servings, units: units, notes: notes, classic: classic),
      )),
    ]),
  );
}
