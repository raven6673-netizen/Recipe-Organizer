import 'pantry_printed_label.dart';

class PantryWraparoundDraft {
  const PantryWraparoundDraft({
    required this.ingredients,
    required this.warnings,
    required this.unmatchedPhotos,
    required this.startsAtHeading,
  });

  final String ingredients, warnings;
  /// One-based number of each photo whose leading text could not be joined.
  final List<int> unmatchedPhotos;
  final bool startsAtHeading;

  static final _word = RegExp(r'\S+');

  /// Only remove an exact suffix/prefix overlap, ignoring case and whitespace.
  /// Never silently fuzzy-match, repair words, or discard unmatched fragments.
  static PantryWraparoundDraft fromPhotos(List<String> photos) {
    var ingredients = '';
    final warnings = <String>{};
    final unmatched = <int>[];
    var startsAtHeading = false;
    for (final (i, photo) in photos.indexed) {
      final part = PantryPrintedLabel.ingredientsPhoto(photo);
      if (part.warnings.isNotEmpty) warnings.add(part.warnings);
      final fragment = part.ingredients.trim();
      if (fragment.isEmpty) continue;
      if (ingredients.isEmpty) {
        ingredients = fragment;
        startsAtHeading = part.hasHeading;
        continue;
      }

      final left = _word.allMatches(ingredients).toList();
      final right = _word.allMatches(fragment).toList();
      final max = left.length < right.length ? left.length : right.length;
      var overlap = 0;
      for (var count = max; count >= 2; count--) {
        final start = left.length - count;
        var same = true;
        for (var j = 0; j < count; j++) {
          if (left[start + j].group(0)!.toLowerCase() !=
              right[j].group(0)!.toLowerCase()) {
            same = false;
            break;
          }
        }
        if (same && right[count - 1].end - right.first.start >= 10) {
          overlap = count;
          break;
        }
      }
      if (overlap == 0) {
        unmatched.add(i + 1);
        ingredients = '$ingredients\n\n$fragment';
      } else {
        ingredients += fragment.substring(right[overlap - 1].end);
      }
    }
    return PantryWraparoundDraft(
      ingredients: ingredients,
      warnings: warnings.join('\n'),
      unmatchedPhotos: List.unmodifiable(unmatched),
      startsAtHeading: startsAtHeading,
    );
  }
}
