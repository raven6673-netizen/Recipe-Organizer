import 'dietary_watch.dart';
import 'pantry_printed_label.dart';

enum PantryDietFlag { noClaim, printedClaim, ingredient, advisory, conflicting }

/// Compatibility helpers for the original two package checks.
class PantryDietary {
  const PantryDietary._(this._gluten, this._dairy);
  final DietaryCheck _gluten, _dairy;

  PantryDietFlag get gluten => _flag(_gluten.status);
  PantryDietFlag get dairy => _flag(_dairy.status);

  static PantryDietary fromLabel(Map<PantryLabelField, String> label) {
    DietaryCheck check(DietaryWatch watch) => DietaryCheck.fromLabel(
      watch,
      claims: label[PantryLabelField.claims] ?? '',
      ingredients: label[PantryLabelField.ingredients] ?? '',
    );
    return PantryDietary._(
      check(DietaryWatch.gluten),
      check(DietaryWatch.dairy),
    );
  }

  String get glutenLabel => _gluten.message;
  String get dairyLabel => _dairy.message;

  static PantryDietFlag _flag(DietaryStatus flag) => switch (flag) {
    DietaryStatus.unknown => PantryDietFlag.noClaim,
    DietaryStatus.printedFree => PantryDietFlag.printedClaim,
    DietaryStatus.ingredient => PantryDietFlag.ingredient,
    DietaryStatus.advisory => PantryDietFlag.advisory,
    DietaryStatus.conflict => PantryDietFlag.conflicting,
  };
}
