import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/sync_key.dart';

/// First launch on a device: enter your sync key (or make one, on your
/// first device). Replaces signing in.
class SyncKeySetupScreen extends StatefulWidget {
  const SyncKeySetupScreen({
    super.key,
    required this.onConnected,
    this.check = SyncKey.check,
    this.keyFile,
  });

  /// Called with the key once it's accepted (and saved).
  final ValueChanged<String> onConnected;

  /// Asks the server whether [key] works; returns a problem or null.
  final Future<String?> Function(String key) check;

  /// Where to save the key; the app's folder by default (tests).
  final Future<File> Function()? keyFile;

  @override
  State<SyncKeySetupScreen> createState() => _SyncKeySetupScreenState();
}

class _SyncKeySetupScreenState extends State<SyncKeySetupScreen> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Set after "Create a new key", to show the rules to paste.
  bool _created = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final key = _key.text.trim();
    if (!SyncKey.isValid(key)) {
      setState(
        () => _error =
            'A sync key is at least 20 letters and digits. Copy it from '
            'another device (⋮ → Sync key…), or from Firebase if you used '
            'email sign-in before.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await widget.check(key);
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _busy = false;
        _error = problem;
      });
      return;
    }
    await SyncKey.save(key, file: widget.keyFile);
    widget.onConnected(key);
  }

  void _create() => setState(() {
    _key.text = SyncKey.generate();
    _created = true;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Taskflow', style: theme.textTheme.headlineMedium),
                  const SizedBox(height: 8),
                  const Text(
                    'Enter your sync key to see your tasks and calendars on '
                    'this device. It\'s shown on your other devices under '
                    '⋮ → Sync key….',
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _key,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'Sync key',
                      errorText: _error,
                      errorMaxLines: 4,
                    ),
                    style: const TextStyle(fontFamily: 'monospace'),
                    // Shows the rules hint once a whole key is typed.
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _connect(),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _connect,
                    child: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Connect'),
                  ),
                  const SizedBox(height: 24),
                  const Divider(),
                  const SizedBox(height: 8),
                  Text(
                    'Used email sign-in before? Your key is your Firebase '
                    'user ID: Firebase console → Authentication → Users → '
                    'User UID. Your data stays where it is.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _busy ? null : _create,
                      child: const Text('First device? Create a new key'),
                    ),
                  ),
                  if (_created || SyncKey.isValid(_key.text))
                    _RulesHint(syncKey: _key.text.trim()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Explains that the database rules must allow the key, with a button
/// that copies them.
class _RulesHint extends StatelessWidget {
  const _RulesHint({required this.syncKey});
  final String syncKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your Firestore rules must allow this key. In the Firebase '
            'console → Firestore Database → Rules, replace the rules with '
            'these, then Publish.',
            style: theme.textTheme.bodySmall,
          ),
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy rules'),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: SyncKey.rulesFor(syncKey)),
              );
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('Rules copied')));
            },
          ),
        ],
      ),
    );
  }
}

/// ⋮ → Sync key…: shows this device's key, to set up another device, and
/// lets you switch to a different one.
class SyncKeyScreen extends StatelessWidget {
  const SyncKeyScreen({
    super.key,
    required this.syncKey,
    required this.onSwitch,
  });

  final String syncKey;

  /// Forgets the key on this device and goes back to setup.
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Sync key')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Enter this key on your other devices to see the same tasks and '
            'calendars. Treat it like a password: anyone with it can read '
            'and change your data.',
          ),
          const SizedBox(height: 16),
          SelectableText(
            syncKey,
            style: theme.textTheme.titleMedium!.copyWith(
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy key'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: syncKey));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('Key copied')));
              },
            ),
          ),
          const SizedBox(height: 8),
          _RulesHint(syncKey: syncKey),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.logout),
            title: const Text('Use a different key on this device'),
            subtitle: const Text(
              'This device stops syncing until you enter a key again. '
              'Nothing is deleted.',
            ),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Disconnect this device?'),
                  content: const Text(
                    'Make sure you have the key saved somewhere (another '
                    'device shows it too) before you continue.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Disconnect'),
                    ),
                  ],
                ),
              );
              if (ok != true) return;
              await SyncKey.clear();
              onSwitch();
            },
          ),
        ],
      ),
    );
  }
}
