import 'package:flutter/material.dart';

import 'pantry_label_report.dart';
import 'pantry_printed_label.dart';

/// Allergens, "may contain" statements, warnings and claims read from a
/// package's printed text, rebuilt as the person edits that text.
class PantryLabelReportView extends StatelessWidget {
  const PantryLabelReportView({super.key, required this.ingredients, required this.statements});

  /// Live sources: the ingredient list and the printed claims and warnings.
  final ValueNotifier<TextEditingValue> ingredients, statements;

  /// For fields kept as controllers.
  static Widget of(Map<PantryLabelField, TextEditingController> fields, {Key? key}) {
    final ingredients = fields[PantryLabelField.ingredients], statements = fields[PantryLabelField.claims];
    if (ingredients == null && statements == null) return const SizedBox.shrink();
    return PantryLabelReportView(
      key: key,
      ingredients: ingredients ?? ValueNotifier(TextEditingValue.empty),
      statements: statements ?? ValueNotifier(TextEditingValue.empty),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([ingredients, statements]),
        builder: (context, _) => PantryLabelReportPanel(
          report: PantryLabelReport.of(ingredients: ingredients.value.text, statements: statements.value.text),
        ),
      );
}

class PantryLabelReportPanel extends StatelessWidget {
  const PantryLabelReportPanel({super.key, required this.report});
  final PantryLabelReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Semantics(header: true, child: Text(text, style: theme.textTheme.titleSmall)),
        );
    Widget statement(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(text, style: theme.textTheme.bodyMedium),
        );
    return Column(
      key: const ValueKey('label-report'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Semantics(header: true, child: Text('Label report', style: theme.textTheme.titleMedium)),
        ),
        if (report.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('No allergens, warnings or claims found in this text.', style: theme.textTheme.bodyMedium),
          ),
        if (report.allergens.isNotEmpty) ...[
          heading('Allergens'),
          for (final allergen in report.allergens)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(allergen.name, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                  Text(
                    [
                      if (allergen.stated) 'In Contains statement',
                      if (allergen.evidence.isNotEmpty)
                        '${allergen.stated ? '' : 'Listed as '}${allergen.evidence.take(2).join(', ')}',
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
        ],
        if (report.mayContain.isNotEmpty) ...[
          heading('May contain'),
          for (final text in report.mayContain) statement(text),
        ],
        if (report.warnings.isNotEmpty) ...[
          heading('Warnings'),
          for (final text in report.warnings) statement(text),
        ],
        if (report.claims.isNotEmpty) ...[
          heading('Claims'),
          for (final text in report.claims) statement(text),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Read from the scan. Check the package before relying on it.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
