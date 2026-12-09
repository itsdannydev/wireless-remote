import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';

/// Runs scripts on the PC. Scripts from the PC's config.toml are read-only;
/// "custom" scripts are created, edited and deleted from here and stored on
/// the PC (if the PC config allows it).
class ScriptsTab extends StatelessWidget {
  const ScriptsTab({super.key, required this.client});

  final RemoteClient client;

  Future<void> _run(BuildContext context, PcScript script) async {
    if (script.needsConfirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Run "${script.name}"?'),
          content: script.description.isEmpty ? null : Text(script.description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Run'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    client.runScript(script);
  }

  Future<void> _delete(BuildContext context, PcScript script) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${script.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) client.deleteScript(script.id);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) => Scaffold(
        floatingActionButton: client.allowCustomScripts
            ? FloatingActionButton.extended(
                icon: const Icon(Icons.add),
                label: const Text('New script'),
                onPressed: () => showScriptEditor(context, client),
              )
            : null,
        body: RefreshIndicator(
          onRefresh: () async => client.refreshScripts(),
          child: client.scripts.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Text(
                      client.allowCustomScripts
                          ? 'No scripts yet.\n\nTap "New script" to add one, '
                                'or add [[scripts]] entries to the PC agent '
                                'config and pull down to refresh.'
                          : 'No scripts configured.\n\nAdd [[scripts]] entries '
                                'to the PC agent config (config.toml) and pull '
                                'down to refresh.',
                    ),
                  ],
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
                  children: [
                    for (final MapEntry(key: title, value: scripts)
                        in _sections().entries) ...[
                      _header(context, title),
                      for (final s in scripts) _tile(context, s),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  /// Scripts grouped by section, in order of first appearance; the default
  /// section comes first and Power last.
  Map<String, List<PcScript>> _sections() {
    final sections = <String, List<PcScript>>{'Scripts': []};
    for (final s in client.scripts.where((s) => !s.isPower)) {
      sections
          .putIfAbsent(s.group.isEmpty ? 'Scripts' : s.group, () => [])
          .add(s);
    }
    final power = client.scripts.where((s) => s.isPower).toList();
    if (power.isNotEmpty) sections['Power'] = power;
    sections.removeWhere((_, list) => list.isEmpty);
    return sections;
  }

  Widget _header(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
    child: Row(
      children: [
        if (title == 'Power') ...[
          Icon(
            Icons.power_settings_new,
            size: 18,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 6),
        ],
        Text(title, style: Theme.of(context).textTheme.titleSmall),
      ],
    ),
  );

  Widget _tile(BuildContext context, PcScript s) {
    final running = client.runningScripts.contains(s.id);
    final subtitle = [
      if (s.description.isNotEmpty) s.description,
      if (s.custom && s.command != null) s.command!,
    ].join('\n');

    return Card(
      child: ListTile(
        leading: Icon(
          s.isPower
              ? _powerIcon(s.id)
              : s.custom
              ? Icons.terminal
              : Icons.play_circle_outline,
          color: s.isPower ? Theme.of(context).colorScheme.error : null,
        ),
        title: Text(s.name),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: running
            ? const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : s.custom
            ? PopupMenuButton<String>(
                onSelected: (choice) => choice == 'edit'
                    ? showScriptEditor(context, client, script: s)
                    : _delete(context, s),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              )
            : (s.needsConfirm && !s.isPower
                  ? const Icon(Icons.warning_amber)
                  : null),
        onTap: running ? null : () => _run(context, s),
      ),
    );
  }
}

IconData _powerIcon(String id) => switch (id) {
  'lock' => Icons.lock_outline,
  'suspend' => Icons.bedtime_outlined,
  'shutdown' => Icons.power_settings_new,
  'reboot' || 'restart' => Icons.restart_alt,
  _ => Icons.power_settings_new,
};

/// Bottom sheet to create a custom script, or edit [script].
Future<void> showScriptEditor(
  BuildContext context,
  RemoteClient client, {
  PcScript? script,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _ScriptEditor(client: client, script: script),
  );
}

class _ScriptEditor extends StatefulWidget {
  const _ScriptEditor({required this.client, this.script});

  final RemoteClient client;
  final PcScript? script;

  @override
  State<_ScriptEditor> createState() => _ScriptEditorState();
}

class _ScriptEditorState extends State<_ScriptEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.script?.name);
  late final _command = TextEditingController(text: widget.script?.command);
  late final _description = TextEditingController(
    text: widget.script?.description,
  );
  late bool _confirm = widget.script?.confirm ?? false;
  late bool _detach = widget.script?.detach ?? false;

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    _description.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    widget.client.saveScript(
      id: widget.script?.id,
      name: _name.text.trim(),
      command: _command.text.trim(),
      description: _description.text.trim(),
      confirm: _confirm,
      detach: _detach,
    );
    Navigator.pop(context);
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.script == null ? 'New script' : 'Edit script',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
                validator: _required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _command,
                minLines: 2,
                maxLines: 6,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: const InputDecoration(
                  labelText: 'Command',
                  hintText: 'e.g. notify-send hi  or  ~/bin/backup.sh',
                  helperText: 'Runs in a shell on the PC, in your home folder',
                  border: OutlineInputBorder(),
                ),
                validator: _required,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _description,
                decoration: const InputDecoration(
                  labelText: 'Description (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ask before running'),
                value: _confirm,
                onChanged: (v) => setState(() => _confirm = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Run in background'),
                subtitle: const Text(
                  'For apps that stay open (browser, editor...). No output.',
                ),
                value: _detach,
                onChanged: (v) => setState(() => _detach = v),
              ),
              const SizedBox(height: 8),
              FilledButton(onPressed: _save, child: const Text('Save on PC')),
            ],
          ),
        ),
      ),
    );
  }
}
