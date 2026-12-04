import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/website_recipe_import.dart';

void main() {
  test('imports a JSON-LD graph and nested steps without changing quantities', () {
    const document = '''
<script type="application/ld+json">{"broken": }</script>
<script type="application/ld+json">
{"@graph":[{"@type":"WebPage"},{"@type":["CreativeWork","https://schema.org/Recipe"],
"name":"Test Bread &amp; Jam","recipeIngredient":["1 ½ cups flour","½ tsp salt"],
"recipeInstructions":[{"@type":"HowToSection","name":"Bake","itemListElement":[
{"@type":"HowToStep","text":"Mix the ingredients."},
{"@type":"HowToStep","text":"Bake at <b>350°F</b> for 12 minutes."}]}]}]}
</script>''';
    final source = Uri.parse('https://recipes.example/bread?tracking=private#recipe');
    final draft = WebsiteRecipeImport.parse(document, source);
    expect(draft.title, 'Test Bread & Jam');
    expect(draft.ingredients, ['1 ½ cups flour', '½ tsp salt']);
    expect(draft.steps, ['Mix the ingredients.', 'Bake at 350°F for 12 minutes.']);
    expect(draft.source.toString(), 'https://recipes.example/bread');
  });

  test('imports servings, times, and notes from the matching recipe card', () {
    const document = '''
<script type="application/ld+json">
{"@type":"Recipe","name":"Test Bread","recipeIngredient":["flour"],
"recipeInstructions":"Mix and bake.","recipeYield":["4","4 servings"],
"prepTime":"PT5M","cookTime":"PT1H10M","totalTime":"PT2H",
"tips":["Let it cool."],"substitutions":"Use whole wheat flour."}
</script>
<div class="wprm-recipe-container">
  <h2 class="wprm-recipe-name">Another Bread</h2>
  <div class="wprm-recipe-notes">Unrelated note.</div>
</div>
<div class="wprm-recipe-container">
  <h2 class="wprm-recipe-name">Test Bread</h2>
  <div class="wprm-recipe-notes"><p>Toast before serving.</p><p>Freeze leftovers.</p></div>
  <div class="recipe-tips">Let it cool.</div>
</div>''';
    final draft = WebsiteRecipeImport.parse(document, Uri.parse('https://example.com'));
    expect(draft.servings, 4);
    expect(draft.prepMinutes, 5);
    expect(draft.cookMinutes, 70);
    expect(draft.notes, 'Tips\nLet it cool.\n\nSubstitutions\nUse whole wheat flour.'
        '\n\nNotes\nToast before serving. Freeze leftovers.');
    expect(draft.reviewText, contains('Servings: 4\nPreparation: 5 min\nCooking: 70 min'));
    expect(draft.reviewText, contains('Website notes\nTips'));
  });

  test('leaves weight yields and unspecified times out of serving and time fields', () {
    const document = '''
<script type="application/ld+json">
{"@type":"Recipe","name":"Butter","recipeIngredient":["cream"],"recipeInstructions":"Churn.",
"recipeYield":"12 ounces","totalTime":"PT30M","prepTime":"PT0M"}
</script>''';
    final draft = WebsiteRecipeImport.parse(document, Uri.parse('https://example.com'));
    expect(draft.servings, isNull);
    expect(draft.prepMinutes, 0);
    expect(draft.cookMinutes, isNull);
    expect(draft.notes, isEmpty);
  });

  test('rejects missing ingredients rather than inventing a recipe', () {
    const incomplete = '''
<script type="application/ld+json">
{"@type":"Recipe","name":"Bread","recipeInstructions":"Mix and bake."}
</script>''';
    expect(() => WebsiteRecipeImport.parse(incomplete, Uri.parse('https://example.com')),
        throwsFormatException);
  });

  test('restricts URL imports to public HTTPS and rejects internal destinations', () {
    expect(WebsiteRecipeImport.validateUrl('https://example.com/food#recipe').fragment, isEmpty);
    for (final url in ['http://example.com', 'https://me:pw@example.com',
        'https://127.0.0.1', 'https://[::1]', 'https://home.local', 'https://example.com:8080']) {
      expect(() => WebsiteRecipeImport.validateUrl(url), throwsFormatException);
    }
    for (final address in ['127.0.0.1', '10.0.0.1', '192.168.1.1', '169.254.169.254',
        '100.64.1.1', '::1', '::ffff:127.0.0.1', 'fd00::1', '2001:db8::1']) {
      expect(WebsiteRecipeImport.isPublic(InternetAddress(address)), isFalse);
    }
    expect(WebsiteRecipeImport.isPublic(InternetAddress('8.8.8.8')), isTrue);
    expect(WebsiteRecipeImport.isPublic(InternetAddress('2606:4700::1111')), isTrue);
  });
}
