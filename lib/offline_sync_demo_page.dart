import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'offline_sync_demo.dart';

class OfflineSyncDemoPage extends StatefulWidget {
  const OfflineSyncDemoPage({super.key, this.open = OfflineSyncDemo.open});
  final Future<OfflineSyncDemo> Function() open;

  @override
  State<OfflineSyncDemoPage> createState() => _OfflineSyncDemoPageState();
}

class _OfflineSyncDemoPageState extends State<OfflineSyncDemoPage> {
  OfflineSyncDemo? _demo;
  bool _failed = false;
  bool _online = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final demo = await widget.open();
      if (!mounted) {
        demo.close();
        return;
      }
      setState(() {
        _demo = demo;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _demo?.close();
    super.dispose();
  }

  void _apply(void Function() change, String message) {
    try {
      change();
      setState(() => _message = message);
    } catch (_) {
      setState(() => _message = 'Could not save the demo action. Try again.');
    }
  }

  Future<void> _setQuantity(OfflineSyncDemo demo, {required bool other}) async {
    final quantity = await showDialog<int>(
      context: context,
      builder: (_) => _QuantityDialog(
        title: other ? 'Edit from another device' : 'Edit sample pantry item',
        button: other ? 'Save shared change' : 'Queue edit',
        current: other ? demo.shared.quantity : demo.local.quantity,
      ),
    );
    if (!mounted || quantity == null) return;
    _apply(
      () {
        if (other) {
          demo.otherDeviceEdit(quantity);
        } else {
          demo.queueEdit(quantity);
        }
      },
      other
          ? 'Another device changed the shared item.'
          : 'Edit queued on this device. It stays saved if you close the app.',
    );
  }

  Future<void> _reset(OfflineSyncDemo demo) async {
    final reset = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset the demo?'),
        content: const Text('This clears only the sample edit and simulated changes.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset sample'),
          ),
        ],
      ),
    );
    if (!mounted || reset != true) return;
    _apply(() {
      demo.resetDemo();
      _online = false;
    }, 'Sample reset.');
  }

  void _sync(OfflineSyncDemo demo, {bool loseReply = false}) {
    if (!_online) return;
    var message = 'Demo is up to date.';
    try {
      final hadPending = demo.pending != null;
      demo.sync(loseReply: loseReply);
      if (loseReply) {
        message = 'No reply received. Retry the same queued edit.';
      } else if (demo.pending?.conflict != null) {
        message = 'A newer shared edit was found. Choose which version to keep.';
      } else if (hadPending) {
        message = 'Queued edit confirmed.';
      }
    } catch (_) {
      message = 'Could not confirm the demo edit. Your queue was kept.';
    }
    setState(() => _message = message);
  }

  @override
  Widget build(BuildContext context) {
    final demo = _demo;
    final edit = demo?.pending;
    final conflict = edit?.conflict;
    return Scaffold(
      appBar: AppBar(title: const Text('Offline sync demo')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Sample item only. This demo never reads or uploads your own pantry.'),
          const SizedBox(height: 12),
          if (demo == null) ...[
            if (_failed) ...[
              const Text('Could not open the sample database.'),
              TextButton(onPressed: _open, child: const Text('Retry')),
            ] else
              const LinearProgressIndicator(),
          ] else ...[
            Text('Sample pantry item: Test beans',
                style: Theme.of(context).textTheme.titleLarge),
            Text('Last synced on this device: ${demo.local.quantity} cans'),
            Text('Simulated shared version: ${demo.shared.quantity} cans'),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Simulated connection'),
              subtitle: Text(_online ? 'Online (demo only)' : 'Offline'),
              value: _online,
              onChanged: (value) => setState(() => _online = value),
            ),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: edit == null ? () => _setQuantity(demo, other: false) : null,
                  child: const Text('Edit quantity'),
                ),
                OutlinedButton(
                  onPressed: () => _setQuantity(demo, other: true),
                  child: const Text('Simulate another device edit'),
                ),
              ],
            ),
            if (conflict != null && edit != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Choose a version', style: Theme.of(context).textTheme.titleMedium),
                      Text('Your queued edit: ${edit.quantity} cans'),
                      Text('The shared edit: ${conflict.quantity} cans'),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _apply(() => demo.resolve(keepMine: true),
                                'Your edit is queued against the reviewed shared version. Sync again to send it.'),
                            child: const Text('Keep my edit'),
                          ),
                          OutlinedButton(
                            onPressed: () => _apply(() => demo.resolve(keepMine: false),
                                'Shared edit kept. Your queued edit was removed.'),
                            child: const Text('Keep shared edit'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )
            else if (edit != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('Queued: ${edit.quantity} cans'),
              ),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _online && conflict == null ? () => _sync(demo) : null,
                  icon: const Icon(Icons.sync),
                  label: const Text('Sync now'),
                ),
                if (edit != null && conflict == null)
                  TextButton(
                    onPressed: _online ? () => _sync(demo, loseReply: true) : null,
                    child: const Text('Simulate lost reply'),
                  ),
              ],
            ),
            if (_message case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            TextButton(
              onPressed: () => _reset(demo),
              child: const Text('Reset demo'),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuantityDialog extends StatefulWidget {
  const _QuantityDialog({
    required this.title, required this.button, required this.current,
  });
  final String title, button;
  final int current;

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  final _form = GlobalKey<FormState>();
  late final _quantity = TextEditingController(text: '${widget.current}');

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, int.parse(_quantity.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _quantity,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: 'Number of cans'),
        maxLength: 3,
        onFieldSubmitted: (_) => _save(),
        validator: (value) {
          final quantity = int.tryParse(value ?? '');
          if (quantity == null || quantity < 0 || quantity > 999) {
            return 'Enter 0 to 999 cans.';
          }
          return null;
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: Text(widget.button)),
    ],
  );
}
