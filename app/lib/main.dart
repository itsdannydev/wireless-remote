import 'package:material_ui/material_ui.dart';

import 'screens/connect_screen.dart';
import 'screens/remote_screen.dart';
import 'services/remote_client.dart';
import 'services/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await AppSettings.load();
  runApp(WirelessRemoteApp(client: RemoteClient(settings)));
}

class WirelessRemoteApp extends StatelessWidget {
  const WirelessRemoteApp({super.key, required this.client});

  final RemoteClient client;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Wireless Remote',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3D7BFF),
          brightness: Brightness.dark,
        ),
      ),
      home: ListenableBuilder(
        listenable: client,
        builder: (context, _) => client.isConnected
            ? RemoteScreen(client: client)
            : ConnectScreen(client: client),
      ),
    );
  }
}
