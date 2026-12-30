import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  bool _isRegenerating = false;

  Future<void> _regenerateCode(AppState state) async {
    setState(() => _isRegenerating = true);
    await Future.delayed(const Duration(milliseconds: 220));
    state.network.regenerateDiscoveryCode();
    if (mounted) setState(() => _isRegenerating = false);
  }

  Future<void> _openQrScanner(BuildContext context, AppState state) async {
    if (!Platform.isAndroid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Camera QR scanning is available on Android. Use Pair Device on Windows.')),
      );
      return;
    }
    final granted = await state.platform.requestCameraPermission();
    if (!granted || !context.mounted) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera permission is required to scan QR codes.')),
        );
      }
      return;
    }

    bool handled = false;
    final scannerCtrl = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
    );
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('Scan LocoShare QR')),
          body: MobileScanner(
            controller: scannerCtrl,
            onDetect: (capture) async {
              if (handled) return;
              final raw = capture.barcodes.firstOrNull?.rawValue;
              if (raw == null || !raw.contains('"locoshare"')) return;
              handled = true;
              await scannerCtrl.stop();
              if (!ctx.mounted) return;
              if (Navigator.of(ctx).canPop()) {
                Navigator.of(ctx).pop();
              }
              try {
                final paired = await state.connectFromQrPayload(raw);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Paired securely with ${paired.name}'),
                      backgroundColor: LocoColors.success,
                    ),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('QR pairing failed: $e'),
                      backgroundColor: LocoColors.error,
                    ),
                  );
                }
              }
            },
          ),
        ),
      ),
    );
    await scannerCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final code = state.network.discoveryCode;
    final qrPayload = state.network.buildQrPayload();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Receive', style: Theme.of(context).textTheme.headlineMedium),
              ),
              const SizedBox(height: 16),

              // Device Header
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  deviceTypeIcon(state.localDeviceType, state.localPlatform),
                  size: 34,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 10),
              Text('This device', style: Theme.of(context).textTheme.bodyMedium),
              Text(
                state.settings.deviceName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '${state.network.localIp}:${state.network.tcpPort}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 20),

              // 4-Digit Discovery Code
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < code.length; i++)
                    Container(
                      width: 54,
                      height: 62,
                      margin: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardTheme.color,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Theme.of(context).dividerColor),
                      ),
                      child: Text(
                        code[i],
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Enter this code on the other device for quick discovery.\nConnections are authenticated with X25519 + ChaCha20-Poly1305.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 20),

              // QR Code Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          QrImageView(
                            data: qrPayload,
                            version: QrVersions.auto,
                            size: 200,
                            backgroundColor: Colors.white,
                            eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: LocoColors.mainText,
                            ),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: LocoColors.mainText,
                            ),
                          ),
                          Container(
                            width: 40,
                            height: 40,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const LocoLogo(size: 24),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Fingerprint: ${state.security.fingerprint}',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Actions
              Row(
                children: [
                  Expanded(
                    child: LocoLoadingButton(
                      label: 'Refresh QR',
                      loadingLabel: 'Generating...',
                      icon: Icons.refresh_rounded,
                      outlined: true,
                      isLoading: _isRegenerating,
                      onPressed: () => _regenerateCode(state),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LocoLoadingButton(
                      label: 'Share Code',
                      loadingLabel: 'Sharing...',
                      icon: Icons.share_rounded,
                      onPressed: () async {
                        final msg =
                            'Connect to ${state.settings.deviceName} on LocoShare — Code: $code (${state.network.localIp}:${state.network.tcpPort})';
                        await Clipboard.setData(ClipboardData(text: msg));
                        if (Platform.isAndroid) {
                          await Share.share(msg);
                        } else if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Discovery code copied to clipboard')),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              if (Platform.isAndroid) ...[
                const SizedBox(height: 12),
                LocoLoadingButton(
                  width: double.infinity,
                  label: 'Scan Another Device QR',
                  loadingLabel: 'Opening...',
                  icon: Icons.qr_code_scanner_rounded,
                  outlined: true,
                  onPressed: () => _openQrScanner(context, state),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
