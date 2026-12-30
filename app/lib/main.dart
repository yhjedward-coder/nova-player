import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'src/player_page.dart';
import 'src/store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux)) {
    await windowManager.ensureInitialized();
    await windowManager.setTitle('新星播放器 Nova Player');
    await windowManager.setMinimumSize(const Size(720, 480));
  }
  final store = await NovaStore.load();
  runApp(NovaPlayerApp(store: store));
}

class NovaPlayerApp extends StatelessWidget {
  const NovaPlayerApp({super.key, required this.store});

  final NovaStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '新星播放器 Nova Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF3D7BFF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: PlayerPage(store: store),
    );
  }
}
