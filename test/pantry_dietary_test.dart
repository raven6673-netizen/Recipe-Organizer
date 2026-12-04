import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/pantry.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:recipe_organizer/pantry_dietary.dart';
import 'package:recipe_organizer/pantry_printed_label.dart';
import 'package:sqlite3/sqlite3.dart';

PantryDietary flags({String claims = '', String ingredients = ''}) => PantryDietary.fromLabel({
  PantryLabelField.claims: claims,
  PantryLabelField.ingredients: ingredients,
});

void main() {
  test('shows explicit printed claims but never assumes missing claims', () {
    final claim = flags(claims: 'Certified gluten free\nDairy-free', ingredients: 'Rice flour, sea salt');
    expect(claim.gluten, PantryDietFlag.printedClaim);
    expect(claim.dairy, PantryDietFlag.printedClaim);
    expect(flags(ingredients: 'Rice flour, coconut milk').gluten, PantryDietFlag.noClaim);
    expect(flags(ingredients: 'Rice flour, coconut milk').dairy, PantryDietFlag.noClaim);
    expect(flags(claims: 'No wheat ingredients').gluten, PantryDietFlag.noClaim);
    expect(flags(claims: 'Produced on a dedicated gluten free line.').gluten,
        PantryDietFlag.noClaim);
    expect(flags(claims: 'Lactose-free', ingredients: 'Lactose-free milk').dairy,
        PantryDietFlag.ingredient);
  });

  test('flags ingredients and keeps advisory cross-contact distinct', () {
    final ingredients = flags(ingredients: 'Durum semolina, whey, salt');
    expect(ingredients.gluten, PantryDietFlag.ingredient);
    expect(ingredients.dairy, PantryDietFlag.ingredient);
    final warning = flags(claims: 'May contain\nmilk and wheat.');
    expect(warning.gluten, PantryDietFlag.advisory);
    expect(warning.dairy, PantryDietFlag.advisory);
    expect(flags(claims: 'Contains milk.').dairy, PantryDietFlag.ingredient);
  });

  test('a conflicting or explicitly negative label cannot appear clear', () {
    expect(flags(claims: 'Gluten-free. May contain wheat.').gluten, PantryDietFlag.conflicting);
    expect(flags(claims: 'Dairy-free', ingredients: 'Whey protein').dairy, PantryDietFlag.conflicting);
    expect(flags(claims: 'Not gluten-free.').gluten, PantryDietFlag.advisory);
    expect(flags(claims: 'Gluten free\nMade in a facility that handles wheat.').gluten,
        PantryDietFlag.conflicting);
  });

  test('captures both free-from phrases as explicit front-label text', () {
    expect(PantryPrintedLabel.frontClaims('EXAMPLE\nGLUTEN FREE\nDAIRY-FREE\nNet wt 12 oz'),
        'GLUTEN FREE\nDAIRY-FREE');
  });

  testWidgets('pantry shows dietary flags, then opens a dedicated Nutrition Facts section', (tester) async {
    final db = PantryDatabase(sqlite3.openInMemory());
    PantryStore.testDatabase = db;
    addTearDown(() { PantryStore.testDatabase = null; db.close(); });
    db.put(const PantryItem(name: 'Example product', quantity: 1, printedLabel: {
      PantryLabelField.claims: 'Gluten free',
      PantryLabelField.nutrition: 'Nutrition Facts\n3 servings per container\nServing size 40 g\nCalories 150\nTotal Fat 2g 3%',
    }));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: Pantry()),
    )));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Gluten-free claim · Package'), findsOneWidget);
    expect(find.text('No dairy-free claim recorded'), findsNothing);
    await tester.tap(find.text('Nutrition Facts'));
    await tester.pumpAndSettle();
    expect(find.text('Serving size 40 g'), findsOneWidget);
    expect(find.text('Calories'), findsOneWidget);
    expect(find.text('150'), findsOneWidget);
    expect(find.text('3%'), findsOneWidget);
  });
}
