import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart' show PdfRect;
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_pdf_text_layer.dart';

void main() {
  test('embedded glyph positions keep columns in reading order', () {
    const pageHeight = 700.0;
    final buffer = StringBuffer();
    final boxes = <PdfRect>[];
    void word(String value, double x, double y) {
      if (buffer.isNotEmpty) {
        buffer.write(' ');
        boxes.add(const PdfRect(0, 0, 0, 0));
      }
      buffer.write(value);
      for (var i = 0; i < value.length; i++) {
        boxes.add(PdfRect(x + i * 3, pageHeight - y, x + i * 3 + 3,
            pageHeight - y - 8));
      }
    }

    word('Roasted', 20, 8);
    word('Pepper', 49, 8);
    word('&', 71, 8);
    word('Bean', 78, 8);
    word('Bowls', 95, 8);
    word('Ingredients', 20, 30);
    word('Steps', 220, 30);
    word('1', 20, 50);
    word('cup', 28, 50);
    word('rice', 42, 50);
    word('1', 220, 50);
    word('Rinse.', 232, 50);
    word('½', 20, 70);
    word('cup', 28, 70);
    word('water', 42, 70);
    word('2', 220, 70);
    word('Simmer.', 232, 70);
    final source = RecipePdfTextLayer.arrange(buffer.toString(), boxes, pageHeight);
    final draft = RecipeTextDraft.parse(source);
    expect(draft.title, 'Roasted Pepper & Bean Bowls');
    expect(draft.ingredients, ['1 cup rice', '½ cup water']);
    expect(draft.steps, ['1 Rinse.', '2 Simmer.']);
  });

  test('missing glyph positions keep source text', () {
    const raw = 'Ingredients\n1 tsp salt\nSteps\nMix.';
    expect(RecipePdfTextLayer.arrange(raw, [], 700), raw);
  });
}
