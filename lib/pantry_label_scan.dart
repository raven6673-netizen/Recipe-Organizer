import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

class PantryLabelOptions {
  PantryLabelOptions.fromText(String text) {
    final unique = <String>{};
    final lines = text.split(RegExp(r'\r?\n')).take(100).map(
      (line) => line.replaceAll(RegExp(r'\s+'), ' ').trim(),
    ).where((line) => line.isNotEmpty).toList();
    for (final line in lines) {
      if (line.length <= 120) unique.add(line);
    }
    textLines.addAll(unique.take(40));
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
  static final _amount = RegExp(
    '$_single(?:\\s*\\(\\s*$_single\\s*\\)|\\s*/\\s*$_single)?',
    caseSensitive: false,
  );

  static String? _wholeAmount(String line) {
    final match = _amount.matchAsPrefix(line);
    return match?.end == line.length ? match?.group(0) : null;
  }

  final List<String> textLines = [];
  final List<String> sizes = [];
  String? printedSize;
}

class PantryLabelDetails {
  const PantryLabelDetails({this.name, this.brand, this.size});

  final String? name, brand, size;
}

class PantryLabelScanner {
  static Future<String?> Function()? testCapture;

  static Future<String?> capture() async {
    final override = testCapture;
    if (override != null) return override();
    final photo = await ImagePicker().pickImage(
      source: ImageSource.camera, maxWidth: 2400, maxHeight: 2400, imageQuality: 88,
    );
    if (photo == null) return null;
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(photo.path);
      return (await recognizer.processImage(input)).text;
    } finally {
      try {
        await recognizer.close();
      } finally {
        try {
          // Camera captures returned by image_picker are temporary cache files.
          await File(photo.path).delete();
        } on FileSystemException {
          // No image is saved to the pantry; the OS may evict any leftover cache.
        }
      }
    }
  }
}

class PantryLabelReview extends StatefulWidget {
  const PantryLabelReview({super.key, required this.options});
  final PantryLabelOptions options;

  @override
  State<PantryLabelReview> createState() => _PantryLabelReviewState();
}

class _PantryLabelReviewState extends State<PantryLabelReview> {
  String? _name, _brand;
  late String? _size = widget.options.printedSize;

  Widget _picker(String label, String? value, Iterable<String> options,
      ValueChanged<String?> changed) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value ?? '',
          onChanged: changed,
          items: [
            const DropdownMenuItem(value: '', child: Text('Keep draft unchanged')),
            for (final line in options)
              DropdownMenuItem(
                value: line, child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
      ),
    );
  }

  bool get _hasSelection => [_name, _brand, _size].any((value) => value?.isNotEmpty == true);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review package label'),
    content: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Pick the text that matches the package. You can edit it before saving.'),
        _picker('Printed package size', _size, widget.options.sizes, (value) {
          setState(() => _size = value);
        }),
        _picker('Printed brand', _brand, widget.options.textLines.where((line) => line.length <= 80), (value) {
          setState(() => _brand = value);
        }),
        _picker('Printed product name', _name, widget.options.textLines, (value) {
          setState(() => _name = value);
        }),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _hasSelection ? () => Navigator.pop(
          context, PantryLabelDetails(name: _name, brand: _brand, size: _size),
        ) : null,
        child: const Text('Use selected details'),
      ),
    ],
  );
}
