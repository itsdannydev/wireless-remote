import 'package:material_ui/material_ui.dart';

import '../services/settings.dart';

Future<void> showSettingsSheet(BuildContext context, AppSettings settings) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Settings', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                'Pointer speed: ${settings.pointerSpeed.toStringAsFixed(1)}',
              ),
              Slider(
                value: settings.pointerSpeed,
                min: 0.5,
                max: 4,
                divisions: 35,
                onChanged: (v) => settings.pointerSpeed = v,
              ),
              Text('Scroll speed: ${settings.scrollSpeed.toStringAsFixed(1)}'),
              Slider(
                value: settings.scrollSpeed,
                min: 0.2,
                max: 3,
                divisions: 28,
                onChanged: (v) => settings.scrollSpeed = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Natural scrolling'),
                subtitle: const Text('Content follows your fingers'),
                value: settings.naturalScroll,
                onChanged: (v) => settings.naturalScroll = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Volume buttons control PC'),
                subtitle: const Text('While connected and the app is open'),
                value: settings.volumeKeysControlPc,
                onChanged: (v) => settings.volumeKeysControlPc = v,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep screen on while connected'),
                value: settings.keepScreenOn,
                onChanged: (v) => settings.keepScreenOn = v,
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: settings.pin,
                decoration: const InputDecoration(
                  labelText: 'PIN (optional)',
                  helperText: 'Must match "pin" in the PC agent config',
                  border: OutlineInputBorder(),
                ),
                obscureText: true,
                onChanged: (v) => settings.pin = v,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
