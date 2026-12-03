import 'pantry_printed_label.dart';

/// Keeps only bounded, distinct OCR text; it never stores a camera frame.
class PantrySweepReadings {
  static const limit = 24;
  static final _whitespace = RegExp(r'\s+');
  static final _word = RegExp(r'[A-Za-z]{2,}');
  final _accepted = <String>[];
  final _keys = <String>{};

  int get length => _accepted.length;
  bool get full => length >= limit;
  List<String> snapshot() => List.unmodifiable(_accepted);

  bool add(String text) {
    if (full || text.length > 24000) return false;
    final trimmed = text.trim();
    final fields = PantryPrintedLabel.ingredientsPhoto(trimmed);
    final wordCount = _word.allMatches(fields.ingredients).length;
    final possibleShortSection = wordCount == 1 && (fields.hasHeading ||
        (_accepted.isNotEmpty && RegExp(r'[,.;]
      return false;
    }
    final key = [
      fields.hasHeading,
      _simplify(fields.ingredients),
      _simplify(fields.warnings),
    ].join('\n');
    if (!_keys.add(key)) return false;
    _accepted.add(trimmed);
    return true;
  }

  static String _simplify(String text) =>
      text.toLowerCase().replaceAll(_whitespace, ' ').trim();
}
).hasMatch(fields.ingredients)));
    if (fields.warnings.isEmpty && wordCount < 2 && !possibleShortSection) {
      return false;
    }
    final key = [
      fields.hasHeading,
      _simplify(fields.ingredients),
      _simplify(fields.warnings),
    ].join('\n');
    if (!_keys.add(key)) return false;
    _accepted.add(trimmed);
    return true;
  }

  static String _simplify(String text) =>
      text.toLowerCase().replaceAll(_whitespace, ' ').trim();
}
