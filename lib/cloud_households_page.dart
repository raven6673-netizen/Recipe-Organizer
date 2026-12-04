import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cloud_households_api.dart';

class CloudHouseholdsPage extends StatefulWidget {
  const CloudHouseholdsPage({super.key});

  @override
  State<CloudHouseholdsPage> createState() => _CloudHouseholdsPageState();
}

class _CloudHouseholdsPageState extends State<CloudHouseholdsPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final _config = CloudPreviewConfig.fromBuild();
  late final CloudHouseholdsApi _api = switch (_config) {
    final CloudPreviewConfig config => StagingCloudHouseholds(config),
    _ => DemoCloudHouseholds(),
  };
  bool _signedIn = false;
  bool _busy = false;
  String? _message;
  String? _account;
  List<CloudHousehold> _homes = const [];
  (CloudHousehold, CloudInvite)? _invite;

  @override
  void dispose() {
    _api.close();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on CloudFailure catch (error) {
      if (!mounted) return;
      setState(() {
        if (error.kind == CloudFailureKind.expired) _clearSession();
        _message = switch (error.kind) {
          CloudFailureKind.signIn => 'Could not sign in. Check the staging credentials.',
          CloudFailureKind.expired => 'Session expired. Sign in again.',
          CloudFailureKind.invalidInvite => 'That invitation is invalid, expired, revoked, or already used.',
          CloudFailureKind.unavailable => 'Could not confirm that action. Refresh before retrying.',
        };
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _clearSession() {
    _signedIn = false;
    _account = null;
    _invite = null;
    _homes = const [];
  }

  Future<void> _load() async {
    final homes = await _api.listHouseholds();
    if (mounted) setState(() => _homes = homes);
  }

  Future<void> _selectDemo(String person) => _perform(() async {
    (_api as DemoCloudHouseholds).choose(person);
    if (!mounted) return;
    setState(() {
      _signedIn = true;
      _account = person;
    });
    await _load();
  });

  Future<void> _signIn() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (!email.contains('@') || password.isEmpty) {
      setState(() => _message = 'Enter your staging email and password.');
      return;
    }
    _password.clear();
    await _perform(() async {
      await _api.signIn(email, password);
      if (!mounted) return;
      setState(() {
        _signedIn = true;
        _account = email;
      });
      await _load();
    });
  }

  Future<void> _signOut() => _perform(() async {
    setState(_clearSession);
    _password.clear();
    _email.clear();
    try {
      await _api.signOut();
    } on CloudFailure {
      if (mounted) {
        setState(() => _message = 'Signed out on this device. Could not reach the staging server.');
      }
    }
  });

  Future<String?> _prompt({
    required String title,
    required String field,
    required String button,
    required int maxLength,
    required bool Function(String) valid,
    required String hint,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _CloudInput(
      title: title, field: field, button: button,
      maxLength: maxLength, valid: valid, hint: hint,
    ),
  );

  Future<void> _create() async {
    final name = await _prompt(
      title: 'New shared household', field: 'Household name',
      button: 'Create household', maxLength: 60,
      valid: (value) => value.isNotEmpty &&
          !value.runes.any((rune) => rune < 32 || rune == 127),
      hint: 'Enter a household name.',
    );
    if (!mounted || name == null) return;
    await _perform(() async {
      await _api.createHousehold(name);
      await _load();
    });
  }

  Future<void> _join() async {
    final code = await _prompt(
      title: 'Join with an invitation', field: 'Invitation code',
      button: 'Join household', maxLength: 64,
      valid: (value) => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value),
      hint: 'Paste the full 64-character invitation code.',
    );
    if (!mounted || code == null) return;
    await _perform(() async {
      await _api.joinHousehold(code.toLowerCase());
      await _load();
    });
  }

  Future<void> _issue(CloudHousehold home) => _perform(() async {
    final invite = await _api.issueInvite(home.id);
    if (mounted) setState(() => _invite = (home, invite));
  });

  Future<void> _revoke(CloudHousehold home, CloudInvite invite) =>
      _perform(() async {
        await _api.revokeInvite(home.id, invite.id);
        if (mounted) {
          setState(() {
            _invite = null;
            _message = 'Invitation revoked.';
          });
        }
      });

  Future<void> _copyInvite(CloudInvite invite) async {
    await Clipboard.setData(ClipboardData(text: invite.code));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invitation code copied. Share it privately.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final demo = _config == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Shared households preview')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            demo
                ? 'Demo only. Try Alex and Sam without signing in or connecting to the internet.'
                : 'Staging only. Use a test account, not a personal account.',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          const Text('This preview does not connect or upload your local recipes, pantry or allergen preferences.'),
          const SizedBox(height: 16),
          if (!_signedIn && demo) ...[
            FilledButton(
              onPressed: _busy ? null : () => _selectDemo('Alex'),
              child: const Text('Try as Alex'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _selectDemo('Sam'),
              child: const Text('Try as Sam'),
            ),
          ] else if (!_signedIn) ...[
            TextField(
              controller: _email, enabled: !_busy, maxLength: 254,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Staging email'),
            ),
            TextField(
              controller: _password, enabled: !_busy, maxLength: 256,
              obscureText: true, autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Staging password'),
            ),
            FilledButton(
              onPressed: _busy ? null : _signIn, child: const Text('Sign in'),
            ),
          ] else ...[
            Text(demo ? 'Demo account: $_account' : 'Signed in: $_account'),
            TextButton(
              onPressed: _busy ? null : _signOut,
              child: Text(demo ? 'Switch demo account' : 'Sign out'),
            ),
            Wrap(
              spacing: 8, runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _busy ? null : _create,
                  child: const Text('New household'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _join,
                  child: const Text('Join with code'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _perform(_load),
                  child: const Text('Refresh households'),
                ),
              ],
            ),
            if (_invite case (final home, final invite)) Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Invitation for ${home.name}'),
                    const Text('Use once within 24 hours. Anyone with the code can use it.'),
                    SelectableText(invite.code, key: const ValueKey('invite-code')),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: _busy ? null : () => _copyInvite(invite),
                          child: const Text('Copy invite code'),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _revoke(home, invite),
                          child: const Text('Revoke invitation'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_homes.isEmpty && !_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No shared households yet.'),
              ),
            for (final home in _homes)
              ListTile(
                title: Text(home.name),
                trailing: TextButton(
                  onPressed: _busy ? null : () => _issue(home),
                  child: const Text('Create invite'),
                ),
              ),
          ],
          if (_busy) const LinearProgressIndicator(),
          if (_message case final message?)
            Semantics(liveRegion: true, child: Text(message)),
        ],
      ),
    );
  }
}

class _CloudInput extends StatefulWidget {
  const _CloudInput({
    required this.title, required this.field, required this.button,
    required this.maxLength, required this.valid, required this.hint,
  });

  final String title, field, button, hint;
  final int maxLength;
  final bool Function(String) valid;

  @override
  State<_CloudInput> createState() => _CloudInputState();
}

class _CloudInputState extends State<_CloudInput> {
  final _form = GlobalKey<FormState>();
  final _value = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, _value.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _value,
        decoration: InputDecoration(labelText: widget.field),
        maxLength: widget.maxLength,
        autocorrect: false, enableSuggestions: false,
        validator: (text) => widget.valid(text?.trim() ?? '') ? null : widget.hint,
        onFieldSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.button)),
    ],
  );
}
