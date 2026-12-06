/// Removes list markers that pasted text, websites and scans bring along.
///
/// The recipe card and the printable card add their own bullet or number,
/// so a line that kept its "•" or "1." showed twice ("• • 1 cup flour",
/// "1. 1. Mix") and the scaler could not find the amount behind it.
class RecipeLines {
  const RecipeLines._();

  /// Bullet symbols and dashes, followed by spacing. "-1 cup" keeps its
  /// dash only when nothing separates it, since that is not a list marker.
  static final _bullet = RegExp(r'^\s*(?:[•·∙●○◦▪▫■□◆◇►▸➢➤✓✔☐☑]+|[-–—*+](?=\s|$))\s*');

  /// Step numbering: "1.", "2)", "3 -", "Step 4:", "(5)".
  static final _number = RegExp(
    r'^\s*(?:step\s*\d+\s*[:.)-]?|\(\d+\)|\d+\s*[.):](?=\s|$)|\d+\s+-)\s*',
    caseSensitive: false,
  );

  /// An ingredient line without leading bullets. A number is the amount,
  /// so it is never removed.
  static String ingredient(String line) {
    var text = line.trim();
    for (var previous = ''; previous != text;) {
      previous = text;
      text = text.replaceFirst(_bullet, '').trim();
    }
    return text;
  }

  /// A step without leading bullets or its own numbering.
  static String step(String line) {
    var text = line.trim();
    for (var previous = ''; previous != text;) {
      previous = text;
      text = text.replaceFirst(_bullet, '').replaceFirst(_number, '').trim();
    }
    return text;
  }

  static List<String> ingredients(Iterable<String> lines) =>
      [for (final line in lines) if (ingredient(line) case final text when text.isNotEmpty) text];

  static List<String> steps(Iterable<String> lines) =>
      [for (final line in lines) if (step(line) case final text when text.isNotEmpty) text];
}
