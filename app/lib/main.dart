import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'models/models.dart';
import 'screens/app_shell.dart';
import 'screens/loading_screen.dart';
import 'screens/permission_gate_screen.dart';
import 'services/win32_native_service.dart';
import 'state/app_state.dart';
import 'theme/loco_theme.dart';

Future<void> main(List<String> args) async {
  if (Platform.isWindows) {
    final callUri = args.where((a) => a.startsWith('locoshare://call/')).firstOrNull;
    if (callUri != null) {
      try {
        final portFile = File(Win32NativeService.getWindowsControlPortFilePath());
        if (portFile.existsSync()) {
          final port = int.tryParse(portFile.readAsStringSync().trim());
          if (port != null && port > 0) {
            final sock = await Socket.connect('127.0.0.1', port, timeout: const Duration(seconds: 2));
            sock.writeln(callUri);
            await sock.flush();
            await sock.close();
          }
        }
      } catch (_) {}
      exit(0);
    }
  }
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
    final preset = state.isInitialized
        ? state.settings.themePreset
        : LocoThemePreset.goldenWhite;

    final lightPreset = preset.isDark ? LocoThemePreset.goldenWhite : preset;
    final darkPreset = preset.isDark ? preset : LocoThemePreset.githubDark;

    final themeMode = switch (mode) {
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
      AppearanceMode.system => ThemeMode.system,
    };

    return MaterialApp(
      title: 'LocoShare',
      debugShowCheckedModeBanner: false,
      theme: LocoTheme.build(lightPreset, accent),
      darkTheme: LocoTheme.build(darkPreset, accent),
      themeMode: themeMode,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.97, end: 1.0).animate(anim),
            child: child,
          ),
        ),
        child: state.isExiting
            ? LoadingScreen(
                key: const ValueKey('exiting'),
                statusText: state.loadingStatus,
                isExiting: true,
              )
            : (!state.isInitialized
                ? LoadingScreen(
                    key: const ValueKey('loading'),
                    statusText: state.loadingStatus,
                  )
                : (!state.permissionGatePassed && !state.hasAllRequiredPermissions
                    ? const PermissionGateScreen(key: ValueKey('perm_gate'))
                    : const AppShell(key: ValueKey('shell')))),
      ),
    );
  }
}
