import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/recipe_pdf.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('PDF defaults accept valid settings and isolate corrupt preferences', () async {
    SharedPreferences.setMockInitialValues({'pdf.size':'Custom','pdf.units':'Metric','pdf.width':99.0,'pdf.height':'bad','pdf.fontSize':12.0,'pdf.notes':false,'pdf.landscape':true,'pdf.accent':123});
    final saved = PdfTemplateDefaults.read(await SharedPreferences.getInstance());
    expect(saved.size, 'Custom');
    expect(saved.units, 'Metric');
    expect(saved.width, 16);
    expect(saved.height, 7);
    expect(saved.fontSize, 12);
    expect(saved.notes, false);
    expect(saved.landscape, true);
    expect(saved.accentColor, 0xff42654b);
  });

  test('Custom landscape card supports accent and text customization', () async {
    const recipe = Recipe(id: 'custom', title: 'Soup', ingredients: ['2 cups water'], steps: ['Simmer'], servings: 2, notes: 'Optional note');
    final format = PdfPageFormat(4.5 * 72, 6.5 * 72).landscape;
    expect(format.width, greaterThan(format.height));
    final bytes = await RecipePdf.generate(recipe, format, accentColor: 0xff9a5038, fontSize: 15, details: false, notes: false);
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
    expect(recipe.notes, 'Optional note');
  });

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
