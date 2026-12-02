import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/main.dart';

void main() {
  testWidgets('Mobile home opens and pantry navigation works', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    expect(find.text("What's cooking?"), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    expect(find.text('This module is not implemented yet.'), findsOneWidget);
  });

  testWidgets('Wide layout uses desktop navigation', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const RecipeOrganizer());
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Recipes')));
    await tester.pumpAndSettle();
    expect(find.text('This module is not implemented yet.'), findsOneWidget);
  });

  testWidgets('Appearance menu switches to dark theme', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark theme'));
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, ThemeMode.dark);
  });
}
