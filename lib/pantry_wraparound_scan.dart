import 'package:flutter/material.dart';

import 'pantry_label_report_view.dart';
import 'pantry_label_scan.dart';
import 'pantry_printed_label.dart';
import 'pantry_wraparound_draft.dart';
import 'pantry_sweep_camera.dart';

class PantryWraparoundScan extends StatefulWidget {
  const PantryWraparoundScan({
    super.key,
    required this.existingWarnings,
    this.createSweepCamera = AndroidPantrySweepCamera.new,
  });
  final String existingWarnings;
  final PantrySweepCamera Function() createSweepCamera;

  @override
  State<PantryWraparoundScan> createState() => _PantryWraparoundScanState();
}

class _PantryWraparoundScanState extends State<PantryWraparoundScan> {
  static const _maxPhotos = 8;
  final _photos = <String>[];
  bool _taking = false;
  int _sweepCount = 0;
  String? _message;

  Future<void> _sweep() async {
    if (_taking || _photos.isNotEmpty) return;
    final sections = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(builder: (_) => PantrySweepPage(createCamera: widget.createSweepCamera)),
    );
    if (!mounted || sections == null || sections.isEmpty) return;
    setState(() {
      _photos.addAll(sections);
      _sweepCount = sections.length;
    });
    await _review();
  }

  Future<void> _take() async {
    if (_taking || _photos.length - _sweepCount >= _maxPhotos) return;
    setState(() {
      _taking = true;
      _message = null;
    });
    try {
      final result = await PantryLabelScanner.capture(context: context);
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
        isSweep: _sweepCount > 0,
        sourceSections: List.unmodifiable(_photos),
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
          if (_photos.isEmpty)
            FilledButton.icon(
              onPressed: _taking ? null : _sweep,
              icon: const Icon(Icons.rotate_right_outlined),
              label: const Text('Continuous scan'),
            ),
          if (_sweepCount > 0) Text('Continuous sections read: $_sweepCount'),
          Text('Photos read: ${_photos.length - _sweepCount} of $_maxPhotos'),
          const SizedBox(height: 6),
          if (_message != null)
            Semantics(liveRegion: true, child: Text(_message!)),
          for (final (i, text) in _photos.indexed)
            ExpansionTile(
              title: Text(i < _sweepCount ? 'Text from scan section ${i + 1}' : 'Text from photo ${i + 1 - _sweepCount}'),
              children: [
                Padding(padding: const EdgeInsets.all(12), child: SelectableText(text)),
              ],
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _taking || _photos.length - _sweepCount >= _maxPhotos ? null : _take,
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(_taking ? 'Reading photo…'
                : _photos.isEmpty ? 'Take first photo' : 'Take next photo'),
          ),
          if (_photos.isNotEmpty) ...[
            TextButton(
              onPressed: _taking ? null : () => setState(() {
                if (_photos.length == _sweepCount) _sweepCount--;
                _photos.removeLast();
                _message = null;
              }),
              child: Text(_photos.length == _sweepCount ? 'Remove last scan section' : 'Remove last photo'),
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
  const _WraparoundReview({
    required this.draft,
    required this.existingWarnings,
    required this.isSweep,
    required this.sourceSections,
  });
  final PantryWraparoundDraft draft;
  final bool isSweep;
  final List<String> sourceSections;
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
              Text('Could not match the overlap before ${widget.isSweep ? 'section(s)' : 'photo(s)'} '
                  '${widget.draft.unmatchedPhotos.join(', ')}. '
                  'Both reads are kept. Compare them below before editing the combined text.'),
            TextFormField(
              controller: _ingredients,
              onChanged: (_) => setState(() => _checked = false),
              decoration: const InputDecoration(labelText: 'Combined ingredients'),
              // The whole list shows, so it can be checked against the can
              // without scrolling inside the box.
              minLines: 3,
              maxLines: null,
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter the ingredients from the label.'
                  : _lengthError(value),
            ),
            TextFormField(
              controller: _warnings,
              onChanged: (_) => setState(() => _checked = false),
              decoration: const InputDecoration(labelText: 'Claims and warnings'),
              minLines: 2,
              maxLines: null,
              validator: (value) => _lengthError(value ?? ''),
            ),
            PantryLabelReportView(ingredients: _ingredients, statements: _warnings),
            if (widget.draft.unmatchedPhotos.isNotEmpty)
              ExpansionTile(
                title: const Text('Compare text at uncertain joins'),
                children: [
                  for (final after in widget.draft.unmatchedPhotos) ...[
                    ListTile(
                      title: Text('Read before section $after'),
                      subtitle: SelectableText(widget.sourceSections[after - 2]),
                    ),
                    ListTile(
                      title: Text('Section $after'),
                      subtitle: SelectableText(widget.sourceSections[after - 1]),
                    ),
                  ],
                ],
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
      TextButton(onPressed: () => Navigator.pop(context), child: Text(widget.isSweep ? 'Back to scan' : 'Back to photos')),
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
