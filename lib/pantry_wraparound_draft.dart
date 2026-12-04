import 'pantry_printed_label.dart';

class PantryWraparoundDraft {
  const PantryWraparoundDraft({
    required this.ingredients,
    required this.warnings,
    required this.unmatchedPhotos,
    required this.startsAtHeading,
  });

  final String ingredients, warnings;
  /// One-based number of each section retained without a verified overlap.
  final List<int> unmatchedPhotos;
  final bool startsAtHeading;

  // Keep punctuation that changes meaning (%, brackets, slashes, hyphens)
  // and decimals. Commas, sentence periods, and OCR line wraps can change
  // between two readings of the same words.
  static final _token = RegExp(
    r"[0-9]+(?:[.,][0-9]+)?|[A-Za-zÀ-ÖØ-öø-ÿ]+(?:[-‐‑'’][A-Za-zÀ-ÖØ-öø-ÿ]+)*|[()[\]{}%/&+<>=−-]",
  );
  static final _word = RegExp(r'^[A-Za-zÀ-ÖØ-öø-ÿ]{2,}');
  static final _lineBreak = RegExp(r'\r?\n');
  static final _delimiters = RegExp(r'^[,.;:!?]');
  static final _spaces = RegExp(r'\s+');

  static List<RegExpMatch> _tokens(String text) => _token.allMatches(text).toList();
  static String _key(RegExpMatch token) => token.group(0)!.toLowerCase()
      .replaceAll('’', "'").replaceAll('‐', '-').replaceAll('‑', '-');

  static bool _same(List<RegExpMatch> left, int start, List<RegExpMatch> right, int count) {
    for (var j = 0; j < count; j++) {
      if (_key(left[start + j]) != _key(right[j])) return false;
    }
    return true;
  }

  static bool _strong(List<RegExpMatch> right, int count) {
    final words = right.take(count).map(_key).where(_word.hasMatch).toSet();
    return words.length >= 2 && words.fold<int>(0, (total, word) => total + word.length) >= 10;
  }

  static int _matches(List<RegExpMatch> left, List<RegExpMatch> right, int count) {
    var hits = 0;
    for (var start = 0; start <= left.length - count; start++) {
      if (_same(left, start, right, count) && ++hits > 1) break;
    }
    return hits;
  }

  static String? _merge(String left, String right) {
    final a = _tokens(left), b = _tokens(right);
    if (a.isEmpty || b.isEmpty) return null;
    final max = a.length < b.length ? a.length : b.length;
    // A narrower reread of an already captured section contributes no new
    // ingredients. Require a unique, substantial match before dropping it.
    if (b.length <= a.length && _strong(b, b.length) && _matches(a, b, b.length) == 1) {
      return left;
    }
    for (var n = max; n >= 2; n--) {
      if (!_strong(b, n) || !_same(a, a.length - n, b, n) || _matches(a, b, n) != 1) {
        continue;
      }
      if (n == b.length) return left;
      // Prefer punctuation as OCR saw it in the new reading; if the new
      // reading omitted it, preserve the old punctuation at the seam.
      final leftEnd = a.last.end;
      final rightEnd = b[n - 1].end;
      final tail = right.substring(rightEnd);
      final head = _delimiters.hasMatch(tail.trimLeft()) ? left.substring(0, leftEnd) : left;
      return '$head$tail';
    }
    return null;
  }

  static String? _mergeRows(String left, String right) {
    final a = left.split(_lineBreak);
    final b = right.split(_lineBreak);
    if (a.length < 2 || a.length > 16 || a.length != b.length) return null;
    final rows = <String>[];
    // Sideways views of the same printed paragraph overlap row by row,
    // not end-to-start as whole paragraphs. Every row must agree.
    for (var i = 0; i < a.length; i++) {
      final row = _merge(a[i], b[i]);
      if (row == null) return null;
      rows.add(row);
    }
    return rows.join('\n');
  }

  static PantryWraparoundDraft fromPhotos(List<String> photos) {
    final groups = <String>[];
    final warnings = <String, String>{};
    final unmatched = <int>[];
    var startsAtHeading = false;
    for (final (i, photo) in photos.indexed) {
      final part = PantryPrintedLabel.ingredientsPhoto(photo);
      if (part.warnings.isNotEmpty) {
        final warningKey = part.warnings.toLowerCase().replaceAll(_spaces, ' ').trim();
        warnings.putIfAbsent(warningKey, () => part.warnings);
      }
      final fragment = part.ingredients.trim();
      if (fragment.isEmpty) continue;
      if (groups.isEmpty) {
        groups.add(fragment);
        startsAtHeading = part.hasHeading;
        continue;
      }

      final last = groups.last;
      final combined = _mergeRows(last, fragment) ?? _merge(last, fragment);
      if (combined == null) {
        unmatched.add(i + 1);
        groups.add(fragment);
      } else {
        groups[groups.length - 1] = combined;
      }
    }
    return PantryWraparoundDraft(
      ingredients: groups.join('\n\n'),
      warnings: warnings.values.join('\n'),
      unmatchedPhotos: List.unmodifiable(unmatched),
      startsAtHeading: startsAtHeading,
    );
  }
}
