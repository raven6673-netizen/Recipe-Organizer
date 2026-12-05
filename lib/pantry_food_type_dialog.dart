import 'package:flutter/material.dart';

import 'pantry_food_type.dart';

/// What the "Counts as" dialog returns: a new type, or back to automatic.
sealed class FoodTypeChoice {
  const FoodTypeChoice();
}

class SetFoodType extends FoodTypeChoice {
  const SetFoodType(this.type);
  final String type;
}

class AutomaticFoodType extends FoodTypeChoice {
  const AutomaticFoodType();
}

/// The short line under a pantry item's name: "counts as black pepper",
/// with where that came from.
String foodTypeLine(PantryFoodType type) {
  final source = switch (type.source) {
    PantryFoodTypeSource.household => 'you set this',
    PantryFoodTypeSource.nameAndLabel => 'label agrees',
    PantryFoodTypeSource.label => 'from the label',
    PantryFoodTypeSource.category => 'from the category',
    PantryFoodTypeSource.name => null,
  };
  return 'Counts as ${type.type}${source == null ? '' : ' · $source'}';
}

/// Lets the household correct what a pantry product is for recipes.
class FoodTypeDialog extends StatefulWidget {
  const FoodTypeDialog({super.key, required this.itemName, required this.current});
  final String itemName;
  final PantryFoodType? current;

  @override
  State<FoodTypeDialog> createState() => _FoodTypeDialogState();
}

class _FoodTypeDialogState extends State<FoodTypeDialog> {
  late final _text = TextEditingController(text: widget.current?.type ?? '');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _value => _text.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('What is ${widget.itemName}?'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Recipes find this item by these words, for example “black pepper” or “olive oil”.'),
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('food-type-field'),
        controller: _text,
        autofocus: true,
        maxLength: 60,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(labelText: 'Counts as'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (_value.isNotEmpty) Navigator.pop(context, SetFoodType(_value));
        },
      ),
    ]),
    actions: [
      if (widget.current?.source == PantryFoodTypeSource.household)
        TextButton(
          onPressed: () => Navigator.pop(context, const AutomaticFoodType()),
          child: const Text('Work it out again'),
        ),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _value.isEmpty ? null : () => Navigator.pop(context, SetFoodType(_value)),
        child: const Text('Save'),
      ),
    ],
  );
}
