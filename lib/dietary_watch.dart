// Household watch categories, not a list of medically recognized allergens.
// Keep persisted identifiers stable. Never treat a missing match as clearance.
enum DietaryWatch {
  gluten(
    'Gluten',
    'GF',
    r'wheat|barley|rye|triticale|spelt|durum|semolina|farro|bulgur|einkorn|emmer|gluten|malt(?:ed)?',
    r'gluten',
  ),
  dairy(
    'Dairy / milk',
    'DA',
    r'dairy|milk|whey|casein(?:ate)?s?|lactose|buttermilk|butter|ghee|cream|cheese|yog[hu]?urt|curds?|kefir',
    r'dairy',
  ),
  wheat(
    'Wheat',
    'WH',
    r'wheat|spelt|durum|semolina|farro|bulgur|einkorn|emmer|kamut',
    r'wheat',
  ),
  treeNuts(
    'Tree nuts',
    'TN',
    r'tree nuts?|almonds?|cashews?|walnuts?|pecans?|pistachios?|hazelnuts?|filberts?|macadamias?|brazil nuts?|pine nuts?',
    r'tree[ -]nut',
  ),
  nutOil(
    'Nut oil',
    'NO',
    r'(?:nut|peanut|groundnut|almond|walnut|hazelnut|pistachio|macadamia|pecan|cashew|brazil nut)[ -]oil',
    null,
  ),
  peanuts('Peanuts', 'PN', r'peanuts?|groundnuts?|arachis', r'peanut'),
  soy('Soy', 'SY', r'soya?|soybeans?|edamame|tofu|tempeh|miso', r'soy(?:a)?'),
  egg('Egg', 'EG', r'eggs?|egg whites?|albumen|ovalbumin', r'egg'),
  lactose('Lactose', 'LA', r'lactose', r'lactose'),
  seafood('Seafood', 'SF', r'seafood|shellfish', r'seafood'),
  crustacean(
    'Crustaceans',
    'CR',
    r'crustaceans?|shrimp|prawns?|crabs?|lobsters?|crawfish|crayfish|krill',
    r'crustacean',
  ),
  mollusc(
    'Molluscs',
    'MO',
    r'mollus[ck]s?|oysters?|clams?|mussels?|scallops?|squid|calamari|octopus|abalone|snails?|conch',
    r'mollus[ck]',
  ),
  fish(
    'Fish',
    'FI',
    r'fish|salmon|tuna|anchov(?:y|ies)|cod|tilapia|trout|haddock|sardines?|mackerel|halibut|pollock|herring|catfish',
    r'fish',
  ),
  sesame('Sesame', 'SE', r'sesame|tahini|benne|gingelly', r'sesame'),
  lupin('Lupin', 'LU', r'lupins?|lupines?|lupini', r'lupin'),
  celery('Celery', 'CE', r'celery|celeriac', r'celery'),
  mustard('Mustard', 'MU', r'mustard', r'mustard'),
  sulfite(
    'Sulfites',
    'SO₂',
    r'sul(?:f|ph)ites?|(?:metabi|bi)sul(?:f|ph)ites?|sul(?:f|ph)ur dioxide',
    r'sul(?:f|ph)ite',
  ),
  corn('Corn', 'CO', r'corn|maize|hominy|polenta', r'corn'),
  mushroom(
    'Mushrooms',
    'MS',
    r'mushrooms?|shiitake|portobello|porcini|cremini|chanterelles?',
    r'mushroom',
  ),
  honey('Honey', 'HO', r'honey|honeycomb', r'honey'),
  palmOil(
    'Palm oil',
    'PO',
    r'palm(?:[ -]kernel)?[ -]oil|palm olein',
    r'palm[ -]oil',
  ),
  sodium('Sodium', 'Na', r'sodium|salt', r'sodium'),
  alcohol(
    'Alcohol',
    'AL',
    r'alcohol|ethanol|wine|beer|brandy|rum|bourbon|whisk(?:e)?y|vodka|sherry|liqueur',
    r'alcohol',
  ),
  sugar('Sugar', 'SU', r'sugars?|sucrose|dextrose|fructose|glucose', r'sugar'),
  transFat(
    'Trans fat',
    'TF',
    r'trans[ -]fats?|partially hydrogenated',
    r'trans[ -]fat',
  ),
  meat(
    'Meat',
    'ME',
    r'meat|beef|pork|chicken|turkey|lamb|mutton|veal|venison|bacon|ham|duck|bison|gelatin|lard',
    r'meat',
  ),
  caffeine('Caffeine', 'CA', r'caffeine|coffee|guarana|espresso', r'caffeine');

  const DietaryWatch(this.label, this.mark, this.terms, this.freeTerm);
  final String label, mark, terms;
  final String? freeTerm;

  static const defaults = {gluten, dairy};
}

enum DietaryStatus { unknown, printedFree, ingredient, advisory, conflict }

class DietaryCheck {
  DietaryCheck._(this.category, this.status, this.recipe);
  final DietaryWatch category;
  final DietaryStatus status;
  final bool recipe;

  static const _separator = r'[\s‐‑–-]+';
  static final _warning = RegExp(
    r'\b(?:may\s+(?:also\s+)?contain|may be present|shared (?:line|equipment)|facilit(?:y|ies)|equipment|handles|cross[ -]contact|traces of)\b',
    caseSensitive: false,
  );
  static final _split = RegExp(
    r'[.!;]+(?=\s|$)|(?=\b(?:may (?:also )?contain|allergens?\s*:|contains\s*:|(?:made|manufactured|processed|produced|packed)\s+(?:in|on|with)\b))',
    caseSensitive: false,
  );
  static final _plantDairy = RegExp(
    r'\b(?:coconut|oat|soy|soya|almond|rice|cashew|pea|hemp|plant[- ]based|peanut|sunflower|cocoa|cacao|shea|apple)\s+(?:milk|butter|cream|cheese|yog[hu]?urt)\b',
    caseSensitive: false,
  );
  static final _nonMeat = RegExp(
    r'\b(?:coconut|chicken of the woods|beefsteak tomato)\b',
    caseSensitive: false,
  );
  static final _ignoreSodium = RegExp(
    r'\b(?:unsalted|no (?:added )?(?:salt|sodium))\b',
    caseSensitive: false,
  );
  static final _sugarAlcohol = RegExp(
    r'\bsugar alcohols?\b',
    caseSensitive: false,
  );
  static final _nonGluten = RegExp(
    r'\b(?:gluten[ -]free|wheat[ -]free|buckwheat)\b',
    caseSensitive: false,
  );
  static final _nonDairy = RegExp(
    r'\b(?:dairy[ -]free|milk[ -]free|non[ -]?dairy|lactose[ -]free)\b',
    caseSensitive: false,
  );
  static final _startFree = <DietaryWatch, RegExp>{
    for (final watch in DietaryWatch.values)
      if (watch.freeTerm != null)
        watch: RegExp(
          r'^\s*(?:[✓✔]\s*|certified\s+)*(?:'
          '${watch.freeTerm!})$_separator'
          r'free(?:\s*(?:[✓✔®™]|\((?:certified|gf)\)))*\s*$',
          caseSensitive: false,
        ),
  };
  static final _removeFree = <DietaryWatch, RegExp>{
    for (final watch in DietaryWatch.values)
      if (watch.freeTerm != null)
        watch: RegExp(
          r'\b(?:' '${watch.freeTerm!})$_separator' r'free\b',
          caseSensitive: false,
        ),
  };
  static final _terms = <DietaryWatch, RegExp>{
    for (final watch in DietaryWatch.values)
      watch: RegExp(r'\b(?:' + watch.terms + r')\b', caseSensitive: false),
  };
  static final _negativeSource = <DietaryWatch, RegExp>{
    for (final watch in DietaryWatch.values)
      watch: RegExp(
        r'\b(?:does not contain|contains? no|no|without|free from)\s+(?:added\s+)?(?:' +
            watch.terms +
            r')(?:\s+ingredients?)?\b',
        caseSensitive: false,
      ),
  };
  static final _negated = RegExp(
    r"\b(?:not|isn't|isn’t)\s+(?:certified\s+)?",
    caseSensitive: false,
  );

  static bool isStandaloneFreeClaim(String line) => _startFree.values.any(
    (pattern) => pattern.hasMatch(line.replaceAll(RegExp(r'[.!]+$'), '')),
  );

  /// Extract explicit product certifications from published claim text.
  static Map<DietaryWatch, String> websiteCertifications(String text) {
    final clauses = text.split(RegExp(r'[\r\n;•]+|(?<=[.!?])\s+'));
    return {
      for (final watch in DietaryWatch.values)
        if (watch.freeTerm != null)
          for (final clause in clauses)
            if (_websiteCertification[watch]!.firstMatch(clause.trim())
                case final match?)
              watch: 'Certified ${match.group(1)!.toLowerCase()}-free',
    };
  }

  static final _websiteDeclaration = RegExp(
    r'^\s*(?:contains|may\s+contain|allergens?)(?:\s*:\s*|\s+)(.+)$',
    caseSensitive: false,
  );
  static final _allergenSeparator =
      RegExp(r'[,;]|\s+and\s+', caseSensitive: false);

  /// Keep explicit website warnings for allergens outside the built-in icons.
  static Set<String> otherWebsiteAllergens(String claims) {
    final others = <String>{};
    for (final line in claims.split(RegExp(r'[\r\n]+'))) {
      final declaration = _websiteDeclaration.firstMatch(line)?.group(1);
      if (declaration == null ||
          RegExp(r'^\s*(?:no|none|not|free)\b', caseSensitive: false)
              .hasMatch(declaration)) {
        continue;
      }
      for (final part in declaration.split(_allergenSeparator)) {
        final name = part.trim().replaceFirst(RegExp(r'[.!]+$'), '');
        if (name.isEmpty ||
            name.length > 80 ||
            RegExp(r'^(?:no|none|not|free)\b|\bfree$', caseSensitive: false)
                .hasMatch(name)) {
          continue;
        }
        if (!_terms.values.any((pattern) => pattern.hasMatch(name))) {
          others.add(name);
        }
      }
    }
    return others;
  }

  static final _websiteCertification = {
    for (final watch in DietaryWatch.values)
      if (watch.freeTerm != null)
        watch: RegExp(
          r'^(?:(?:this (?:product|food)|it) is )?(?:[✓✔]\s*|certifications?:\s*)?'
          'certified$_separator(${watch.freeTerm!})${_separator}free'
          r'(?:\s+by [^.!?;]+)?(?:\s*[✓✔®™])*[.!]?$',
          caseSensitive: false,
        ),
  };

  static DietaryCheck fromLabel(
    DietaryWatch category, {
    String claims = '',
    String ingredients = '',
    String nutrition = '',
  }) => _evaluate(category, claims, ingredients, nutrition, recipe: false);

  static DietaryCheck fromRecipe(
    DietaryWatch category,
    Iterable<String> ingredients,
  ) => _evaluate(category, '', ingredients.join('; '), '', recipe: true);

  static DietaryCheck _evaluate(
    DietaryWatch category,
    String claims,
    String ingredients,
    String nutrition, {
    required bool recipe,
  }) {
    bool printed = false, direct = false, advisory = false;
    final free = _startFree[category];
    final freePhrase = _removeFree[category];
    String erase(String text, RegExp? pattern) =>
        pattern == null ? text : text.replaceAll(pattern, ' ');

    void scan(String input, {bool claimField = false}) {
      // Preserve distinct printed claims, but join wrapped contains/advisory text.
      final lines = input.replaceAll('\r', '').split('\n');
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;
        final preceding = i > 0 ? lines[i - 1].trim() : '';
        if (claimField &&
            free?.hasMatch(line.replaceAll(RegExp(r'[.!]+$'), '')) == true &&
            !_warning.hasMatch(preceding) &&
            !RegExp(
              r'^(?:not|contains?|made|manufactured|processed|produced|packed)\b',
              caseSensitive: false,
            ).hasMatch(preceding)) {
          printed = true;
        }
      }
      for (final section
          in input.replaceAll(RegExp(r'\s+'), ' ').split(_split)) {
        final warning = _warning.hasMatch(section);
        final negated =
            _negated.hasMatch(section) && freePhrase?.hasMatch(section) == true;
        if (negated) advisory = true;
        if (claimField &&
            !warning &&
            !negated &&
            free?.hasMatch(section.trim()) == true) {
          printed = true;
        }
        var evidence = erase(
          erase(section, freePhrase),
          _negativeSource[category],
        );
        if (category == DietaryWatch.gluten) {
          evidence = erase(evidence, _nonGluten);
        }
        if (category == DietaryWatch.dairy) {
          evidence = erase(erase(evidence, _plantDairy), _nonDairy);
        }
        if (category == DietaryWatch.wheat) {
          evidence = erase(
            evidence,
            RegExp(r'\bwheat[ -]free\b', caseSensitive: false),
          );
        }
        if (category == DietaryWatch.meat) evidence = erase(evidence, _nonMeat);
        if (category == DietaryWatch.sodium) {
          evidence = erase(evidence, _ignoreSodium);
        }
        if (category == DietaryWatch.alcohol ||
            category == DietaryWatch.sugar) {
          evidence = erase(evidence, _sugarAlcohol);
        }
        final match =
            _terms[category]!.hasMatch(evidence) ||
            (category == DietaryWatch.seafood &&
                [
                  DietaryWatch.fish,
                  DietaryWatch.crustacean,
                  DietaryWatch.mollusc,
                ].any(
                  (kind) => _terms[kind]!.hasMatch(
                    erase(evidence, _removeFree[kind]),
                  ),
                ));
        if (match && (warning || negated)) {
          advisory = true;
        } else if (match) {
          direct = true;
        }
      }
    }

    scan(claims, claimField: !recipe);
    scan(ingredients);
    final nutrient = switch (category) {
      DietaryWatch.sodium => r'sodium',
      DietaryWatch.sugar => r'(?:total\s+|added\s+)?sugars?',
      DietaryWatch.transFat => r'trans\s+fat',
      _ => null,
    };
    if (!recipe && nutrient != null) {
      final row = RegExp(
        r'^\s*' + nutrient + r'\s*:?\s*(\d+(?:[.,]\d+)?)\s*(?:mg|g)\b',
        multiLine: true,
        caseSensitive: false,
      );
      if (row
          .allMatches(nutrition)
          .any((m) => (double.tryParse(m[1]!.replaceAll(',', '.')) ?? 0) > 0)) {
        direct = true;
      }
    }

    final status = printed && (direct || advisory)
        ? DietaryStatus.conflict
        : direct
        ? DietaryStatus.ingredient
        : advisory
        ? DietaryStatus.advisory
        : printed
        ? DietaryStatus.printedFree
        : DietaryStatus.unknown;
    return DietaryCheck._(category, status, recipe);
  }

  String get message {
    final name = category.label;
    final freeName = category == DietaryWatch.dairy
        ? 'dairy'
        : name.toLowerCase();
    return switch (status) {
      DietaryStatus.unknown =>
        recipe
            ? '$name: not verified'
            : category == DietaryWatch.gluten || category == DietaryWatch.dairy
            ? 'No $freeName-free claim recorded'
            : '$name: not verified',
      DietaryStatus.printedFree => 'Label says $freeName-free',
      DietaryStatus.ingredient =>
        recipe ? '$name: ingredient flagged' : '$name: listed or flagged',
      DietaryStatus.advisory => '$name: warning flagged',
      DietaryStatus.conflict => '$name: conflicting label text',
    };
  }
}
