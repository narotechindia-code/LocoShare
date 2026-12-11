import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'models/models.dart';
import 'screens/app_shell.dart';
import 'screens/loading_screen.dart';
import 'state/app_state.dart';
import 'theme/loco_theme.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState()..init(launchArgs: args),
      child: const LocoShareApp(),
    ),
  );
}

class LocoShareApp extends StatelessWidget {
  const LocoShareApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = state.isInitialized
        ? state.settings.accentColor
        : LocoColors.primaryYellow;
    final mode = state.isInitialized
        ? state.settings.appearanceMode
        : AppearanceMode.light;

    final themeMode = switch (mode) {
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
      AppearanceMode.system => ThemeMode.system,
    };

    return MaterialApp(
      title: 'LocoShare',
      debugShowCheckedModeBanner: false,
      theme: LocoTheme.light(accent),
      darkTheme: LocoTheme.dark(accent),
      themeMode: themeMode,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        child: state.isInitialized
            ? const AppShell()
            : LoadingScreen(statusText: state.loadingStatus),
      ),
    );
  }
}
