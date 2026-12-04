import 'dart:io';

import 'package:recipe_organizer/website_recipe_import.dart';

Future<void> main() async {
  const links = [
    'https://www.snixykitchen.com/gluten-free-fried-fish/',
    'https://chefjeanpierre.com/butter-recipes/how-to-make-french-butter/',
  ];
  for (final link in links) {
    final host = Uri.parse(link).host;
    try {
      final draft = await WebsiteRecipeImport.fetch(link);
      stdout.writeln('$host: imported ${draft.ingredients.length} ingredients and ${draft.steps.length} steps.');
    } on FormatException catch (error) {
      stderr.writeln('$host: ${error.message}');
      exitCode = 1;
    } catch (error) {
      stderr.writeln('$host: ${error.runtimeType}');
      exitCode = 1;
    }
  }
}
