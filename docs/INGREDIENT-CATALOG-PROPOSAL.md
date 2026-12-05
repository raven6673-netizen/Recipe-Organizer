# Proposal: canonical ingredient catalog (needs owner approval)

Status: **proposal only.** Nothing here is wired into the app yet. Once the
owner approves it (or changes it), the next step is to build the migration and
catalog code with tests, then connect the grocery list and planner.

## Why

Today every feature compares ingredient text in its own way.
`PantryRecipeMatch._name()` lowercases and strips punctuation, so
"2 boneless chicken breasts" does not match the pantry item "Chicken". Grocery
subtraction, "I cooked this" deductions, recipe allergen flags and nutrition
totals all need one shared answer to the question "which food is this line?"

The catalog gives each food an id. A recipe line or pantry item links to it
once, the household confirms the link, and the app remembers it.

## Where it lives

Each household already has two SQLite files:

| File | Holds today |
|---|---|
| `cookbook.sqlite` | recipes, ingredient lines, cooking progress, meal plan, grocery checks/extras |
| `pantry.sqlite` | pantry items with labels, allergens, nutrition panels |

The catalog goes in **`cookbook.sqlite`**, next to the meal plan and grocery
list that use it most. Pantry items point to it by id (a text column in
`pantry.sqlite`). SQLite cannot enforce a foreign key across two files, so the
app checks those links in code and tests.

Catalog ids are random text ids (like recipe ids), not integers, so they will
still match when households sync later.

## Tables

```sql
-- One row per food: "chicken breast", "all-purpose flour", "large egg".
CREATE TABLE catalog_ingredients (
  id            TEXT PRIMARY KEY,
  name          TEXT NOT NULL CHECK(length(trim(name)) > 0),
  category      TEXT NOT NULL DEFAULT '',        -- produce, dairy, baking...
  measure_kind  TEXT NOT NULL CHECK(measure_kind IN ('mass','volume','count')),
  grams_per_ml  REAL CHECK(grams_per_ml > 0),    -- density, for cup <-> gram
  origin        TEXT NOT NULL CHECK(origin IN ('seed','household')),
  seed_version  INTEGER,                          -- which seed file wrote it
  created_at    TEXT NOT NULL,
  updated_at    TEXT NOT NULL,
  deleted_at    TEXT
);

-- Names that mean this food. This is also how a confirmed link is
-- remembered: confirming "boneless chicken breasts" -> chicken breast adds
-- an alias, and every recipe and pantry item with that name then matches.
CREATE TABLE catalog_aliases (
  alias_key     TEXT PRIMARY KEY,                 -- normalized, see below
  ingredient_id TEXT NOT NULL REFERENCES catalog_ingredients(id) ON DELETE CASCADE,
  alias         TEXT NOT NULL,                    -- as the user typed it
  origin        TEXT NOT NULL CHECK(origin IN ('seed','confirmed')),
  confirmed_at  TEXT                              -- set only by a person
);

-- Units that are not plain mass/volume: 1 clove garlic = 5 g, 1 can = 400 g.
CREATE TABLE catalog_units (
  ingredient_id TEXT NOT NULL REFERENCES catalog_ingredients(id) ON DELETE CASCADE,
  unit          TEXT NOT NULL,                    -- 'clove', 'can', 'each'
  grams         REAL NOT NULL CHECK(grams > 0),
  PRIMARY KEY(ingredient_id, unit)
);

-- Generic allergen facts: "wheat flour contains wheat and gluten".
-- A specific product's label on a pantry item always wins over these.
CREATE TABLE catalog_allergens (
  ingredient_id TEXT NOT NULL REFERENCES catalog_ingredients(id) ON DELETE CASCADE,
  watch         TEXT NOT NULL,                    -- DietaryWatch.name
  status        TEXT NOT NULL CHECK(status IN ('contains','may_contain','free')),
  source        TEXT NOT NULL CHECK(source IN ('seed','label','manufacturer','ai','household')),
  evidence      TEXT NOT NULL DEFAULT '',         -- label text, URL, note
  verified_at   TEXT,                             -- set only when a person confirms
  PRIMARY KEY(ingredient_id, watch)
);

-- Nutrition per 100 g, so recipe and weekly totals can be added up.
CREATE TABLE catalog_nutrients (
  ingredient_id TEXT NOT NULL REFERENCES catalog_ingredients(id) ON DELETE CASCADE,
  nutrient      TEXT NOT NULL CHECK(nutrient IN
                  ('energy_kcal','protein_g','fat_g','saturated_fat_g','carbs_g',
                   'sugars_g','fiber_g','sodium_mg')),
  per_100g      REAL NOT NULL CHECK(per_100g >= 0),
  source        TEXT NOT NULL,                    -- 'usda:<fdc id>', 'label', 'household'
  PRIMARY KEY(ingredient_id, nutrient)
);
```

In `pantry.sqlite`:

```sql
ALTER TABLE pantry_items ADD COLUMN catalog_ingredient_id TEXT;  -- nullable
```

Recipe lines get **no** new column. The `ingredients` table is rebuilt from
the recipe text whenever a recipe changes, so links stored by line position
would break on every edit. Recipe lines are matched through
`catalog_aliases` by their parsed name instead, which survives edits and
covers every recipe that uses the same wording.

### Alias normalization

`alias_key` = parsed ingredient name (from `Ingredient.parse`), lowercased,
with prep words removed (chopped, diced, boneless, skinless, fresh, large...),
text in parentheses and after a comma removed, and a simple plural → singular
step. "2 boneless, skinless chicken breasts (about 1 lb)" → `chicken breast`.
Normalization only finds candidates. A new alias counts as matched only after
a person confirms it (or it came from the seed list).

### AI and allergen rule

The handoff rule holds: **AI proposes, never decides.** An AI-suggested
allergen or link is stored with `source='ai'` and `verified_at` empty, and is
shown as unverified until someone in the household confirms it. The
grocery list and planner treat unverified `free` as "unknown", never as safe.

## Versioned migrations

`cookbook.sqlite` has no schema version today. Tables are created with
`CREATE TABLE IF NOT EXISTS`, and the pantry adds columns after checking
`PRAGMA table_info`. The proposal:

1. Add a small `Migrations` runner used by both databases: read
   `PRAGMA user_version`, run each newer step inside one `BEGIN IMMEDIATE`
   transaction, set `user_version` at the end of the step. If a step fails, the
   transaction rolls back and the version stays the same. Opening a database
   whose version is **newer** than the app knows refuses to write. That way an
   older build can't damage data from a newer one.
2. **Version 1 = today's schema.** It runs the current `CREATE TABLE IF NOT
   EXISTS` and column checks, so existing installs (version 0) move to 1 with
   no data change.
3. **Version 2 = the catalog tables above**, plus loading the seed list.
4. Pantry gets the same runner: version 1 = today, version 2 adds
   `catalog_ingredient_id`.

Tests to write with it: fresh install reaches the latest version; a copy of
today's schema with sample data upgrades with every row intact and
`PRAGMA integrity_check` = ok; a failing step rolls back and leaves the old
version; running twice is a no-op; a newer-version file is refused.

### Seed list

A JSON asset (`assets/catalog_seed_v1.json`) with about 150 common
ingredients: names, aliases, units, generic allergens and nutrients per
100 g. Seed rows are marked `origin='seed'` with `seed_version`. A newer seed
updates only seed rows the household hasn't edited, and never touches
`confirmed` aliases or `verified_at` facts.

## Checked against real household data (Dec 4, 2026 device backup)

The owner's phone backup (0.5.0-dev.14, 2 recipes, 102 pantry items) was
opened read-only. Only counts and generic examples are recorded here.

- **Both databases are at `user_version` 0** and match today's schema, so
  "version 1 = today" upgrades them with no data change.
- **Today's matcher finds 1 of 18 recipe lines** in the pantry. Lines such as
  olive oil, kosher salt, oregano, black pepper, basil and chicken broth show
  as missing because pantry names are longer product titles ("Extra Light
  Olive Oil", "<brand> Paprika, 2.5 oz").
- **Every pantry item has an empty unit**: quantity counts packages (90 of
  102 are 1). 67 items have a package size as text ("2.5 oz",
  "3 oz (85 g)", "15 fl oz"). So the pantry migration also adds
  `package_amount REAL` and `package_unit TEXT`, filled by parsing
  `package_size`, and stock = quantity × package size. Where no size is known,
  the item counts as "on hand", never as an amount.
- **Small amounts from a jar** (½ tsp of a spice from a 2.5 oz jar) should not
  be deducted by default; "I cooked this" offers them as "still have it?"
  instead of subtracting.
- **Names carry brand and size text.** `brand` is filled on 93 of 102
  items, so normalization strips the brand and any trailing size before
  building `alias_key`.
- **Duplicates collapse naturally**: two items with the same name, and
  "Cajun Seasoning" vs "Cajun seasoning", link to one catalog id while
  staying separate pantry items.
- **Recipe-line parsing gaps** the catalog units must cover: "3 garlic
  cloves" (clove is not a unit yet), "2 heaping tablespoons", "1 8-12 oz.
  bundle", and doubled parentheses from website import.
- **Similar names must not auto-link**: "garlic cloves" ≠ "Garlic Powder",
  "onion powder" ≠ "Minced Onion". This is why a person confirms new aliases.
- **51 of 102 items have web data awaiting review**, so decision 3 below
  affects half of this pantry.

## What it unlocks (later steps, after approval)

1. Pantry match and grocery list compare catalog ids and convert units through
   `catalog_units` / `grams_per_ml`, so the grocery list can subtract stock.
2. "I cooked this" deducts linked pantry items, with a confirmation screen.
3. Recipe allergen flags come from catalog allergens, overridden by the linked
   pantry item's own label.
4. Recipe, per-serving and weekly nutrition totals add up `catalog_nutrients`.
5. A "Link ingredients" review screen lists unmatched lines with suggestions.

## Decisions needed from the owner

1. **Catalog per household** (matches how recipes and pantry are stored now;
   recommended) **or one shared catalog** for all households on the device?
2. **Seed source:** a hand-picked starter list of about 150 items with USDA
   FoodData Central nutrient values (public domain; recommended), or start
   empty and let the household build it?
3. **Unverified allergen data:** OK to show it as "unknown" (never "safe")
   until a person confirms it?
