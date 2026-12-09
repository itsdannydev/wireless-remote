import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';
import '../widgets/touchpad.dart';
import 'keyboard_tab.dart';
import 'media_tab.dart';
import 'scripts_tab.dart';
import 'settings_sheet.dart';

class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key, required this.client});

  final RemoteClient client;

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  int _tab = 0;
  late final StreamSubscription<ScriptResult> _results;
  late final StreamSubscription<String> _errors;

  @override
  void initState() {
    super.initState();
    _results = widget.client.scriptResults.listen(_showResult);
    _errors = widget.client.errors.listen(_showError);
  }

  @override
  void dispose() {
    _results.cancel();
    _errors.cancel();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('PC: $message')));
  }

  void _showResult(ScriptResult r) {
    final name =
        widget.client.scripts
            .where((s) => s.id == r.id)
            .map((s) => s.name)
            .firstOrNull ??
        r.id;
    final status = r.ok ? 'finished' : 'failed (exit ${r.code ?? '?'})';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$name $status'),
          action: r.output.trim().isEmpty
              ? null
              : SnackBarAction(
                  label: 'Output',
                  onPressed: () => showDialog(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(name),
                      content: SingleChildScrollView(
                        child: SelectableText(
                          r.output,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final tabs = [
      _TouchpadTab(client: client),
      KeyboardTab(client: client, active: _tab == 1),
      MediaTab(client: client),
      ScriptsTab(client: client),
    ];

    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: client,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(client.pcName ?? client.device?.name ?? 'PC'),
              Text(
                client.volume == null
                    ? 'Connected'
                    : 'Connected · volume ${client.volume}%'
                          '${client.muted ? ' (muted)' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.tune),
            onPressed: () => showSettingsSheet(context, client.settings),
          ),
          IconButton(
            tooltip: 'Disconnect',
            icon: const Icon(Icons.link_off),
            onPressed: client.disconnect,
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(index: _tab, children: tabs),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.touch_app), label: 'Touchpad'),
          NavigationDestination(icon: Icon(Icons.keyboard), label: 'Keyboard'),
          NavigationDestination(icon: Icon(Icons.computer), label: 'System'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Scripts'),
        ],
      ),
    );
  }
}

class _TouchpadTab extends StatelessWidget {
  const _TouchpadTab({required this.client});

  final RemoteClient client;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Expanded(child: Touchpad(client: client)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: MouseButtonPad(
                  client: client,
                  button: 'left',
                  label: 'Left',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: MouseButtonPad(
                  client: client,
                  button: 'middle',
                  label: 'Middle',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: MouseButtonPad(
                  client: client,
                  button: 'right',
                  label: 'Right',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
