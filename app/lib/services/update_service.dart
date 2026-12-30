import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/update_dialog.dart';

class ReleaseUpdateInfo {
  final String latestVersion;
  final String tagName;
  final String releaseNotes;
  final String downloadUrl;
  final String assetName;
  final String htmlUrl;

  const ReleaseUpdateInfo({
    required this.latestVersion,
    required this.tagName,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.assetName,
    required this.htmlUrl,
  });
}

class UpdateService {
  static const String currentVersion = '26.12.30E';
  static const String _latestApiUrl =
      'https://api.github.com/repos/narotechindia-code/LocoShare/releases/latest';

  static bool isNewerVersion(String latest, String current) {
    final lParts = latest
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[.+\-]'))
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final cParts = current
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[.+\-]'))
        .map((e) => int.tryParse(e) ?? 0)
        .toList();
    final maxLen = lParts.length > cParts.length ? lParts.length : cParts.length;
    for (var i = 0; i < maxLen; i++) {
      final l = i < lParts.length ? lParts[i] : 0;
      final c = i < cParts.length ? cParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  /// Queries GitHub Releases latest endpoint (matching ATONIX updater pattern).
  static Future<ReleaseUpdateInfo?> checkForUpdate() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(_latestApiUrl));
      req.headers.set('User-Agent', 'LocoShare-Updater/1.0');
      req.headers.set('Accept', 'application/vnd.github+json');
      final resp = await req.close();
      if (resp.statusCode != 200) return null;
      final body = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final tag = (json['tag_name'] ?? currentVersion).toString();
      final latest = tag.replaceFirst(RegExp(r'^[vV]'), '');
      final notes = (json['body'] ?? '').toString();
      final htmlUrl = (json['html_url'] ?? '').toString();

      String dlUrl = '';
      String assetName = '';
      final assets = (json['assets'] as List?) ?? [];
      for (final a in assets) {
        if (a is! Map) continue;
        final name = (a['name'] ?? '').toString();
        final url = (a['browser_download_url'] ?? '').toString();
        if (Platform.isWindows && name.toLowerCase().contains('setup') && name.endsWith('.exe')) {
          dlUrl = url;
          assetName = name;
          break;
        }
        if (Platform.isAndroid && name.endsWith('.apk')) {
          dlUrl = url;
          assetName = name;
          break;
        }
      }

      if (!isNewerVersion(latest, currentVersion)) return null;
      if (dlUrl.isEmpty) return null;
      return ReleaseUpdateInfo(
        latestVersion: latest,
        tagName: tag,
        releaseNotes: notes,
        downloadUrl: dlUrl,
        assetName: assetName,
        htmlUrl: htmlUrl,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> checkAndPrompt(
    BuildContext context, {
    required bool silent,
  }) async {
    final info = await checkForUpdate();
    if (!context.mounted) return;
    if (info == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You are on the latest version (v$currentVersion).'),
            backgroundColor: LocoColors.success,
          ),
        );
      }
      return;
    }

    await showLocoBlurDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => UpdateExperienceDialog(info: info),
    );
  }
}
