import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';
import '../services/update_service.dart';
import '../services/win32_native_service.dart';
import '../theme/loco_theme.dart';
import 'common_widgets.dart';

enum _UpdateStage { available, downloading, permissionNeeded, launched, error }

class UpdateExperienceDialog extends StatefulWidget {
  final ReleaseUpdateInfo info;
  const UpdateExperienceDialog({super.key, required this.info});

  @override
  State<UpdateExperienceDialog> createState() => _UpdateExperienceDialogState();
}

class _UpdateExperienceDialogState extends State<UpdateExperienceDialog>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const MethodChannel _permChannel =
      MethodChannel('com.narotech.locoshare/permissions');

  late final AnimationController _ambientCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _successCtrl;

  _UpdateStage _stage = _UpdateStage.available;
  double _progress = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  double _speedBps = 0;
  String _sourceLabel = 'GitHub Releases';
  String? _downloadedPath;
  String? _statusMessage;
  String? _error;
  bool _permGrantedAfterSettings = false;
  bool _cancelled = false;
  HttpClient? _activeClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    )..repeat(reverse: true);
    _successCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
  }

  @override
  void dispose() {
    _cancelled = true;
    _activeClient?.close(force: true);
    WidgetsBinding.instance.removeObserver(this);
    _ambientCtrl.dispose();
    _pulseCtrl.dispose();
    _successCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        Platform.isAndroid &&
        _stage == _UpdateStage.permissionNeeded) {
      _recheckInstallPermission();
    }
  }

  Future<void> _recheckInstallPermission() async {
    try {
      final allowed = await _permChannel.invokeMethod<bool>('canInstallPackages');
      if (!mounted) return;
      if (allowed == true) {
        setState(() {
          _permGrantedAfterSettings = true;
          _statusMessage = 'Permission granted — tap Install APK to finish updating!';
          _error = null;
        });
      }
    } catch (_) {}
  }

  Future<bool> _isValidApkFile(File file) async {
    try {
      if (!await file.exists()) return false;
      final len = await file.length();
      if (len < 1024 * 1024) return false;
      final raf = await file.open();
      try {
        final header = await raf.read(4);
        return header.length == 4 &&
            header[0] == 0x50 &&
            header[1] == 0x4B &&
            header[2] == 0x03 &&
            header[3] == 0x04;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  Future<void> _downloadFromUrl(String url, File outFile, String label) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _activeClient = client;
    final sw = Stopwatch()..start();
    var lastUiMs = 0;
    var lastBytes = 0;
    var lastSampleMs = 0;
    try {
      if (mounted) {
        setState(() => _sourceLabel = label);
      }
      final req = await client.getUrl(Uri.parse(url));
      req.followRedirects = true;
      req.maxRedirects = 8;
      req.headers.set('User-Agent', 'LocoShare-Updater/1.0');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException('Download failed (HTTP ${resp.statusCode})');
      }
      final sink = outFile.openWrite();
      final total = resp.contentLength;
      int received = 0;
      if (mounted && total > 0) {
        setState(() => _totalBytes = total);
      }
      await for (final chunk in resp) {
        if (_cancelled) {
          await sink.close();
          throw const _DownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        final nowMs = sw.elapsedMilliseconds;
        if (nowMs - lastUiMs >= 80 || (total > 0 && received == total)) {
          final dtMs = nowMs - lastSampleMs;
          double instSpeed = _speedBps;
          if (dtMs >= 220) {
            instSpeed = ((received - lastBytes) * 1000.0) / dtMs;
            lastBytes = received;
            lastSampleMs = nowMs;
          } else if (nowMs > 0 && _speedBps == 0) {
            instSpeed = (received * 1000.0) / nowMs;
          }
          lastUiMs = nowMs;
          if (mounted) {
            setState(() {
              _receivedBytes = received;
              if (total > 0) {
                _totalBytes = total;
                _progress = (received / total).clamp(0.0, 1.0);
              }
              _speedBps = instSpeed;
            });
          }
        }
      }
      await sink.flush();
      await sink.close();
      if (total > 0 && received != total) {
        throw HttpException('Incomplete download ($received of $total bytes).');
      }
    } finally {
      if (_activeClient == client) _activeClient = null;
      client.close(force: true);
    }
  }

  Future<void> _launchAndroidInstaller(String apkPath) async {
    setState(() {
      _error = null;
      _statusMessage = 'Opening Android installer...';
    });
    try {
      final res = await _permChannel.invokeMapMethod<String, dynamic>(
        'installApk',
        {'path': apkPath},
      );
      if (!mounted) return;
      final ok = res?['ok'] == true;
      final needsPerm = res?['needsPermission'] == true;
      final err = (res?['error'] ?? '').toString();
      if (ok) {
        _successCtrl.forward(from: 0);
        setState(() {
          _stage = _UpdateStage.launched;
          _permGrantedAfterSettings = false;
          _statusMessage =
              'Installer opened — tap Update on your phone to finish installing.';
        });
      } else if (needsPerm) {
        setState(() {
          _stage = _UpdateStage.permissionNeeded;
          _permGrantedAfterSettings = false;
          _statusMessage = err.isNotEmpty
              ? err
              : 'Allow Install unknown apps for LocoShare, then tap Install APK.';
          _error = null;
        });
      } else {
        setState(() {
          _stage = _UpdateStage.error;
          _statusMessage = null;
          _error = err.isNotEmpty ? err : 'Could not open Android package installer.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.error;
        _statusMessage = null;
        _error = 'Installer error: $e';
      });
    }
  }

  Future<void> _openInstallPermissionSettings() async {
    try {
      await _permChannel.invokeMethod('openInstallUnknownAppsSettings');
    } catch (_) {}
  }

  Future<void> _startOrInstall() async {
    if (_downloadedPath != null) {
      final existing = File(_downloadedPath!);
      if (Platform.isAndroid && await _isValidApkFile(existing)) {
        await _launchAndroidInstaller(existing.path);
        return;
      }
      if (Platform.isWindows && await existing.exists()) {
        final res = Win32NativeService.launchElevatedInstaller(existing.path);
        if (!mounted) return;
        if (res.ok) {
          _successCtrl.forward(from: 0);
          setState(() {
            _stage = _UpdateStage.launched;
            _error = null;
            _statusMessage = 'Windows installer started. Follow the setup prompt.';
          });
        } else {
          setState(() {
            _stage = _UpdateStage.error;
            _statusMessage = null;
            _error = res.error;
          });
        }
        return;
      }
    }

    final primaryUrl = widget.info.downloadUrl;
    final fallbackUrl =
        widget.info.tagName.isNotEmpty && widget.info.assetName.isNotEmpty
            ? 'https://locoshare.narotech.in/download/${Uri.encodeComponent(widget.info.tagName)}/${Uri.encodeComponent(widget.info.assetName)}'
            : '';
    if (primaryUrl.isEmpty && fallbackUrl.isEmpty) {
      setState(() {
        _stage = _UpdateStage.error;
        _error = 'No matching installer asset found for this platform.';
      });
      return;
    }

    _cancelled = false;
    setState(() {
      _stage = _UpdateStage.downloading;
      _progress = 0;
      _receivedBytes = 0;
      _totalBytes = 0;
      _speedBps = 0;
      _error = null;
      _statusMessage = null;
    });

    try {
      final tempDir = await getTemporaryDirectory();
      final outPath = p.join(
        tempDir.path,
        widget.info.assetName.isNotEmpty
            ? widget.info.assetName
            : (Platform.isWindows
                ? 'LocoShare-Setup-x64.exe'
                : 'LocoShare-Android-Release.apk'),
      );
      final outFile = File(outPath);
      if (await outFile.exists()) {
        await outFile.delete();
      }

      try {
        await _downloadFromUrl(
          primaryUrl.isNotEmpty ? primaryUrl : fallbackUrl,
          outFile,
          primaryUrl.isNotEmpty ? 'GitHub Releases' : 'LocoShare Mirror',
        );
      } catch (firstErr) {
        if (firstErr is _DownloadCancelled || _cancelled) rethrow;
        if (fallbackUrl.isNotEmpty && primaryUrl != fallbackUrl) {
          if (mounted) {
            setState(() {
              _progress = 0;
              _receivedBytes = 0;
              _speedBps = 0;
              _statusMessage = 'Switching to LocoShare Mirror...';
            });
          }
          await _downloadFromUrl(fallbackUrl, outFile, 'LocoShare Mirror');
        } else {
          rethrow;
        }
      }

      if (Platform.isAndroid && !await _isValidApkFile(outFile)) {
        throw const FileSystemException('Downloaded file is not a valid APK package.');
      }

      if (!mounted) return;
      setState(() {
        _downloadedPath = outFile.path;
        _progress = 1;
      });

      if (Platform.isWindows) {
        final res = Win32NativeService.launchElevatedInstaller(outFile.path);
        if (!mounted) return;
        if (res.ok) {
          _successCtrl.forward(from: 0);
          setState(() {
            _stage = _UpdateStage.launched;
            _error = null;
            _statusMessage = 'Windows installer started. Follow the setup prompt.';
          });
        } else {
          setState(() {
            _stage = _UpdateStage.error;
            _statusMessage = null;
            _error = res.error;
          });
        }
      } else {
        await _launchAndroidInstaller(outFile.path);
      }
    } on _DownloadCancelled {
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = _UpdateStage.error;
        _statusMessage = null;
        _error = e.toString();
      });
    }
  }

  void _cancelAndClose() {
    _cancelled = true;
    _activeClient?.close(force: true);
    Navigator.of(context).pop();
  }

  String _formatEta() {
    if (_totalBytes <= 0 || _speedBps <= 1024 || _receivedBytes >= _totalBytes) {
      return '';
    }
    final secs = ((_totalBytes - _receivedBytes) / _speedBps).ceil();
    if (secs < 60) return '~${secs}s left';
    final mins = secs ~/ 60;
    final rem = secs % 60;
    return '~${mins}m ${rem}s left';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;
    final surface = theme.cardTheme.color ?? theme.colorScheme.surface;
    final border = theme.dividerColor;
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 600;

    final cardContent = Container(
      constraints: BoxConstraints(
        maxWidth: isMobile ? double.infinity : 470,
        maxHeight: MediaQuery.of(context).size.height * (isMobile ? 0.86 : 0.82),
      ),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: accent.withValues(alpha: isDark ? 0.28 : 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: isDark ? 0.14 : 0.18),
            blurRadius: 42,
            spreadRadius: -4,
            offset: const Offset(0, 14),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.16),
            blurRadius: 32,
            offset: const Offset(0, 16),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, accent, isDark),
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.04),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: switch (_stage) {
                  _UpdateStage.available => _buildAvailableBody(context, accent, isDark, surface),
                  _UpdateStage.downloading => _buildDownloadingBody(context, accent, isDark, border),
                  _UpdateStage.permissionNeeded => _buildPermissionBody(context, accent, isDark),
                  _UpdateStage.launched => _buildLaunchedBody(context, accent, isDark),
                  _UpdateStage.error => _buildErrorBody(context, isDark),
                },
              ),
            ),
            _buildActions(context, accent, onAccent, isDark),
          ],
        ),
      ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isMobile ? 16 : 28,
        vertical: isMobile ? 22 : 28,
      ),
      child: cardContent,
    );
  }

  Widget _buildHeader(BuildContext context, Color accent, bool isDark) {
    final bgTop = Color.lerp(
      isDark ? const Color(0xFF10131B) : Colors.white,
      accent,
      isDark ? 0.14 : 0.13,
    )!;
    final bgBot = Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surface;

    return Container(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [bgTop, bgBot],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              // Animated glowing logo halo
              SizedBox(
                width: 62,
                height: 62,
                child: AnimatedBuilder(
                  animation: Listenable.merge([_ambientCtrl, _pulseCtrl]),
                  builder: (_, __) => CustomPaint(
                    painter: _HaloRingPainter(
                      rotation: _ambientCtrl.value * math.pi * 2,
                      pulse: _pulseCtrl.value,
                      accent: accent,
                    ),
                    child: Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF12151E) : Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.25 + 0.15 * _pulseCtrl.value),
                              blurRadius: 14,
                            ),
                          ],
                        ),
                        child: const Center(child: LocoLogo(size: 30)),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      switch (_stage) {
                        _UpdateStage.downloading => 'Downloading Update',
                        _UpdateStage.permissionNeeded => 'Almost Ready',
                        _UpdateStage.launched => 'Update Ready',
                        _UpdateStage.error => 'Update Interrupted',
                        _UpdateStage.available => 'Update Available',
                      },
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontSize: 22,
                            letterSpacing: -0.3,
                          ),
                    ),
                    const SizedBox(height: 6),
                    // Version pill: current -> latest
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _VersionBadge(
                          text: 'v${UpdateService.currentVersion}',
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.10),
                          textColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72),
                        ),
                        Icon(Icons.arrow_forward_rounded, size: 14, color: accent),
                        _VersionBadge(
                          text: 'v${widget.info.latestVersion}',
                          color: accent.withValues(alpha: 0.20),
                          textColor: isDark ? accent : LocoColors.mainText,
                          borderColor: accent.withValues(alpha: 0.55),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAvailableBody(
    BuildContext context,
    Color accent,
    bool isDark,
    Color surface,
  ) {
    final blocks = _parseMarkdownBlocks(widget.info.releaseNotes);
    return Padding(
      key: const ValueKey('available'),
      padding: const EdgeInsets.fromLTRB(22, 2, 22, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 15, color: accent),
              const SizedBox(width: 6),
              Text(
                'What\'s New',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.85),
                    ),
              ),
              const Spacer(),
              Text(
                Platform.isAndroid ? 'Android APK' : 'Windows x64',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Flexible(
            child: Container(
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.035)
                    : Colors.black.withValues(alpha: 0.028),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black,
                    Colors.black,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.06, 0.90, 1.0],
                ).createShader(bounds),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                  child: blocks.isEmpty
                      ? Text(
                          'Bug fixes, performance improvements, and stability updates.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final b in blocks) _buildMarkdownBlock(context, b, accent, isDark),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadingBody(
    BuildContext context,
    Color accent,
    bool isDark,
    Color border,
  ) {
    final pct = (_progress * 100).round().clamp(0, 100);
    final hasTotal = _totalBytes > 0;
    final eta = _formatEta();

    return Padding(
      key: const ValueKey('downloading'),
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 172,
            height: 172,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: _progress),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (_, animatedProgress, __) => AnimatedBuilder(
                animation: Listenable.merge([_ambientCtrl, _pulseCtrl]),
                builder: (_, __) => CustomPaint(
                  painter: _UpdateGaugePainter(
                    progress: hasTotal ? animatedProgress : -1,
                    orbit: _ambientCtrl.value * math.pi * 2,
                    pulse: _pulseCtrl.value,
                    accent: accent,
                    trackColor: border,
                    isDark: isDark,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Transform.translate(
                          offset: Offset(0, -2 + 4 * _pulseCtrl.value),
                          child: Icon(
                            Icons.downloading_rounded,
                            size: 24,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasTotal ? '$pct%' : '...',
                          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                                fontSize: 34,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                        ),
                        Text(
                          hasTotal ? 'downloaded' : 'connecting',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatPill(
                icon: Icons.data_usage_rounded,
                text: hasTotal
                    ? '${formatBytes(_receivedBytes)} / ${formatBytes(_totalBytes)}'
                    : formatBytes(_receivedBytes),
                accent: accent,
                isDark: isDark,
              ),
              if (_speedBps > 0)
                _StatPill(
                  icon: Icons.speed_rounded,
                  text: '${formatBytes(_speedBps.round())}/s',
                  accent: accent,
                  isDark: isDark,
                ),
              if (eta.isNotEmpty)
                _StatPill(
                  icon: Icons.schedule_rounded,
                  text: eta,
                  accent: accent,
                  isDark: isDark,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: LocoColors.success,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _statusMessage ?? 'Streaming from $_sourceLabel',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionBody(BuildContext context, Color accent, bool isDark) {
    final color = _permGrantedAfterSettings ? LocoColors.success : accent;
    return Padding(
      key: const ValueKey('permission'),
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (_, __) => Container(
              width: 82,
              height: 82,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.14 + 0.08 * _pulseCtrl.value),
                border: Border.all(
                  color: color.withValues(alpha: 0.45 + 0.25 * _pulseCtrl.value),
                  width: 2,
                ),
              ),
              child: Icon(
                _permGrantedAfterSettings
                    ? Icons.verified_rounded
                    : Icons.admin_panel_settings_rounded,
                size: 40,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _permGrantedAfterSettings
                ? 'Permission Enabled!'
                : 'Allow Unknown Apps to Install',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 18),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: color.withValues(alpha: isDark ? 0.10 : 0.09),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withValues(alpha: 0.30)),
            ),
            child: Text(
              _statusMessage ??
                  'Your APK is already downloaded & verified. Enable "Install unknown apps" for LocoShare, then tap Install APK.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLaunchedBody(BuildContext context, Color accent, bool isDark) {
    return Padding(
      key: const ValueKey('launched'),
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: CurvedAnimation(parent: _successCtrl, curve: Curves.elasticOut),
            child: Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: LocoColors.success.withValues(alpha: 0.16),
                border: Border.all(color: LocoColors.success, width: 2.2),
              ),
              child: const Icon(
                Icons.check_rounded,
                size: 48,
                color: LocoColors.success,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            Platform.isAndroid ? 'Installer Opened' : 'Setup Launched',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 19),
          ),
          const SizedBox(height: 6),
          Text(
            _statusMessage ?? 'Confirm the update prompt to finish installing.',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBody(BuildContext context, bool isDark) {
    return Padding(
      key: const ValueKey('error'),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: LocoColors.error.withValues(alpha: 0.14),
              border: Border.all(color: LocoColors.error.withValues(alpha: 0.5)),
            ),
            child: const Icon(Icons.error_outline_rounded, size: 38, color: LocoColors.error),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: LocoColors.error.withValues(alpha: isDark ? 0.12 : 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: LocoColors.error.withValues(alpha: 0.32)),
            ),
            child: Text(
              _error ?? 'Something went wrong while updating.',
              style: const TextStyle(color: LocoColors.error, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context, Color accent, Color onAccent, bool isDark) {
    final hasDownloadedApk = Platform.isAndroid && _downloadedPath != null;

    Widget fullPrimary({
      required String label,
      required IconData icon,
      required VoidCallback onPressed,
      Color? bg,
      Color? fg,
    }) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: bg ?? accent,
            foregroundColor: fg ?? onAccent,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 19),
          label: Text(label, style: const TextStyle(fontSize: 15)),
        ),
      );
    }

    Widget fullOutlined({
      required String label,
      required IconData icon,
      required VoidCallback onPressed,
    }) {
      return SizedBox(
        width: double.infinity,
        height: 46,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label, style: const TextStyle(fontSize: 14)),
        ),
      );
    }

    Widget subtleText(String label, VoidCallback onPressed) {
      return SizedBox(
        width: double.infinity,
        height: 40,
        child: TextButton(
          onPressed: onPressed,
          child: Text(label),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: switch (_stage) {
          _UpdateStage.available => [
              fullPrimary(
                label: 'Update Now',
                icon: Icons.system_update_alt_rounded,
                onPressed: _startOrInstall,
              ),
              const SizedBox(height: 6),
              subtleText('Later', () => Navigator.of(context).pop()),
            ],
          _UpdateStage.downloading => [
              subtleText('Cancel Download', _cancelAndClose),
            ],
          _UpdateStage.permissionNeeded => [
              if (!_permGrantedAfterSettings) ...[
                fullOutlined(
                  label: 'Allow Unknown Apps',
                  icon: Icons.settings_rounded,
                  onPressed: _openInstallPermissionSettings,
                ),
                const SizedBox(height: 10),
              ],
              fullPrimary(
                label: 'Install APK',
                icon: Icons.install_mobile_rounded,
                bg: _permGrantedAfterSettings ? LocoColors.success : accent,
                fg: _permGrantedAfterSettings ? Colors.white : onAccent,
                onPressed: _startOrInstall,
              ),
              const SizedBox(height: 6),
              subtleText('Later', () => Navigator.of(context).pop()),
            ],
          _UpdateStage.launched => [
              if (hasDownloadedApk) ...[
                fullOutlined(
                  label: 'Install Again',
                  icon: Icons.install_mobile_rounded,
                  onPressed: _startOrInstall,
                ),
                const SizedBox(height: 10),
              ],
              fullPrimary(
                label: 'Done',
                icon: Icons.check_circle_outline_rounded,
                bg: LocoColors.success,
                fg: Colors.white,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          _UpdateStage.error => [
              fullPrimary(
                label: hasDownloadedApk
                    ? 'Install APK'
                    : (_downloadedPath != null && Platform.isWindows
                        ? 'Launch Setup'
                        : 'Retry Download'),
                icon: hasDownloadedApk
                    ? Icons.install_mobile_rounded
                    : (_downloadedPath != null && Platform.isWindows
                        ? Icons.admin_panel_settings_rounded
                        : Icons.refresh_rounded),
                onPressed: _startOrInstall,
              ),
              const SizedBox(height: 6),
              subtleText('Close', () => Navigator.of(context).pop()),
            ],
        },
      ),
    );
  }

  Widget _buildMarkdownBlock(
    BuildContext context,
    _MdBlock block,
    Color accent,
    bool isDark,
  ) {
    final baseStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          fontSize: 13,
          height: 1.5,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.84),
        );
    switch (block.kind) {
      case _MdKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 5),
          child: Text(
            block.text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontSize: 13.5,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
          ),
        );
      case _MdKind.bullet:
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 5.5,
                height: 5.5,
                margin: const EdgeInsets.only(top: 7, right: 9),
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              Expanded(
                child: RichText(
                  text: TextSpan(
                    style: baseStyle,
                    children: _parseInlineSpans(block.text, baseStyle, accent, isDark),
                  ),
                ),
              ),
            ],
          ),
        );
      case _MdKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: RichText(
            text: TextSpan(
              style: baseStyle,
              children: _parseInlineSpans(block.text, baseStyle, accent, isDark),
            ),
          ),
        );
    }
  }

  List<_MdBlock> _parseMarkdownBlocks(String raw) {
    final blocks = <_MdBlock>[];
    for (final rawLine in raw.replaceAll('\r\n', '\n').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('# ')) continue; // Skip top title duplicated in header
      if (line.startsWith('## ')) {
        final t = line.substring(3).trim();
        if (t.toLowerCase() == 'downloads') break;
        blocks.add(_MdBlock(_MdKind.heading, t));
      } else if (line.startsWith('### ')) {
        blocks.add(_MdBlock(_MdKind.heading, line.substring(4).trim()));
      } else if (line.startsWith('- ') || line.startsWith('* ')) {
        blocks.add(_MdBlock(_MdKind.bullet, line.substring(2).trim()));
      } else {
        blocks.add(_MdBlock(_MdKind.paragraph, line));
      }
    }
    return blocks;
  }

  List<InlineSpan> _parseInlineSpans(
    String text,
    TextStyle? base,
    Color accent,
    bool isDark,
  ) {
    final spans = <InlineSpan>[];
    final tokenRe = RegExp(r'\*\*([^*]+)\*\*|`([^`]+)`|\*([^*]+)\*');
    var index = 0;
    for (final m in tokenRe.allMatches(text)) {
      if (m.start > index) {
        spans.add(TextSpan(text: text.substring(index, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(
          text: m.group(1),
          style: base?.copyWith(
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ));
      } else if (m.group(2) != null) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 1),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.16 : 0.14),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              m.group(2)!,
              style: TextStyle(
                fontSize: 11.5,
                color: isDark ? accent : LocoColors.mainText,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ));
      } else if (m.group(3) != null) {
        spans.add(TextSpan(
          text: m.group(3),
          style: base?.copyWith(fontStyle: FontStyle.italic),
        ));
      }
      index = m.end;
    }
    if (index < text.length) {
      spans.add(TextSpan(text: text.substring(index)));
    }
    return spans;
  }
}

enum _MdKind { heading, bullet, paragraph }

class _MdBlock {
  final _MdKind kind;
  final String text;
  const _MdBlock(this.kind, this.text);
}

class _VersionBadge extends StatelessWidget {
  final String text;
  final Color color;
  final Color textColor;
  final Color? borderColor;
  const _VersionBadge({
    required this.text,
    required this.color,
    required this.textColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null ? Border.all(color: borderColor!) : null,
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: textColor),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color accent;
  final bool isDark;
  const _StatPill({
    required this.icon,
    required this.text,
    required this.accent,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.055)
            : Colors.black.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: accent),
          const SizedBox(width: 5),
          Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.86),
                ),
          ),
        ],
      ),
    );
  }
}

class _HaloRingPainter extends CustomPainter {
  final double rotation;
  final double pulse;
  final Color accent;
  const _HaloRingPainter({
    required this.rotation,
    required this.pulse,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 2;
    canvas.drawCircle(
      c,
      r - 2 + 2.5 * pulse,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = accent.withValues(alpha: 0.22 + 0.16 * (1 - pulse)),
    );
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        colors: [
          accent.withValues(alpha: 0.0),
          accent.withValues(alpha: 0.9),
          accent.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.28, 0.55],
        transform: GradientRotation(rotation),
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _HaloRingPainter old) =>
      old.rotation != rotation || old.pulse != pulse || old.accent != accent;
}

class _UpdateGaugePainter extends CustomPainter {
  final double progress;
  final double orbit;
  final double pulse;
  final Color accent;
  final Color trackColor;
  final bool isDark;

  const _UpdateGaugePainter({
    required this.progress,
    required this.orbit,
    required this.pulse,
    required this.accent,
    required this.trackColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = size.width / 2 - 6;
    final trackR = outerR - 12;

    // Subtle breathing radial aura inside gauge
    canvas.drawCircle(
      center,
      trackR - 6,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: (isDark ? 0.18 : 0.14) + 0.06 * pulse),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: trackR)),
    );

    // Outer rotating comet ring
    canvas.drawCircle(
      center,
      outerR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          colors: [
            accent.withValues(alpha: 0.0),
            accent.withValues(alpha: 0.65),
            accent.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.22, 0.48],
          transform: GradientRotation(orbit),
        ).createShader(Rect.fromCircle(center: center, radius: outerR)),
    );

    // Base progress track
    canvas.drawCircle(
      center,
      trackR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..color = trackColor.withValues(alpha: isDark ? 0.6 : 0.85),
    );

    // Active progress arc (or indeterminate sweep)
    final rect = Rect.fromCircle(center: center, radius: trackR);
    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [
          accent.withValues(alpha: 0.65),
          accent,
          Color.lerp(accent, Colors.white, isDark ? 0.35 : 0.18)!,
        ],
        transform: GradientRotation(progress < 0 ? orbit : -math.pi / 2),
      ).createShader(rect);

    if (progress < 0) {
      canvas.drawArc(rect, orbit, math.pi * 0.65, false, activePaint);
    } else if (progress > 0.001) {
      canvas.drawArc(rect, -math.pi / 2, progress * math.pi * 2, false, activePaint);
      // Glowing leading dot
      final angle = -math.pi / 2 + progress * math.pi * 2;
      final dot = Offset(
        center.dx + math.cos(angle) * trackR,
        center.dy + math.sin(angle) * trackR,
      );
      canvas.drawCircle(
        dot,
        8,
        Paint()..color = accent.withValues(alpha: 0.35 + 0.2 * pulse),
      );
      canvas.drawCircle(
        dot,
        4.5,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _UpdateGaugePainter old) =>
      old.progress != progress ||
      old.orbit != orbit ||
      old.pulse != pulse ||
      old.accent != accent;
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}
