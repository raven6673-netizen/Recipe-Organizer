import 'package:flutter/material.dart';

import 'pantry_label_scan.dart';
import 'pantry_printed_label.dart';
import 'pantry_wraparound_draft.dart';

class PantryWraparoundScan extends StatefulWidget {
  const PantryWraparoundScan({super.key, required this.existingWarnings});
  final String existingWarnings;

  @override
  State<PantryWraparoundScan> createState() => _PantryWraparoundScanState();
}

class _PantryWraparoundScanState extends State<PantryWraparoundScan> {
  static const _maxPhotos = 8;
  final _photos = <String>[];
  bool _taking = false;
  String? _message;

  Future<void> _take() async {
    if (_taking || _photos.length >= _maxPhotos) return;
    setState(() {
      _taking = true;
      _message = null;
    });
    try {
      final result = await PantryLabelScanner.capture();
      if (!mounted || result == null) return;
      final text = result.text.trim();
      setState(() {
        if (text.isEmpty || text.length > 24000) {
          _message = 'Could not read this photo. Move closer or try better light.';
        } else {
          _photos.add(text);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Could not use the camera. Earlier photos are still here.');
      }
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  Future<void> _review() async {
    final reviewed = await showDialog<Map<PantryLabelField, String>>(
      context: context,
      builder: (_) => _WraparoundReview(
        draft: PantryWraparoundDraft.fromPhotos(_photos),
        existingWarnings: widget.existingWarnings,
      ),
    );
    if (mounted && reviewed != null) Navigator.pop(context, reviewed);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan around a can')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Start where the label says Ingredients. Keep the text large '
              'and straight in the photo. Rotate the can a little each time, '
              'keeping several readable words from the last photo in view. '
              'Include the end of the list and any “Contains” or “May contain” statement.'),
          const SizedBox(height: 12),
          Text('Photos read: ${_photos.length} of $_maxPhotos'),
          const SizedBox(height: 6),
          if (_message != null)
            Semantics(liveRegion: true, child: Text(_message!)),
          for (final (i, text) in _photos.indexed)
            ExpansionTile(
              title: Text('Text from photo ${i + 1}'),
              children: [
                Padding(padding: const EdgeInsets.all(12), child: SelectableText(text)),
              ],
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _taking || _photos.length >= _maxPhotos ? null : _take,
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(_taking ? 'Reading photo…'
                : _photos.isEmpty ? 'Take first photo' : 'Take next photo'),
          ),
          if (_photos.isNotEmpty) ...[
            TextButton(
              onPressed: _taking ? null : () => setState(() {
                _photos.removeLast();
                _message = null;
              }),
              child: const Text('Remove last photo'),
            ),
            OutlinedButton(
              onPressed: _taking ? null : _review,
              child: const Text('Review combined ingredients'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _WraparoundReview extends StatefulWidget {
  const _WraparoundReview({required this.draft, required this.existingWarnings});
  final PantryWraparoundDraft draft;
  final String existingWarnings;

  @override
  State<_WraparoundReview> createState() => _WraparoundReviewState();
}

class _WraparoundReviewState extends State<_WraparoundReview> {
  final _form = GlobalKey<FormState>();
  late final _ingredients = TextEditingController(text: widget.draft.ingredients);
  late final _warnings = TextEditingController(text: <String>{
    widget.existingWarnings.trim(),
    widget.draft.warnings.trim(),
  }.where((value) => value.isNotEmpty).join('\n'));
  bool _checked = false;

  @override
  void dispose() {
    _ingredients.dispose();
    _warnings.dispose();
    super.dispose();
  }

  void _apply() {
    if (!_checked || !_form.currentState!.validate()) return;
    Navigator.pop(context, {
      PantryLabelField.ingredients: _ingredients.text.trim(),
      if (_warnings.text.trim().isNotEmpty)
        PantryLabelField.claims: _warnings.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Review wraparound scan'),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Compare this draft with the entire label. It replaces the item’s '
                'ingredient text when applied. A scan can miss ingredients or warnings. ' 
                'Leaving warnings blank keeps any previously saved warning text.'),
            if (!widget.draft.startsAtHeading)
              const Text('No Ingredients heading was read at the start. Check that the first ingredients are included.'),
            if (widget.draft.unmatchedPhotos.isNotEmpty)
              Text('Could not match the overlap before photo(s) '
                  '${widget.draft.unmatchedPhotos.join(', ')}. '
                  'Look for missing or repeated words, or go back and retake a photo.'),
            TextFormField(
              controller: _ingredients,
              onChanged: (_) => setState(() => _checked = false),
              decoration: const InputDecoration(labelText: 'Combined ingredients'),
              minLines: 3,
              maxLines: 7,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter the ingredients from the label.'
                  : _lengthError(value),
            ),
            TextFormField(
              controller: _warnings,
              onChanged: (_) => setState(() => _checked = false),
              decoration: const InputDecoration(labelText: 'Claims and warnings'),
              minLines: 2,
              maxLines: 4,
              validator: (value) => _lengthError(value ?? ''),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('I checked the full ingredient list and warnings against the can'),
              value: _checked,
              onChanged: (value) => setState(() => _checked = value == true),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back to photos')),
      FilledButton(
        onPressed: _checked ? _apply : null,
        child: const Text('Use reviewed ingredients'),
      ),
    ],
  );

  static String? _lengthError(String text) => text.trim().length > PantryPrintedLabel.maxLength
      ? 'Keep this field under ${PantryPrintedLabel.maxLength} characters.'
      : null;
}
