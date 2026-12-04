String suggestPantryCategory(String product) {
  final name = product.toLowerCase();
  for (final (category, pattern) in [
    (
      'Spices & seasonings',
      r'\b(spice|seasoning|rub|salt|pepper|paprika|cinnamon|cloves|cumin|oregano|basil|parsley|marjoram|chives|coriander|thyme|tenderizer|celery seed|onion powder|garlic powder)\b'
    ),
    (
      'Sauces & condiments',
      r'\b(sauce|mustard|ketchup|vinegar|dressing|mayonnaise|relish)\b'
    ),
    (
      'Baking',
      r'\b(vanilla|flour|yeast|baking powder|baking soda|cocoa|sugar)\b'
    ),
    ('Grains & pasta', r'\b(rice|pasta|noodles|oats|quinoa|cereal)\b'),
    (
      'Canned & jarred',
      r'\b(canned|cannellini|chickpeas|pickles|olives|broth)\b'
    ),
    ('Oils', r'\b(oil|ghee)\b'),
  ]) {
    if (RegExp(pattern).hasMatch(name)) return category;
  }
  return '';
}
