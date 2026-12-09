import 'package:material_ui/material_ui.dart';

import '../services/bt_channel.dart';
import '../services/remote_client.dart';
import 'settings_sheet.dart';

/// Lists paired Bluetooth devices so the user can pick their PC.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.client});

  final RemoteClient client;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen>
    with WidgetsBindingObserver {
  List<BtDevice>? _devices;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from Android's Bluetooth settings: refresh the list.
    // (Only once set up, so permission/enable dialogs don't re-trigger it.)
    if (state == AppLifecycleState.resumed && _ready) _load();
  }

  Future<void> _load() async {
    final ready = await widget.client.prepareBluetooth();
    final devices = ready ? await widget.client.pairedDevices() : <BtDevice>[];
    if (!mounted) return;
    setState(() {
      _ready = ready;
      _devices = devices;
    });
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final lastAddress = client.settings.lastDeviceAddress;
    final devices = [...?_devices]
      ..sort(
        (a, b) => (b.address == lastAddress ? 1 : 0).compareTo(
          a.address == lastAddress ? 1 : 0,
        ),
      );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Wireless Remote'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.tune),
            onPressed: () => showSettingsSheet(context, client.settings),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: client,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Choose your PC',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'Pair the PC in Android Bluetooth settings first, and start '
              'agent.py on it.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            if (client.lastError != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(client.lastError!),
                ),
              ),
            if (!_ready && _devices != null)
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.bluetooth),
                label: const Text('Turn on Bluetooth / grant permission'),
              ),
            if (_ready && devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('No paired devices yet.'),
              ),
            for (final d in devices)
              Card(
                child: ListTile(
                  leading: Icon(
                    d.address == lastAddress ? Icons.computer : Icons.bluetooth,
                  ),
                  title: Text(d.name),
                  subtitle: Text(d.address),
                  trailing:
                      client.state == LinkState.connecting &&
                          client.device?.address == d.address
                      ? const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: client.state == LinkState.connecting
                      ? null
                      : () => client.connect(d),
                ),
              ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: client.openBluetoothSettings,
              icon: const Icon(Icons.settings_bluetooth),
              label: const Text('Pair a new device'),
            ),
          ],
        ),
      ),
    );
  }
}
