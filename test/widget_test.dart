import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_organizer/main.dart';

void main() {
  testWidgets('Home opens and pantry navigation works', (tester) async {
    await tester.pumpWidget(const RecipeOrganizer());
    expect(find.text("What's cooking?"), findsOneWidget);
    await tester.tap(find.text('Pantry').first);
    await tester.pumpAndSettle();
    expect(find.text('This module is not implemented yet.'), findsOneWidget);
  });
}
