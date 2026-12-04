import 'package:flutter/material.dart';

/// A read-only cooking session. The recipe is never rewritten, and step
/// changes apply only to this open session.
class RecipeCookPage extends StatefulWidget {
  const RecipeCookPage({
    super.key, required this.title, required this.steps, required this.ingredients,
  });

  final String title;
  final List<String> steps, ingredients;

  @override
  State<RecipeCookPage> createState() => _RecipeCookPageState();
}

class _RecipeCookPageState extends State<RecipeCookPage> {
  late final _steps = widget.steps.where((step) => step.trim().isNotEmpty).toList(growable: false);
  late final _ingredients = widget.ingredients.where((line) => line.trim().isNotEmpty).toList(growable: false);
  int _step = 0;

  Future<void> _showIngredients() async {
    await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: .75,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            child: Row(
              children: [
                Expanded(child: Text('Ingredients',
                    style: Theme.of(context).textTheme.titleLarge)),
                IconButton(
                  tooltip: 'Close ingredients',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: [
                if (_ingredients.isEmpty) const Text('No ingredients were added.'),
                for (final line in _ingredients)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SelectableText('• $line'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSteps = _steps.isNotEmpty;
    final last = _step + 1 == _steps.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Cooking mode')),
      body: SafeArea(
        child: SingleChildScrollView(
          key: ValueKey(_step),
          padding: const EdgeInsets.all(24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.title, style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 16),
                  if (!hasSteps)
                    const Text('This recipe has no instructions.')
                  else ...[
                    Semantics(
                      liveRegion: true,
                      child: Text('Step ${_step + 1} of ${_steps.length}',
                          style: theme.textTheme.titleMedium),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: (_step + 1) / _steps.length),
                    const SizedBox(height: 24),
                    SelectableText(_steps[_step], style: theme.textTheme.headlineSmall),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _showIngredients,
              icon: const Icon(Icons.format_list_bulleted),
              label: const Text('Ingredients'),
            ),
            if (hasSteps) ...[
              TextButton(
                onPressed: _step == 0 ? null : () => setState(() => _step--),
                child: const Text('Previous step'),
              ),
              FilledButton(
                onPressed: last ? () => Navigator.pop(context)
                    : () => setState(() => _step++),
                child: Text(last ? 'Finish cooking' : 'Next step'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
