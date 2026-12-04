import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/website_recipe_import.dart';

void main() {
  test('keeps formatting inside authored steps and ingredients out of them', () {
    final doc = '<script type="application/ld+json">${jsonEncode({
      '@type': 'Recipe',
      'name': 'Sample pasta',
      'recipeIngredient': ['2 onions, thinly sliced'],
      'recipeInstructions': [
        {
          '@type': 'HowToSection', 'name': 'For the pasta:',
          'itemListElement': [
            {'@type': 'HowToStep', 'text': '<p>Boil the pasta.</p><p>Reserve\n½ cup of water.</p>'},
            {'@type': 'HowToStep', 'text': 'Drain.<br>Set aside.'},
          ],
        },
        {
          '@type': 'HowToSection', 'name': 'To store:',
          'itemListElement': [{'@type': 'HowToStep', 'text': 'Refrigerate leftovers.'}],
        },
      ],
    })}</script>';
    final draft = WebsiteRecipeImport.parse(doc, null);
    expect(draft.steps, [
      'Boil the pasta. Reserve ½ cup of water.',
      'Drain. Set aside.',
      'Refrigerate leftovers.',
    ]);
    expect(draft.ingredients, ['2 onions, thinly sliced']);
  });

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

  test('reads saved website HTML offline and does not use local paths as sources', () async {
    const page = '''
<link rel="canonical" href="https://recipes.example/fish/?private=123">
<script type="application/ld+json">
{"@graph":[{"@type":"Recipe","name":"Sample fish",
"recipeIngredient":["2 fillets"],"recipeInstructions":[{"@type":"HowToStep","text":"Cook the fish."}]}]}
</script>
<img src="https://images.example/do-not-fetch.png">''';
    final draft = await WebsiteRecipeImport.openSavedHtml(Stream.value(utf8.encode(page)));
    expect(draft.title, 'Sample fish');
    expect(draft.ingredients, ['2 fillets']);
    expect(draft.steps, ['Cook the fish.']);
    expect(draft.source.toString(), 'https://recipes.example/fish/');
    final local = page.replaceFirst('https://recipes.example/fish/?private=123', 'file:///home/private.html');
    final withoutSource = await WebsiteRecipeImport.openSavedHtml(Stream.value(utf8.encode(local)));
    expect(withoutSource.source, isNull);
    expect(withoutSource.reviewText, isNot(contains('private.html')));
    await expectLater(
      WebsiteRecipeImport.openSavedHtml(Stream.value(List<int>.filled(WebsiteRecipeImport.maxBytes + 1, 0))),
      throwsFormatException,
    );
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
