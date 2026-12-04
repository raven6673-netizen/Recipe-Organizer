import 'package:flutter/material.dart';

enum RecipeTheme {
  sageLinen('Sage & Linen', Color(0xFF42654B), darkSeed: Color(0xFFB5C9A8)),
  terracotta('Terracotta', Color(0xFFA84831)),
  honey('Honey', Color(0xFFA56D00)),
  oliveGrove('Olive Grove', Color(0xFF6B731F)),
  ocean('Ocean', Color(0xFF007C83)),
  blueberry('Blueberry', Color(0xFF3159AC)),
  lavender('Lavender', Color(0xFF7952AA)),
  berry('Berry', Color(0xFFA32964)),
  slate('Slate', Color(0xFF506071)),
  espresso('Espresso', Color(0xFF70513A));

  const RecipeTheme(this.label, this.seed, {this.darkSeed});

  final String label;
  final Color seed;
  final Color? darkSeed;

  ColorScheme colors(Brightness brightness) => ColorScheme.fromSeed(
        seedColor: brightness == Brightness.dark ? darkSeed ?? seed : seed,
        brightness: brightness,
        dynamicSchemeVariant: this == sageLinen
            ? DynamicSchemeVariant.tonalSpot
            : DynamicSchemeVariant.fidelity,
        surface: this == sageLinen && brightness == Brightness.light
            ? const Color(0xFFFAF7F0)
            : null,
      );

  ThemeData theme(Brightness brightness) =>
      ThemeData(useMaterial3: true, colorScheme: colors(brightness));
}

Future<RecipeTheme?> chooseRecipeTheme(
    BuildContext context, RecipeTheme current) {
  final brightness = Theme.of(context).brightness;
  return showDialog<RecipeTheme>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Color themes'),
      children: [
        for (final palette in RecipeTheme.values)
          ListTile(
            selected: palette == current,
            title: Text(palette.label),
            leading: _ThemeSwatch(colors: palette.colors(brightness)),
            trailing: palette == current
                ? const Icon(Icons.check, semanticLabel: 'Selected')
                : null,
            onTap: () => Navigator.pop(context, palette),
          ),
      ],
    ),
  );
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final color in [
              colors.primary,
              colors.secondary,
              colors.tertiary
            ])
              Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.only(right: 3),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
          ],
        ),
      );
}
