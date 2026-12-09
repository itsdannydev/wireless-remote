import 'package:material_ui/material_ui.dart';

import '../services/remote_client.dart';

class MediaTab extends StatelessWidget {
  const MediaTab({super.key, required this.client});

  final RemoteClient client;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: client,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (client.brightness != null) ...[
            Text('Brightness', style: text.titleMedium),
            const SizedBox(height: 8),
            _BrightnessControl(client: client),
            const SizedBox(height: 32),
          ],
          Text('Volume', style: text.titleMedium),
          const SizedBox(height: 4),
          Text(
            client.settings.volumeKeysControlPc
                ? 'Your phone volume buttons control the PC too.'
                : 'Volume buttons control the phone (see settings).',
            style: text.bodySmall,
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton.filledTonal(
                iconSize: 36,
                tooltip: 'Volume down',
                icon: const Icon(Icons.volume_down),
                onPressed: () => client.volumeAction('down'),
              ),
              Column(
                children: [
                  Text(
                    client.volume == null ? '--' : '${client.volume}%',
                    style: text.headlineMedium,
                  ),
                  if (client.muted) Text('muted', style: text.bodySmall),
                ],
              ),
              IconButton.filledTonal(
                iconSize: 36,
                tooltip: 'Volume up',
                icon: const Icon(Icons.volume_up),
                onPressed: () => client.volumeAction('up'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton.icon(
              icon: Icon(client.muted ? Icons.volume_off : Icons.volume_mute),
              label: Text(client.muted ? 'Unmute' : 'Mute'),
              onPressed: () => client.volumeAction('mute'),
            ),
          ),
          const SizedBox(height: 40),
          Text('Playback', style: text.titleMedium),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                iconSize: 40,
                tooltip: 'Previous',
                icon: const Icon(Icons.skip_previous),
                onPressed: () => client.media('previous'),
              ),
              IconButton.filled(
                iconSize: 56,
                tooltip: 'Play / pause',
                icon: const Icon(Icons.play_arrow),
                onPressed: () => client.media('play_pause'),
              ),
              IconButton(
                iconSize: 40,
                tooltip: 'Next',
                icon: const Icon(Icons.skip_next),
                onPressed: () => client.media('next'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BrightnessControl extends StatefulWidget {
  const _BrightnessControl({required this.client});

  final RemoteClient client;

  @override
  State<_BrightnessControl> createState() => _BrightnessControlState();
}

class _BrightnessControlState extends State<_BrightnessControl> {
  static const _sendEvery = Duration(milliseconds: 120);

  double? _dragValue;
  DateTime _lastSent = DateTime(0);

  void _send(double v, {bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastSent) < _sendEvery) return;
    _lastSent = now;
    widget.client.brightnessAction('set', v.round());
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final value = (_dragValue ?? client.brightness ?? 50).toDouble();
    return Row(
      children: [
        IconButton(
          tooltip: 'Brightness down',
          icon: const Icon(Icons.brightness_low),
          onPressed: () => client.brightnessAction('down'),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(1, 100),
            min: 1,
            max: 100,
            label: '${value.round()}%',
            divisions: 99,
            onChanged: (v) {
              setState(() => _dragValue = v);
              _send(v);
            },
            onChangeEnd: (v) {
              _send(v, force: true);
              setState(() => _dragValue = null);
            },
          ),
        ),
        SizedBox(
          width: 44,
          child: Text('${value.round()}%', textAlign: TextAlign.end),
        ),
        IconButton(
          tooltip: 'Brightness up',
          icon: const Icon(Icons.brightness_high),
          onPressed: () => client.brightnessAction('up'),
        ),
      ],
    );
  }
}
