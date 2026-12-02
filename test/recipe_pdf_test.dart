import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_pdf.dart';

void main() {
  test('Recipe cards generate PDF bytes without changing recipe', () async {
    const recipe = Recipe(id: 'test', title: 'Family bread', ingredients: ['1½ cups flour'], steps: ['Mix', 'Bake'], servings: 4, notes: 'Family favorite');
    for (final format in [PdfPageFormat(288,432), PdfPageFormat(360,504), PdfPageFormat.letter, PdfPageFormat.a4]) {
      final bytes = await RecipePdf.generate(recipe, format, servings: 8, units: 'Metric');
      expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
      expect(bytes.length, greaterThan(100));
    }
    expect(recipe.ingredients.single, '1½ cups flour');
    expect(recipe.servings, 4);
  });
  test('Long recipes generate on small cards', () async {
    final recipe = Recipe(id: 'long', title: 'Long recipe', ingredients: List.filled(80, '1 cup flour'), steps: List.filled(40, 'Mix thoroughly.'));
    final bytes = await RecipePdf.generate(recipe, PdfPageFormat(288,432), classic: true, notes: false);
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
  });
}
