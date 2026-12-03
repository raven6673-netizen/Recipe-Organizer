import 'package:flutter/material.dart';

import 'local_households.dart';

class LocalHouseholdsPage extends StatelessWidget {
  const LocalHouseholdsPage({super.key, required this.households});

  final LocalHouseholds households;

  Future<void> _choose(BuildContext context, int id) async {
    try {
      await households.select(id);
    } catch (_) {
      if (context.mounted) _showSaveError(context);
    }
  }

  Future<void> _add(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _HouseholdNameDialog(households: households),
    );
    if (!context.mounted || name == null) return;
    try {
      await households.add(name);
    } catch (_) {
      if (context.mounted) _showSaveError(context);
    }
  }

  void _showSaveError(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not save households. Try again.')),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Local households')),
    body: ListenableBuilder(
      listenable: households,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Each household has its own recipes, pantry, and allergen '
            'preferences. Nothing moves when you switch.',
          ),
          const SizedBox(height: 8),
          const Text(
            'This device only. Online accounts, invitations, and sync '
            'are not enabled yet.',
          ),
          const SizedBox(height: 16),
          for (final profile in households.profiles)
            ListTile(
              title: Text(profile.name),
              selected: profile.id == households.active.id,
              enabled: !households.busy,
              leading: Icon(
                profile.id == households.active.id
                    ? Icons.check_circle_outline
                    : Icons.home_outlined,
              ),
              subtitle: profile.id == households.active.id
                  ? const Text('Active on this device')
                  : null,
              onTap: () => _choose(context, profile.id),
            ),
          const SizedBox(height: 12),
          if (households.profiles.length < LocalHouseholds.maxProfiles)
            FilledButton.icon(
              onPressed: households.busy ? null : () => _add(context),
              icon: const Icon(Icons.add),
              label: const Text('Add local household'),
            )
          else
            const Text('This device has reached the local household limit.'),
        ],
      ),
    ),
  );
}

class _HouseholdNameDialog extends StatefulWidget {
  const _HouseholdNameDialog({required this.households});

  final LocalHouseholds households;

  @override
  State<_HouseholdNameDialog> createState() => _HouseholdNameDialogState();
}

class _HouseholdNameDialogState extends State<_HouseholdNameDialog> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _submit() {
    if (form.currentState!.validate()) {
      Navigator.pop(context, name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New local household'),
    content: Form(
      key: form,
      child: TextFormField(
        controller: name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Household name'),
        textInputAction: TextInputAction.done,
        validator: (value) => widget.households.nameError(value ?? ''),
        onFieldSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _submit,
        child: const Text('Create household'),
      ),
    ],
  );
}
