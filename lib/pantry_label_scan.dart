import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';

import 'live_text_camera.dart';
import 'live_text_engine.dart';
import 'live_text_scan_page.dart';
import 'pantry_date_scan.dart';
import 'pantry_label_report.dart';
import 'pantry_label_report_view.dart';

import 'pantry_nutrition.dart';
import 'pantry_nutrition_rows.dart';
import 'pantry_printed_label.dart';

class PantryLabelOptions {
  PantryLabelOptions.fromText(String text) {
    claimText = PantryPrintedLabel.frontClaims(text);
    final unique = <String>{};
    final lines = text.split(RegExp(r'\r?\n')).take(100).map(
      (line) => line.replaceAll(RegExp(r'\s+'), ' ').trim(),
    ).where((line) => line.isNotEmpty).toList();
    for (final line in lines) {
      if (line.length <= 120) unique.add(line);
    }
    textLines.addAll(unique.take(40));
    final groups = <String>{};
    bool wordLine(String line) => line.length <= 65 &&
        RegExp(r"[A-Za-zÀ-ÿ]").hasMatch(line) &&
        !_net.hasMatch(line) && !_nutrition.hasMatch(line) &&
        _wholeAmount(line) == null && PantryPrintedLabel.frontClaims(line).isEmpty;
    for (var start = 0; start < lines.length && groups.length < 45; start++) {
      if (!wordLine(lines[start])) continue;
      var group = lines[start];
      for (var end = start + 1; end < lines.length && end <= start + 3; end++) {
        if (!wordLine(lines[end])) break;
        group = '$group ${lines[end]}';
        if (group.length > 120) break;
        if (!unique.contains(group)) groups.add(group);
      }
    }
    groupedLines.addAll(groups.take(45));
    final explicit = <String>{};
    final fallback = <String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final prefix = _net.firstMatch(line);
      if (prefix != null) {
        final rest = line.substring(prefix.end).trim();
        final here = _amount.stringMatch(rest);
        var last = i;
        var value = here;
        if (value == null && !_nutrition.hasMatch(rest) && i + 1 < lines.length) {
          value = _wholeAmount(lines[++last]);
        }
        if (value != null) {
          if (_oneAmount.hasMatch(value) && last + 1 < lines.length &&
              _parenthetical.hasMatch(lines[last + 1])) {
            value = '$value ${lines[last + 1]}';
          }
          explicit.add(value);
        }
      } else if (!_nutrition.hasMatch(line)) {
        final value = _wholeAmount(line);
        if (value != null) fallback.add(value);
      }
    }
    sizes.addAll((explicit.isNotEmpty ? explicit : fallback).take(12));
    if (explicit.length == 1) printedSize = explicit.single;
  }

  static final _net = RegExp(
    r'\b(?:net(?:\s*(?:wt\.?|weight|contents?))?|poids net|peso neto)\b[:.\s]*',
    caseSensitive: false,
  );
  static final _nutrition = RegExp(
    r'\b(?:servings?|nutrition|calories|per)\b', caseSensitive: false,
  );
  static const _single = r'[0-9]+(?:[.,][0-9]+)?\s*(?:fl\.?\s*oz\.?|oz\.?|lbs?\.?|kg|mg|g|ml|cl|l)\b\.?';
  static final _oneAmount = RegExp('^$_single\$', caseSensitive: false);
  static final _parenthetical = RegExp(
    '^\\(\\s*$_single\\s*\\)\$', caseSensitive: false,
  );
  // "16 OZ (1 LB) 454g", "18.5 OZ (1 LB 2.5 OZ) 524g", "500 ml / 16.9 fl oz".
  static final _amount = RegExp(
    '$_single(?:\\s*\\(\\s*$_single(?:\\s*$_single)?\\s*\\)(?:\\s*$_single)?|\\s*/\\s*$_single)?',
    caseSensitive: false,
  );

  static String? _wholeAmount(String line) {
    final match = _amount.matchAsPrefix(line);
    return match?.end == line.length ? match?.group(0) : null;
  }

  final List<String> textLines = [];
  final List<String> groupedLines = [];
  final List<String> sizes = [];
  String? printedSize;
  late final String claimText;
}

class PantryLabelDetails {
  const PantryLabelDetails({this.name, this.brand, this.size, this.claims});

  final String? name, brand, size, claims;
}

/// What a label capture read. [votedNutrition] is the nutrition table
/// worked out from a live scan by voting on values across frames.
///
/// A live scan also gives the ingredient list read as a column under its
/// heading ([ingredients]) and the allergen, warning and claim statements
/// read beside it ([statements]).
typedef PantryLabelCapture = ({
  String text,
  String? alignedNutrition,
  String? votedNutrition,
  String? ingredients,
  List<String> statements,
});

class PantryLabelScanner {
  static Future<String?> Function()? testCapture;

  /// Set in tests to drive the live scan without a camera.
  static LiveTextCamera Function(LiveScanMode mode)? testLiveCamera;

  static final _nutrient = RegExp(
    r'\d\s*(?:g|mg|mcg|kcal|%)(?![a-z])|\b(?:calories|total fat|saturated|trans|sodium|cholesterol|'
    r'carbohydrate|fiber|sugars?|protein|serving|daily value|vitamin|calcium|iron|potassium|nutrition)\b',
    caseSensitive: false,
  );

  /// Whether a paragraph belongs to a nutrition table rather than an
  /// ingredient list printed beside it ("Soy Protein, Whey" reads like a
  /// nutrient but comes in comma lists).
  static bool nutritionBlock(List<String> lines) {
    if (lines.isEmpty || lines.first.trimLeft().toLowerCase().startsWith('ingredients')) return false;
    final looks = lines.where((line) => ','.allMatches(line).length < 2 && _nutrient.hasMatch(line)).length;
    return looks * 2 >= lines.length;
  }

  static String? _alignedNutrition(Iterable<PantryNutritionLine> lines) {
    final ordered = PantryNutritionTable.alignLines(lines);
    if (ordered.trim().isEmpty) return null;
    // The table's own paragraphs were picked out, so a heading that was
    // misread or printed apart from them is not needed to find it.
    final headed = RegExp(r'^nutrition facts\b', caseSensitive: false, multiLine: true).hasMatch(ordered);
    final value = PantryPrintedLabel.suggest(
      PantryPackagePanel.nutrition, headed ? ordered : 'Nutrition Facts\n$ordered',
    )[PantryLabelField.nutrition];
    return headed ? value : value?.replaceFirst(RegExp(r'^Nutrition Facts\n?'), '');
  }

  /// Reads a package panel. With a [context] on Android, a live camera keeps
  /// reading and votes on each line over many frames (glare and shake
  /// misread a single frame); fine print and gallery pictures use a photo.
  static Future<PantryLabelCapture?> capture({
    BuildContext? context,
    bool alignNutrition = false,
    bool fromGallery = false,
    bool finePrint = false,
    String? title,
  }) async {
    final live = testLiveCamera ?? (!kIsWeb && Platform.isAndroid ? LiveTextScanPage.androidCamera : null);
    if (context != null && context.mounted && live != null && !fromGallery && !finePrint) {
      final result = await Navigator.of(context).push<LiveScanResult>(MaterialPageRoute(
        builder: (_) => LiveTextScanPage(
          mode: LiveScanMode.page,
          title: title ?? (alignNutrition ? 'Read nutrition facts' : 'Read label'),
          hint: 'Hold the panel flat and fill the frame. Lines turn dark once they read the same '
              'several times; then tap Use this text.',
          createCamera: live,
        ),
      ));
      if (result == null) return null;
      if (!result.usePhotoInstead) {
        return (
          text: result.text,
          alignedNutrition: alignNutrition
              ? _alignedNutrition([
                  for (final block in LivePageReader.blocksOf(result.lines))
                    if (nutritionBlock([for (final line in block) line.text]))
                      for (final line in block)
                        PantryNutritionLine(line.text, line.box.left, line.box.top, line.box.bottom),
                ])
              : null,
          votedNutrition: alignNutrition && result.nutrition.isNotEmpty ? result.nutrition : null,
          ingredients: result.ingredients,
          statements: PantryLabelReport.statementLines(result.lines, skip: result.ingredients ?? ''),
        );
      }
    }
    final override = testCapture;
    if (override != null) {
      final text = await override();
      return text == null ? null : (text: text, alignedNutrition: null, votedNutrition: null, ingredients: null, statements: const <String>[]);
    }
    final photo = await ImagePicker().pickImage(
      source: fromGallery ? ImageSource.gallery : ImageSource.camera,
      maxWidth: finePrint ? 4000 : 2400,
      maxHeight: finePrint ? 4000 : 2400,
      imageQuality: finePrint ? 100 : 88,
    );
    if (photo == null) return null;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(photo.path);
      final result = await recognizer.processImage(input);
      if (finePrint && PantryDateScan.candidates(result.text).isEmpty) {
        try {
          final alternate = await _retryDatePhoto(photo, recognizer);
          return (text: alternate ?? result.text, alignedNutrition: null, votedNutrition: null, ingredients: null, statements: const <String>[]);
        } on Exception {
          return (text: result.text, alignedNutrition: null, votedNutrition: null, ingredients: null, statements: const <String>[]);
        }
      }
      String? aligned;
      if (alignNutrition) {
        aligned = _alignedNutrition([
          for (final block in result.blocks)
            if (nutritionBlock([for (final line in block.lines) line.text]))
              for (final line in block.lines)
              PantryNutritionLine(line.text, line.boundingBox.left,
                line.boundingBox.top, line.boundingBox.bottom),
        ]);
      }
      return (
        text: result.text,
        alignedNutrition: aligned,
        votedNutrition: null,
        ingredients: null,
        statements: const <String>[],
      );
    } finally {
      try {
        await recognizer.close();
      } finally {
        try {
          // Camera captures returned by image_picker are temporary cache files.
          if (!fromGallery) await File(photo.path).delete();
        } on FileSystemException {
          // No image is saved to the pantry; the OS may evict any leftover cache.
        }
      }
    }
  }

  static Future<String?> _retryDatePhoto(
    XFile photo, TextRecognizer recognizer,
  ) async {
    final bytes = await photo.readAsBytes();
    final directory = await Directory.systemTemp.createTemp('pantry-date-');
    final rotated = File('${directory.path}/date.jpg');
    try {
      for (final angle in [90, 270, 180, 0]) {
        final corrected = await compute(_datePhotoVariant, (bytes, angle));
        if (corrected == null) break;
        await rotated.writeAsBytes(corrected);
        final result = await recognizer.processImage(InputImage.fromFilePath(rotated.path));
        if (PantryDateScan.candidates(result.text).isNotEmpty) return result.text;
      }
    } finally {
      await directory.delete(recursive: true);
    }
    return null;
  }
}

Uint8List? _datePhotoVariant((Uint8List, int) input) {
  final decoded = image.decodeImage(input.$1);
  if (decoded == null) return null;
  final oriented = image.bakeOrientation(decoded);
  final rotated = input.$2 == 0 ? oriented : image.copyRotate(oriented, angle: input.$2);
  final enhanced = image.contrast(image.grayscale(rotated), contrast: 125);
  return image.encodeJpg(enhanced, quality: 95);
}

class PantryLabelReview extends StatefulWidget {
  const PantryLabelReview({super.key, required this.options});
  final PantryLabelOptions options;

  @override
  State<PantryLabelReview> createState() => _PantryLabelReviewState();
}

class _PantryLabelReviewState extends State<PantryLabelReview> {
  String? _name, _brand;
  var _useClaims = false;
  late String? _size = widget.options.printedSize;
  late final _claims = TextEditingController(text: widget.options.claimText);

  @override
  void dispose() {
    _claims.dispose();
    super.dispose();
  }

  Widget _picker(String label, String? value, Iterable<String> options,
      ValueChanged<String?> changed) {
    final choices = <String>{...options};
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value ?? '',
          onChanged: changed,
          items: [
            const DropdownMenuItem(value: '', child: Text('Keep draft unchanged')),
            for (final line in choices)
              DropdownMenuItem(
                value: line, child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
      ),
    );
  }

  bool get _hasSelection =>
      (_useClaims && _claims.text.trim().isNotEmpty) ||
      [_name, _brand, _size].any((value) => value?.isNotEmpty == true);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review package label'),
    content: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Pick a line or a group of adjacent lines. You can edit them before saving.'),
        _picker('Printed package size', _size, widget.options.sizes, (value) {
          setState(() => _size = value);
        }),
        _picker('Printed brand', _brand, [...widget.options.groupedLines, ...widget.options.textLines].where((line) => line.length <= 80), (value) {
          setState(() => _brand = value);
        }),
        _picker('Printed product name', _name, [...widget.options.groupedLines, ...widget.options.textLines], (value) {
          setState(() => _name = value);
        }),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep printed claim text'),
          subtitle: Text(widget.options.claimText.isEmpty
              ? 'If the scan missed the claim, you can type the words on the package.'
              : widget.options.claimText),
          value: _useClaims,
          onChanged: (value) => setState(() => _useClaims = value ?? false),
        ),
        if (_useClaims)
          TextField(
            controller: _claims,
            decoration: const InputDecoration(labelText: 'Printed claim text'),
            minLines: 1,
            maxLines: 4,
            maxLength: PantryPrintedLabel.maxLength,
            onChanged: (_) => setState(() {}),
          ),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _hasSelection ? () => Navigator.pop(
          context, PantryLabelDetails(name: _name, brand: _brand, size: _size,
            claims: _useClaims ? _claims.text.trim() : null),
        ) : null,
        child: const Text('Use selected details'),
      ),
    ],
  );
}


class PantryPanelReview extends StatefulWidget {
  const PantryPanelReview({super.key, required this.panel, required this.recognized,
    this.alignedNutrition, this.votedNutrition});
  final PantryPackagePanel panel;
  final String recognized;
  final String? alignedNutrition;

  /// From a live scan: used as it is, ahead of any single reading.
  final String? votedNutrition;

  @override
  State<PantryPanelReview> createState() => _PantryPanelReviewState();
}

class _PantryPanelReviewState extends State<PantryPanelReview> {
  final _form = GlobalKey<FormState>();
  late final _fields = switch (widget.panel) {
    PantryPackagePanel.directions => [PantryLabelField.directions],
    PantryPackagePanel.claimsOnly => [PantryLabelField.claims],
    PantryPackagePanel.nutritionOnly => [PantryLabelField.nutrition],
    PantryPackagePanel.ingredientsOnly => [
      PantryLabelField.ingredients,
      PantryLabelField.claims,
    ],
    _ => [
      PantryLabelField.nutrition,
      PantryLabelField.ingredients,
      PantryLabelField.claims,
    ],
  };
  late final _controllers = _createControllers();

  Map<PantryLabelField, TextEditingController> _createControllers() {
    final draft = PantryPrintedLabel.suggest(widget.panel, widget.recognized);
    return {
      for (final field in _fields)
        field: TextEditingController(text: field == PantryLabelField.nutrition
            ? (widget.votedNutrition?.isNotEmpty == true ? widget.votedNutrition
                : PantryNutritionTable.preferAligned(draft[field] ?? '', widget.alignedNutrition))
            : draft[field]),
    };
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, <PantryLabelField, String>{
      for (final field in _fields)
        if (_controllers[field]!.text.trim().isNotEmpty)
          field: _controllers[field]!.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Review ${widget.panel.title.toLowerCase()}'),
    content: SingleChildScrollView(child: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Check the text against the package. Blank fields leave your current entry unchanged.'),
        if (widget.panel == PantryPackagePanel.ingredientsOnly)
          const Text('If the Ingredients heading was missed, expand the scan text below and copy only the ingredients you can verify.'),
        if (widget.panel == PantryPackagePanel.claimsOnly)
          const Text('If the scan missed a claim, type the exact wording you can see on the package.'),
        if (widget.panel == PantryPackagePanel.nutrition || widget.panel == PantryPackagePanel.nutritionOnly)
          const Text('OCR can misread numbers and warnings. Check the package itself for allergy decisions.'),
        for (final field in _fields) ...[
          TextFormField(
            controller: _controllers[field],
            decoration: InputDecoration(labelText: field.title, alignLabelWithHint: true),
            maxLength: PantryPrintedLabel.maxLength,
            minLines: 2,
            maxLines: 5,
          ),
          if (field == PantryLabelField.nutrition)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controllers[field]!,
              builder: (context, value, _) => PantryNutritionFacts(text: value.text),
            ),
        ],
        if (_fields.contains(PantryLabelField.ingredients) || _fields.contains(PantryLabelField.claims))
          PantryLabelReportView.of(_controllers),
        ExpansionTile(
          title: const Text('All text read from the panel'),
          children: [SelectableText(widget.recognized)],
        ),
      ]),
    )),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _apply, child: const Text('Use reviewed label text')),
    ],
  );
}
