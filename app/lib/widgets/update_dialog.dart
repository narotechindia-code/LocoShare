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

  late final AnimationController _shimmerCtrl;
  late final AnimationController _checkCtrl;

  _UpdateStage _stage = _UpdateStage.available;
  double _progress = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  double _speedBps = 0;
  String _sourceLabel = 'GitHub Releases';
  String? _downloadedPath;
  String? _statusMessage;
  String? _error;
  String? _errorDetails;
  bool _showDetails = false;
  bool _permGrantedAfterSettings = false;
  bool _cancelled = false;
  bool _verifying = false;
  HttpClient? _activeClient;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
    _checkCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void dispose() {
    _cancelled = true;
    _activeClient?.close(force: true);
    WidgetsBinding.instance.removeObserver(this);
    _shimmerCtrl.dispose();
    _checkCtrl.dispose();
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
          _statusMessage = 'Permission enabled. Tap Install APK to finish.';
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

  ({String summary, String? details}) _cleanError(Object e) {
    final raw = e.toString().trim();
    final lower = raw.toLowerCase();
    if (lower.contains('requires elevation')) {
      return (
        summary: 'Administrator permission is required to run setup.',
        details: raw,
      );
    }
    if (lower.contains('socketexception') || lower.contains('failed host lookup')) {
      return (
        summary: 'Unable to reach the update server. Check your internet connection.',
        details: raw,
      );
    }
    if (lower.contains('http 404') || lower.contains('http 5')) {
      return (
        summary: 'The release package is temporarily unavailable.',
        details: raw,
      );
    }
    if (raw.length > 120) {
      return (
        summary: raw.split('\n').first.trim(),
        details: raw,
      );
    }
    return (summary: raw, details: null);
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
        if (nowMs - lastUiMs >= 65 || (total > 0 && received == total)) {
          final dtMs = nowMs - lastSampleMs;
          double instSpeed = _speedBps;
          if (dtMs >= 200) {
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
      _errorDetails = null;
      _statusMessage = 'Launching installer...';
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
        _checkCtrl.forward(from: 0);
        setState(() {
          _stage = _UpdateStage.launched;
          _permGrantedAfterSettings = false;
          _statusMessage = 'Confirm Update in the Android prompt to finish.';
        });
      } else if (needsPerm) {
        setState(() {
          _stage = _UpdateStage.permissionNeeded;
          _permGrantedAfterSettings = false;
          _statusMessage = 'Enable "Install unknown apps" once, then install.';
          _error = null;
        });
      } else {
        setState(() {
          _stage = _UpdateStage.error;
          _statusMessage = null;
          _error = err.isNotEmpty ? err : 'Could not open Android package installer.';
          _errorDetails = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final cleaned = _cleanError(e);
      setState(() {
        _stage = _UpdateStage.error;
        _statusMessage = null;
        _error = cleaned.summary;
        _errorDetails = cleaned.details;
      });
    }
  }

  Future<void> _launchWindowsInstaller(String exePath) async {
    final res = Win32NativeService.launchElevatedInstaller(exePath);
    if (!mounted) return;
    if (res.ok) {
      _checkCtrl.forward(from: 0);
      setState(() {
        _stage = _UpdateStage.launched;
        _error = null;
        _errorDetails = null;
        _statusMessage = 'Setup launched with Administrator rights.';
      });
    } else {
      final cleaned = _cleanError(res.error);
      setState(() {
        _stage = _UpdateStage.error;
        _statusMessage = null;
        _error = cleaned.summary;
        _errorDetails = cleaned.details;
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
        await _launchWindowsInstaller(existing.path);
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
        _error = 'No installer asset found for this platform.';
        _errorDetails = null;
      });
      return;
    }

    _cancelled = false;
    setState(() {
      _stage = _UpdateStage.downloading;
      _verifying = false;
      _progress = 0;
      _receivedBytes = 0;
      _totalBytes = 0;
      _speedBps = 0;
      _error = null;
      _errorDetails = null;
      _showDetails = false;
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
              _statusMessage = 'Switching to LocoShare Mirror';
            });
          }
          await _downloadFromUrl(fallbackUrl, outFile, 'LocoShare Mirror');
        } else {
          rethrow;
        }
      }

      if (mounted) setState(() => _verifying = true);
      if (Platform.isAndroid && !await _isValidApkFile(outFile)) {
        throw const FileSystemException('Downloaded file is not a valid APK package.');
      }

      if (!mounted) return;
      setState(() {
        _verifying = false;
        _downloadedPath = outFile.path;
        _progress = 1;
      });

      if (Platform.isWindows) {
        await _launchWindowsInstaller(outFile.path);
      } else {
        await _launchAndroidInstaller(outFile.path);
      }
    } on _DownloadCancelled {
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final cleaned = _cleanError(e);
      setState(() {
        _verifying = false;
        _stage = _UpdateStage.error;
        _statusMessage = null;
        _error = cleaned.summary;
        _errorDetails = cleaned.details;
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
    if (secs < 60) return '${secs}s left';
    final mins = secs ~/ 60;
    final rem = secs % 60;
    return '${mins}m ${rem}s left';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;
    final surface = isDark ? const Color(0xFF0E1117) : const Color(0xFFFFFFFF);
    final isMobile = MediaQuery.of(context).size.width < 580;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isMobile ? 16 : 28,
        vertical: 24,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isMobile ? double.infinity : 490,
          maxHeight: MediaQuery.of(context).size.height * 0.84,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.08),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.65 : 0.18),
                blurRadius: 48,
                offset: const Offset(0, 22),
              ),
              BoxShadow(
                color: accent.withValues(alpha: isDark ? 0.09 : 0.10),
                blurRadius: 60,
                spreadRadius: -10,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Crisp subtle top light stripe
                AnimatedBuilder(
                  animation: _shimmerCtrl,
                  builder: (_, __) => Container(
                    height: 3,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(-1.6 + 3.2 * _shimmerCtrl.value, 0),
                        end: Alignment(-0.6 + 3.2 * _shimmerCtrl.value, 0),
                        colors: [
                          accent.withValues(alpha: 0.15),
                          accent,
                          accent.withValues(alpha: 0.15),
                        ],
                      ),
                    ),
                  ),
                ),

                // Top minimal brand bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 14, 0),
                  child: Row(
                    children: [
                      const LocoLogo(size: 22),
                      const SizedBox(width: 8),
                      Text(
                        'LOCOSHARE UPDATE',
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 1.5,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.50),
                        ),
                      ),
                      const Spacer(),
                      if (_stage != _UpdateStage.downloading)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                    ],
                  ),
                ),

                // Main animated stage content
                Flexible(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.03),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: switch (_stage) {
                      _UpdateStage.available => _buildAvailable(context, accent, isDark),
                      _UpdateStage.downloading => _buildDownloading(context, accent, isDark),
                      _UpdateStage.permissionNeeded => _buildPermission(context, accent, isDark),
                      _UpdateStage.launched => _buildLaunched(context, accent, isDark),
                      _UpdateStage.error => _buildError(context, accent, isDark),
                    },
                  ),
                ),

                // Bottom quiet hairline + decisive full-width action footer
                Container(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.02)
                        : Colors.black.withValues(alpha: 0.018),
                    border: Border(
                      top: BorderSide(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.05),
                      ),
                    ),
                  ),
                  child: _buildActions(context, accent, onAccent, isDark),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAvailable(BuildContext context, Color accent, bool isDark) {
    final theme = Theme.of(context);
    final blocks = _parseMarkdownBlocks(widget.info.releaseNotes);
    return Padding(
      key: const ValueKey('stage_available'),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Oversized crisp version leap typography
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                widget.info.latestVersion,
                style: theme.textTheme.headlineLarge?.copyWith(
                  fontSize: 38,
                  letterSpacing: -1.1,
                  height: 1.05,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.18 : 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'NEW',
                  style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.1,
                    color: isDark ? accent : LocoColors.mainText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Upgrading from v${UpdateService.currentVersion}  •  ${Platform.isAndroid ? 'Android APK' : 'Windows x64 Installer'}',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 18),
          Container(
            height: 1,
            color: isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.black.withValues(alpha: 0.06),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black, Colors.black, Colors.transparent],
                stops: [0.0, 0.88, 1.0],
              ).createShader(bounds),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 18),
                child: blocks.isEmpty
                    ? Text(
                        'Performance refinements, bug fixes, and stability improvements.',
                        style: theme.textTheme.bodyMedium,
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
        ],
      ),
    );
  }

  Widget _buildDownloading(BuildContext context, Color accent, bool isDark) {
    final theme = Theme.of(context);
    final pct = (_progress * 100).round().clamp(0, 100);
    final hasTotal = _totalBytes > 0;
    final eta = _formatEta();
    final step = _verifying ? 2 : (hasTotal && _receivedBytes > 0 ? 1 : 0);

    return Padding(
      key: const ValueKey('stage_downloading'),
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Oversized tabular percent + right-aligned live telemetry
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _verifying ? '99%' : (hasTotal ? '$pct%' : '—'),
                style: theme.textTheme.displayMedium?.copyWith(
                  fontSize: 56,
                  height: 0.96,
                  letterSpacing: -2.0,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _speedBps > 0 ? '${formatBytes(_speedBps.round())}/s' : 'Connecting',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 15,
                      color: accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasTotal
                        ? '${formatBytes(_receivedBytes)} / ${formatBytes(_totalBytes)}'
                        : _sourceLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Sleek kinetic horizontal liquid rail
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: _verifying ? 0.99 : _progress),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (_, val, __) => AnimatedBuilder(
              animation: _shimmerCtrl,
              builder: (_, __) => SizedBox(
                height: 12,
                width: double.infinity,
                child: CustomPaint(
                  painter: _KineticBarPainter(
                    progress: hasTotal ? val : -1,
                    phase: _shimmerCtrl.value,
                    accent: accent,
                    trackColor: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.07),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Text(
                _verifying
                    ? 'Verifying package integrity...'
                    : (_statusMessage ?? 'Streaming from $_sourceLabel'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
                ),
              ),
              const Spacer(),
              if (eta.isNotEmpty && !_verifying)
                Text(
                  eta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 22),

          // Minimal 3-step live pipeline indicator
          Row(
            children: [
              _PipelineStep(label: 'Connect', done: step > 0, active: step == 0, accent: accent),
              _PipelineConnector(filled: step > 0, accent: accent, isDark: isDark),
              _PipelineStep(label: 'Download', done: step > 1, active: step == 1, accent: accent),
              _PipelineConnector(filled: step > 1, accent: accent, isDark: isDark),
              _PipelineStep(label: 'Verify', done: false, active: step == 2, accent: accent),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPermission(BuildContext context, Color accent, bool isDark) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('stage_permission'),
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _permGrantedAfterSettings ? 'Ready to install' : 'One quick step',
            style: theme.textTheme.headlineSmall?.copyWith(fontSize: 26, letterSpacing: -0.5),
          ),
          const SizedBox(height: 6),
          Text(
            _statusMessage ??
                'v${widget.info.latestVersion} is downloaded and verified on your phone.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 20),
          _ChecklistRow(
            index: '1',
            title: 'Allow Unknown Apps',
            subtitle: 'Let LocoShare open the Android installer',
            done: _permGrantedAfterSettings,
            accent: accent,
            isDark: isDark,
          ),
          const SizedBox(height: 10),
          _ChecklistRow(
            index: '2',
            title: 'Install v${widget.info.latestVersion}',
            subtitle: 'No re-download needed — starts instantly',
            done: false,
            accent: accent,
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildLaunched(BuildContext context, Color accent, bool isDark) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('stage_launched'),
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 72,
            height: 72,
            child: AnimatedBuilder(
              animation: _checkCtrl,
              builder: (_, __) => CustomPaint(
                painter: _TraceCheckPainter(
                  t: Curves.easeOutCubic.transform(_checkCtrl.value),
                  color: LocoColors.success,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            Platform.isAndroid ? 'Installer Opened' : 'Setup Launched',
            style: theme.textTheme.headlineSmall?.copyWith(fontSize: 24, letterSpacing: -0.4),
          ),
          const SizedBox(height: 6),
          Text(
            _statusMessage ?? 'Follow the prompt to finish updating.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context, Color accent, bool isDark) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('stage_error'),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: LocoColors.error.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.error_outline_rounded, color: LocoColors.error, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Update couldn\'t finish',
                  style: theme.textTheme.titleLarge?.copyWith(fontSize: 19),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _error ?? 'Something went wrong while updating.',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 13.5,
              height: 1.45,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.85),
            ),
          ),
          if (_errorDetails != null && _errorDetails!.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => setState(() => _showDetails = !_showDetails),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _showDetails ? 'Hide technical details' : 'Show technical details',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurface.withValues(alpha: 0.50),
                      ),
                    ),
                    Icon(
                      _showDetails ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.50),
                    ),
                  ],
                ),
              ),
            ),
            if (_showDetails)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.04)
                      : Colors.black.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _errorDetails!,
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context, Color accent, Color onAccent, bool isDark) {
    final hasApk = Platform.isAndroid && _downloadedPath != null;
    final hasExe = Platform.isWindows && _downloadedPath != null;

    Widget primaryBtn({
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
          icon: Icon(icon, size: 18),
          label: Text(label, style: const TextStyle(fontSize: 14.5)),
        ),
      );
    }

    Widget quietLink(String label, VoidCallback onPressed) {
      return SizedBox(
        width: double.infinity,
        height: 36,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62),
          ),
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: switch (_stage) {
        _UpdateStage.available => [
            primaryBtn(
              label: 'Download & Install v${widget.info.latestVersion}',
              icon: Icons.arrow_downward_rounded,
              onPressed: _startOrInstall,
            ),
            const SizedBox(height: 6),
            quietLink('Not now', () => Navigator.of(context).pop()),
          ],
        _UpdateStage.downloading => [
            quietLink('Cancel download', _cancelAndClose),
          ],
        _UpdateStage.permissionNeeded => [
            if (!_permGrantedAfterSettings) ...[
              primaryBtn(
                label: 'Open Settings — Allow Unknown Apps',
                icon: Icons.settings_rounded,
                onPressed: _openInstallPermissionSettings,
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _startOrInstall,
                  child: const Text('I enabled it — Install APK'),
                ),
              ),
            ] else
              primaryBtn(
                label: 'Install APK Now',
                icon: Icons.install_mobile_rounded,
                bg: LocoColors.success,
                fg: Colors.white,
                onPressed: _startOrInstall,
              ),
            const SizedBox(height: 4),
            quietLink('Later', () => Navigator.of(context).pop()),
          ],
        _UpdateStage.launched => [
            primaryBtn(
              label: 'Done',
              icon: Icons.check_rounded,
              bg: LocoColors.success,
              fg: Colors.white,
              onPressed: () => Navigator.of(context).pop(),
            ),
            if (hasApk || hasExe) ...[
              const SizedBox(height: 4),
              quietLink(
                hasApk ? 'Launch installer again' : 'Run setup again',
                _startOrInstall,
              ),
            ],
          ],
        _UpdateStage.error => [
            primaryBtn(
              label: hasApk
                  ? 'Install APK'
                  : (hasExe ? 'Launch Setup' : 'Retry Download'),
              icon: hasApk
                  ? Icons.install_mobile_rounded
                  : (hasExe ? Icons.admin_panel_settings_rounded : Icons.refresh_rounded),
              onPressed: _startOrInstall,
            ),
            const SizedBox(height: 6),
            quietLink('Close', () => Navigator.of(context).pop()),
          ],
      },
    );
  }

  Widget _buildMarkdownBlock(
    BuildContext context,
    _MdBlock block,
    Color accent,
    bool isDark,
  ) {
    final onSurf = Theme.of(context).colorScheme.onSurface;
    final baseStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          fontSize: 13,
          height: 1.55,
          color: onSurf.withValues(alpha: 0.78),
        );
    switch (block.kind) {
      case _MdKind.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 7),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 13,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                block.text,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: 13,
                      color: onSurf,
                    ),
              ),
            ],
          ),
        );
      case _MdKind.bullet:
        return Padding(
          padding: const EdgeInsets.only(bottom: 7, left: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 4.5,
                height: 4.5,
                margin: const EdgeInsets.only(top: 8, right: 10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.85),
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
          padding: const EdgeInsets.only(bottom: 7),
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
      if (line.startsWith('# ')) continue;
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
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              m.group(2)!,
              style: TextStyle(
                fontSize: 11,
                fontFamily: 'monospace',
                color: isDark ? Colors.white.withValues(alpha: 0.88) : LocoColors.mainText,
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

class _PipelineStep extends StatelessWidget {
  final String label;
  final bool done;
  final bool active;
  final Color accent;
  const _PipelineStep({
    required this.label,
    required this.done,
    required this.active,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final onSurf = Theme.of(context).colorScheme.onSurface;
    final color = done ? LocoColors.success : (active ? accent : onSurf.withValues(alpha: 0.25));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: (done || active) ? color : Colors.transparent,
            border: Border.all(color: color, width: 1.8),
            boxShadow: active
                ? [BoxShadow(color: accent.withValues(alpha: 0.55), blurRadius: 8)]
                : null,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: (done || active) ? onSurf.withValues(alpha: 0.88) : onSurf.withValues(alpha: 0.42),
          ),
        ),
      ],
    );
  }
}

class _PipelineConnector extends StatelessWidget {
  final bool filled;
  final Color accent;
  final bool isDark;
  const _PipelineConnector({
    required this.filled,
    required this.accent,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        height: 1.5,
        margin: const EdgeInsets.symmetric(horizontal: 10),
        color: filled
            ? LocoColors.success
            : (isDark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.10)),
      ),
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  final String index;
  final String title;
  final String subtitle;
  final bool done;
  final Color accent;
  final bool isDark;
  const _ChecklistRow({
    required this.index,
    required this.title,
    required this.subtitle,
    required this.done,
    required this.accent,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final c = done ? LocoColors.success : accent;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.035)
            : Colors.black.withValues(alpha: 0.025),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: done
              ? LocoColors.success.withValues(alpha: 0.45)
              : (isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: c.withValues(alpha: 0.16),
            ),
            child: Center(
              child: done
                  ? const Icon(Icons.check_rounded, size: 17, color: LocoColors.success)
                  : Text(index, style: TextStyle(fontSize: 13, color: c)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 13.5)),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KineticBarPainter extends CustomPainter {
  final double progress;
  final double phase;
  final Color accent;
  final Color trackColor;
  const _KineticBarPainter({
    required this.progress,
    required this.phase,
    required this.accent,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    final trackRect = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(trackRect, Paint()..color = trackColor);
    canvas.save();
    canvas.clipRRect(trackRect);

    if (progress < 0) {
      final barW = size.width * 0.34;
      final startX = -barW + (size.width + barW) * phase;
      final rect = Rect.fromLTWH(startX, 0, barW, size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, radius),
        Paint()
          ..shader = LinearGradient(
            colors: [accent.withValues(alpha: 0.2), accent, accent.withValues(alpha: 0.2)],
          ).createShader(rect),
      );
    } else if (progress > 0.002) {
      final fillW = (size.width * progress).clamp(size.height, size.width);
      final fillRect = Rect.fromLTWH(0, 0, fillW, size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(fillRect, radius),
        Paint()..color = accent,
      );
      // Crisp travelling specular sheen across filled rail
      final sheenX = -80 + (fillW + 160) * phase;
      final sheenRect = Rect.fromLTWH(sheenX, 0, 80, size.height);
      canvas.drawRect(
        sheenRect,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.white.withValues(alpha: 0.0),
              Colors.white.withValues(alpha: 0.42),
              Colors.white.withValues(alpha: 0.0),
            ],
          ).createShader(sheenRect),
      );
      // Leading edge glow bead
      if (fillW < size.width - 2) {
        canvas.drawCircle(
          Offset(fillW - size.height * 0.4, size.height / 2),
          size.height * 0.6,
          Paint()..color = Colors.white.withValues(alpha: 0.35),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KineticBarPainter old) =>
      old.progress != progress || old.phase != phase || old.accent != accent;
}

class _TraceCheckPainter extends CustomPainter {
  final double t;
  final Color color;
  const _TraceCheckPainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;
    final circleT = (t / 0.6).clamp(0.0, 1.0);
    final checkT = ((t - 0.42) / 0.58).clamp(0.0, 1.0);

    canvas.drawCircle(
      c,
      r,
      Paint()..color = color.withValues(alpha: 0.12 * circleT),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      circleT * math.pi * 2,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );

    if (checkT > 0) {
      final path = Path()
        ..moveTo(c.dx - r * 0.38, c.dy + r * 0.02)
        ..lineTo(c.dx - r * 0.10, c.dy + r * 0.30)
        ..lineTo(c.dx + r * 0.40, c.dy - r * 0.24);
      final metrics = path.computeMetrics().first;
      final sub = metrics.extractPath(0, metrics.length * checkT);
      canvas.drawPath(
        sub,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TraceCheckPainter old) =>
      old.t != t || old.color != color;
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}
