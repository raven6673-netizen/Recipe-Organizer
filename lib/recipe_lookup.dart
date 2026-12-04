import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

enum _RecipeLookupProvider {
  chatGpt('ChatGPT', 'chatgpt.com'),
  claude('Claude', 'claude.ai');

  const _RecipeLookupProvider(this.label, this.host);
  final String label, host;
}

String recipeLookupPrompt(Iterable<String> pantryNames) {
  final names = pantryNames
      .map((name) => name.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((name) => name.isNotEmpty)
      .toSet()
      .toList()
    ..sort();
  return [
    'Find up to three published recipes I can make using the ingredients below.',
    'For each recipe, include the publisher name, a verified HTTPS recipe link, '
        'the ingredients I may be missing, and any substitutions the publisher suggests. '
        'If you cannot verify a link, leave it out. Keep any generated suggestions '
        'separate from the published recipe.',
    '',
    'Ingredients I have:',
    if (names.isEmpty) '[Add your ingredients here.]',
    for (final name in names.take(80))
      '- ${name.length > 100 ? name.substring(0, 100) : name}',
  ].join('\n');
}

Future<void> openRecipeLookup(BuildContext context, String prompt, {bool product = false}) async {
  final selection =
      await showDialog<({String prompt, _RecipeLookupProvider provider})>(
    context: context,
    builder: (_) => _RecipeLookupDialog(prompt: prompt, product: product),
  );
  if (selection == null || !context.mounted) return;

  await Clipboard.setData(ClipboardData(text: selection.prompt));
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final provider = selection.provider;
  var opened = false;
  try {
    opened = await launchUrl(Uri.https(provider.host),
        mode: LaunchMode.externalApplication);
  } on PlatformException {
    // The prompt remains on the clipboard if the platform cannot launch a browser.
  }
  if (!context.mounted) return;
  messenger.showSnackBar(SnackBar(
      content: Text(opened
          ? 'Prompt copied. Paste it in ${provider.label}.'
          : 'Prompt copied. Open ${provider.label} in your browser to paste it.')));
}

class _RecipeLookupDialog extends StatefulWidget {
  const _RecipeLookupDialog({required this.prompt, required this.product});
  final String prompt;
  final bool product;

  @override
  State<_RecipeLookupDialog> createState() => _RecipeLookupDialogState();
}

class _RecipeLookupDialogState extends State<_RecipeLookupDialog> {
  late String _prompt = widget.prompt;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.product ? 'Look up a product with AI' : 'Look up recipes with AI'),
        scrollable: true,
        content: SizedBox(
          width: 540,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.product
                  ? 'Review what you want to share. Paste the copied prompt in your signed-in account, then bring back an exact product URL.'
                  : 'Review what you want to share, then paste the copied prompt in your signed-in account. Bring a recipe link back with Import from website.'),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: _prompt,
                onChanged: (value) => setState(() => _prompt = value),
                decoration: InputDecoration(
                  labelText: widget.product ? 'Product lookup prompt' : 'Recipe lookup prompt',
                  border: const OutlineInputBorder(),
                ),
                minLines: 4,
                maxLines: 9,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          for (final provider in _RecipeLookupProvider.values)
            FilledButton(
              onPressed: _prompt.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      context, (prompt: _prompt.trim(), provider: provider)),
              child: Text('Copy and open ${provider.label}'),
            ),
        ],
      );
}
