import 'package:recipe_organizer/pantry_catalog.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:recipe_organizer/recipe_database.dart';
import 'package:recipe_organizer/cookbook.dart';
import 'package:recipe_organizer/pantry_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:recipe_organizer/main.dart';
import 'package:recipe_organizer/recipe_theme.dart';

void main() {
  setUp(() { RecipeStore.testDatabase = RecipeDatabase(sqlite3.openInMemory()); });
  tearDown(() { RecipeStore.testDatabase?.close(); RecipeStore.testDatabase = null; });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUp(() { PantryStore.testDatabase = PantryDatabase(sqlite3.openInMemory()); });
  tearDown(() { PantryStore.testDatabase?.close(); PantryStore.testDatabase = null; });
  testWidgets('Mobile home opens and pantry navigation works', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    expect(find.text("What's cooking?"), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    expect(find.text('Add pantry item'), findsOneWidget);
    await tester.tap(find.text('Enter item manually'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Item name'), 'Test oats');
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '2.5');
    await tester.enterText(find.widgetWithText(TextFormField, 'Storage location'), 'Top shelf');
    await tester.ensureVisible(find.text('Save item'));
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();
    expect(find.text('Test oats'), findsOneWidget);
    expect(find.text('On shelf: 2.5'), findsOneWidget);
    expect(find.text('Top shelf'), findsOneWidget);
  });

  testWidgets('Plus and minus step the quantity and never go below zero', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter item manually'));
    await tester.pumpAndSettle();
    final quantity = find.widgetWithText(TextFormField, 'Quantity');
    String value() => tester.widget<TextFormField>(quantity).controller!.text;
    final plus = find.byKey(const ValueKey('quantity-plus'));
    final minus = find.byKey(const ValueKey('quantity-minus'));
    expect(value(), '1');
    await tester.tap(plus);
    await tester.tap(plus);
    await tester.pump();
    expect(value(), '3');
    for (var i = 0; i < 3; i++) {
      await tester.tap(minus);
      await tester.pump();
    }
    expect(value(), '0');
    expect(tester.widget<IconButton>(minus).onPressed, isNull, reason: 'cannot go below zero');
    await tester.enterText(quantity, '1.5');
    await tester.pump();
    await tester.tap(plus);
    await tester.pump();
    expect(value(), '2.5');
    await tester.enterText(find.widgetWithText(TextFormField, 'Item name'), 'Test beans');
    await tester.ensureVisible(find.text('Save item'));
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();
    expect(find.text('On shelf: 2.5'), findsOneWidget);
  });

  testWidgets('Manual barcode lookup opens the saved item without changing stock', (tester) async {
    PantryStore.testDatabase!.put(const PantryItem(
      name: 'Test oats', quantity: 2, barcode: '036000291452',
    ));
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find or add by barcode'));
    await tester.pumpAndSettle();
    final digits = find.widgetWithText(TextFormField, 'Barcode digits');
    await tester.enterText(digits, '036000291453');
    await tester.tap(find.text('Look up'));
    await tester.pumpAndSettle();
    expect(find.text('Check all the digits on the barcode'), findsOneWidget);
    await tester.enterText(digits, '0036000291452');
    await tester.tap(find.text('Look up'));
    await tester.pumpAndSettle();
    expect(find.text('Edit pantry item'), findsOneWidget);
    expect(PantryStore.testDatabase!.load().single.quantity, 2);
  });

  testWidgets('An unknown barcode pre-fills a new item without saving it', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find or add by barcode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Barcode digits'), '96385074');
    await tester.tap(find.text('Look up'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextFormField, 'Product barcode (optional)');
    expect(tester.widget<TextFormField>(field).controller!.text, '96385074');
    expect(PantryStore.testDatabase!.load(), isEmpty);
  });

  testWidgets('Online lookup is opt-in and fills only draft name and package size', (tester) async {
    final requests = <String>[];
    PantryCatalog.testLookup = (barcode) async {
      requests.add(barcode);
      return const PantryProductSuggestion(name: 'Example Oats', brand: 'Example Mills', packageSize: '350 g');
    };
    addTearDown(() => PantryCatalog.testLookup = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(580, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Pantry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find or add by barcode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Barcode digits'), '96385074');
    await tester.tap(find.text('Look up'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    final quantity = find.widgetWithText(TextFormField, 'Quantity');
    await tester.enterText(quantity, '3');
    await tester.ensureVisible(find.text('Look up online'));
    await tester.tap(find.text('Look up online'));
    await tester.pumpAndSettle();
    expect(requests, ['96385074']);
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Item name')).controller!.text, 'Example Oats');
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Brand (optional)')).controller!.text, 'Example Mills');
    final size = find.widgetWithText(TextFormField, 'Package size (optional)');
    expect(tester.widget<TextFormField>(size).controller!.text, '350 g');
    await tester.ensureVisible(size);
    await tester.enterText(size, '12 oz (340 g)');
    expect(tester.widget<TextFormField>(quantity).controller!.text, '3');
    expect(PantryStore.testDatabase!.load(), isEmpty);
    await tester.tap(find.text('Save item'));
    await tester.pumpAndSettle();
    final saved = PantryStore.testDatabase!.findBarcode('96385074').single;
    expect([saved.name, saved.brand, saved.packageSize, saved.quantity],
        ['Example Oats', 'Example Mills', '12 oz (340 g)', 3]);
  });

  testWidgets('Wide layout uses desktop navigation', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const RecipeOrganizer());
    expect(MediaQuery.sizeOf(tester.element(find.byType(KitchenHome))).width, 1280);
    await tester.pumpAndSettle();
    expect(MediaQuery.sizeOf(tester.element(find.byType(KitchenHome))).width, 1280);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Recipes')));
    await tester.pumpAndSettle();
    expect(find.text('New recipe'), findsOneWidget);
  });

  testWidgets('A scanned recipe offers direct transcript import without OCR', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RecipeEditor(key: ValueKey('new'))));
    expect(find.text('Import transcription for these scans'), findsNothing);
    const recipe = Recipe(id: 'fixture', title: 'Test card', ingredients: [], steps: [],
        sourceImageBase64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//8/AAX+Av4N70a4AAAAAElFTkSuQmCC');
    await tester.pumpWidget(const MaterialApp(home: RecipeEditor(key: ValueKey('scan'), recipe: recipe)));
    final action = find.widgetWithText(TextButton, 'Import transcription for these scans');
    expect(action, findsOneWidget);
    expect(tester.widget<TextButton>(action).onPressed, isNotNull);
  });

  test('Ten distinct palettes keep text readable in light and dark modes', () {
    double contrast(Color first, Color second) {
      final a = first.computeLuminance() + .05;
      final b = second.computeLuminance() + .05;
      return a > b ? a / b : b / a;
    }

    expect(RecipeTheme.values, hasLength(10));
    for (final brightness in Brightness.values) {
      final schemes = RecipeTheme.values.map((palette) => palette.colors(brightness)).toList();
      expect(schemes.map((scheme) => scheme.primary).toSet(), hasLength(10));
      for (final scheme in schemes) {
        expect(scheme.brightness, brightness);
        expect(contrast(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(4.5));
        expect(contrast(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('Appearance restores the chosen palette and brightness when reopened', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Color themes'));
    await tester.pumpAndSettle();
    final last = find.text('Espresso');
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark theme'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const RecipeOrganizer());
    await tester.pumpAndSettle();
    final material = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(material.themeMode, ThemeMode.dark);
    expect(material.theme!.colorScheme, RecipeTheme.espresso.colors(Brightness.light));
    expect(material.darkTheme!.colorScheme, RecipeTheme.espresso.colors(Brightness.dark));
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
