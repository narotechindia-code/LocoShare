import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

class AudioDeviceInfo {
  final int index;
  final String name;
  const AudioDeviceInfo({required this.index, required this.name});
}

class BtPhoneInfo {
  final String name;
  final String address;
  final bool connected;
  final bool authenticated;
  const BtPhoneInfo({
    required this.name,
    required this.address,
    required this.connected,
    required this.authenticated,
  });
}

class Win32NativeService {
  static int getClipboardSequenceNumber() {
    if (!Platform.isWindows) return 0;
    return GetClipboardSequenceNumber();
  }

  /// Reads Unicode text directly from the Windows clipboard even when unfocused.
  static String? readClipboardText() {
    if (!Platform.isWindows) return null;
    if (OpenClipboard(0) == 0) return null;
    try {
      final handle = GetClipboardData(CF_UNICODETEXT);
      if (handle == 0) return null;
      final memPtr = Pointer<Void>.fromAddress(handle);
      final ptr = GlobalLock(memPtr);
      if (ptr == nullptr) return null;
      try {
        return ptr.cast<Utf16>().toDartString();
      } finally {
        GlobalUnlock(memPtr);
      }
    } catch (_) {
      return null;
    } finally {
      CloseClipboard();
    }
  }

  static String getWindowsControlPortFilePath() {
    final localAppData = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return p.join(localAppData, 'LocoShare', 'control.port');
  }

  static String _encodePowerShell(String script) {
    final utf16Le = <int>[];
    for (final unit in script.codeUnits) {
      utf16Le.add(unit & 0xFF);
      utf16Le.add((unit >> 8) & 0xFF);
    }
    return base64Encode(utf16Le);
  }

  /// Registers `locoshare://` URI protocol in HKCU so Windows Toast buttons
  /// can trigger call Answer/Decline on the running LocoShare instance.
  static Future<void> registerCallProtocol() async {
    if (!Platform.isWindows) return;
    final exePath = Platform.resolvedExecutable.replaceAll("'", "''");
    final psScript = '''
\$base = "HKCU:\\Software\\Classes\\locoshare"
New-Item -Path \$base -Force | Out-Null
Set-ItemProperty -Path \$base -Name '(Default)' -Value 'URL:LocoShare Protocol' -Force | Out-Null
New-ItemProperty -Path \$base -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
\$cmdKey = "\$base\\shell\\open\\command"
New-Item -Path \$cmdKey -Force | Out-Null
Set-ItemProperty -Path \$cmdKey -Name '(Default)' -Value '"$exePath" "%1"' -Force | Out-Null
''';
    try {
      await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-EncodedCommand', _encodePowerShell(psScript)],
      );
    } catch (_) {}
  }

  static const MethodChannel _win32Channel = MethodChannel('com.narotech.locoshare/win32');

  static void Function(String action, String peerId, String extra, String notifKey)?
      _popupActionHandler;
  static void Function(Map<String, dynamic> event)? _btHfpEventHandler;
  static void Function(Map<String, dynamic> input)? _mirrorInputHandler;
  static void Function()? _mirrorClosedHandler;
  static bool _win32HandlerWired = false;

  static void _ensureWin32Handler() {
    if (!Platform.isWindows || _win32HandlerWired) return;
    _win32HandlerWired = true;
    _win32Channel.setMethodCallHandler((call) async {
      if (call.method == 'onDesktopPopupAction' && call.arguments is Map) {
        final m = call.arguments as Map;
        final action = (m['action'] as String?) ?? '';
        final peerId = (m['peerId'] as String?) ?? '';
        final extra = (m['extra'] as String?) ?? '';
        final notifKey = (m['notifKey'] as String?) ?? '';
        if (action.isNotEmpty) {
          _popupActionHandler?.call(action, peerId, extra, notifKey);
        }
      } else if (call.method == 'onBtHfpEvent' && call.arguments is Map) {
        _btHfpEventHandler?.call(Map<String, dynamic>.from(call.arguments as Map));
      } else if (call.method == 'onMirrorWindowInput' && call.arguments is Map) {
        _mirrorInputHandler?.call(Map<String, dynamic>.from(call.arguments as Map));
      } else if (call.method == 'onMirrorWindowClosed') {
        _mirrorClosedHandler?.call();
      }
    });
  }

  static void setMirrorWindowCallbacks({
    required void Function(Map<String, dynamic> input) onInput,
    required void Function() onClosed,
  }) {
    if (!Platform.isWindows) return;
    _mirrorInputHandler = onInput;
    _mirrorClosedHandler = onClosed;
    _ensureWin32Handler();
  }

  static Future<bool> openMirrorWindow({
    required String title,
    required bool isAndroid,
    required bool isDark,
    required int accentRgb,
    int? bgRgb,
    int? cardRgb,
    int? borderRgb,
    int? textRgb,
    int? subTextRgb,
  }) async {
    if (!Platform.isWindows) return false;
    _ensureWin32Handler();
    try {
      return await _win32Channel.invokeMethod<bool>('openMirrorWindow', {
            'title': title,
            'isAndroid': isAndroid,
            'isDark': isDark,
            'accentRgb': accentRgb & 0xFFFFFF,
            if (bgRgb != null) 'bgRgb': bgRgb & 0xFFFFFF,
            if (cardRgb != null) 'cardRgb': cardRgb & 0xFFFFFF,
            if (borderRgb != null) 'borderRgb': borderRgb & 0xFFFFFF,
            if (textRgb != null) 'textRgb': textRgb & 0xFFFFFF,
            if (subTextRgb != null) 'subTextRgb': subTextRgb & 0xFFFFFF,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updateMirrorFrame(Uint8List jpegBytes) async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('updateMirrorFrame', jpegBytes);
    } catch (_) {}
  }

  static Future<void> setMirrorLocked(bool locked) async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('setMirrorLocked', locked);
    } catch (_) {}
  }

  /// Launches an installer executable with UAC elevation (`ShellExecute` `"runas"`).
  /// Dart's `Process.start()` uses `CreateProcessW`, which fails with
  /// `ERROR_ELEVATION_REQUIRED (740)` on `RequestExecutionLevel admin` installers.
  static ({bool ok, String error}) launchElevatedInstaller(String exePath) {
    if (!Platform.isWindows) {
      return (ok: false, error: 'Unsupported platform');
    }
    final verb = 'runas'.toNativeUtf16();
    final file = exePath.toNativeUtf16();
    final dir = p.dirname(exePath).toNativeUtf16();
    try {
      final hInst = ShellExecute(0, verb, file, nullptr, dir, SW_SHOWNORMAL);
      if (hInst > 32) {
        return (ok: true, error: '');
      }
      if (hInst == 5) {
        return (
          ok: false,
          error: 'Administrator permission was cancelled. Click Launch Setup to try again.',
        );
      }
      return (ok: false, error: 'Could not launch elevated installer (code $hInst).');
    } catch (e) {
      return (ok: false, error: e.toString());
    } finally {
      calloc.free(verb);
      calloc.free(file);
      calloc.free(dir);
    }
  }

  static Future<void> hideCallPopup(String peerId) async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('hideCallPopup', peerId);
    } catch (_) {}
  }

  static Future<Uint8List?> getFileThumbnail(String path, {int size = 256}) async {
    if (!Platform.isWindows || path.isEmpty) return null;
    try {
      final bytes = await _win32Channel.invokeMethod<Uint8List>('getFileThumbnail', {
        'path': path,
        'size': size,
      });
      if (bytes != null && bytes.isNotEmpty) return bytes;
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> hideDesktopPopup() async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('hideDesktopPopup');
    } catch (_) {}
  }

  static Future<void> closeMirrorWindow() async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('closeMirrorWindow');
    } catch (_) {}
  }

  static void setDesktopPopupActionHandler(
    void Function(String action, String peerId, String extra, String notifKey) handler,
  ) {
    if (!Platform.isWindows) return;
    _popupActionHandler = handler;
    _ensureWin32Handler();
  }

  static void setBtHfpEventHandler(void Function(Map<String, dynamic> event) handler) {
    if (!Platform.isWindows) return;
    _btHfpEventHandler = handler;
    _ensureWin32Handler();
  }

  static Future<List<BtPhoneInfo>> listBtPhones() async {
    if (!Platform.isWindows) return const [];
    try {
      final raw = await _win32Channel.invokeMethod<List<dynamic>>('listBtPhones');
      if (raw == null) return const [];
      return raw.whereType<Map>().map((m) {
        return BtPhoneInfo(
          name: (m['name'] as String?) ?? 'Bluetooth Phone',
          address: (m['address'] as String?) ?? '',
          connected: m['connected'] == true,
          authenticated: m['authenticated'] == true,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<({bool ok, String mode, String status, bool rfcommConnected})> connectBtHfp(
    String address,
  ) async {
    if (!Platform.isWindows) {
      return (ok: false, mode: '', status: 'Windows only', rfcommConnected: false);
    }
    try {
      final raw = await _win32Channel.invokeMethod<Map<dynamic, dynamic>>(
        'connectBtHfp',
        {'address': address},
      );
      return (
        ok: raw?['ok'] == true,
        mode: (raw?['mode'] as String?) ?? '',
        status: (raw?['status'] as String?) ?? '',
        rfcommConnected: raw?['rfcommConnected'] == true,
      );
    } catch (e) {
      return (ok: false, mode: '', status: e.toString(), rfcommConnected: false);
    }
  }

  static Future<void> disconnectBtHfp() async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('disconnectBtHfp');
    } catch (_) {}
  }

  static Future<bool> btHfpDial(String number) async {
    if (!Platform.isWindows) return false;
    try {
      return await _win32Channel.invokeMethod<bool>('btHfpDial', number) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> btHfpAnswer() async {
    if (!Platform.isWindows) return false;
    try {
      return await _win32Channel.invokeMethod<bool>('btHfpAnswer') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> btHfpHangup() async {
    if (!Platform.isWindows) return false;
    try {
      return await _win32Channel.invokeMethod<bool>('btHfpHangup') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<({bool ok, String status})> startBtAudioBridge(String phoneNameHint) async {
    if (!Platform.isWindows) return (ok: false, status: 'Windows only');
    try {
      final raw = await _win32Channel.invokeMethod<Map<dynamic, dynamic>>(
        'startBtAudioBridge',
        phoneNameHint,
      );
      return (ok: raw?['ok'] == true, status: (raw?['status'] as String?) ?? '');
    } catch (e) {
      return (ok: false, status: e.toString());
    }
  }

  static Future<void> stopBtAudioBridge() async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('stopBtAudioBridge');
    } catch (_) {}
  }

  static Future<void> setBtAudioMuted(bool muted) async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('setBtAudioMuted', muted);
    } catch (_) {}
  }

  /// Starts a real native Windows OLE CF_HDROP drag-out so users can drag
  /// files directly from LocoShare onto Desktop, File Explorer, or other apps.
  static Future<bool> startFileDragOut(List<String> localPaths) async {
    if (!Platform.isWindows || localPaths.isEmpty) return false;
    try {
      return await _win32Channel.invokeMethod<bool>('startFileDragOut', localPaths) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updateDesktopPopupFeedback({
    required bool ok,
    required String message,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _win32Channel.invokeMethod('updateDesktopPopupFeedback', {
        'ok': ok,
        'message': message,
      });
    } catch (_) {}
  }

  /// Displays a dedicated frameless, always-on-top Win32 floating desktop popup
  /// outside the main window (Crabbiq-style, Cal Sans font, zero PowerShell,
  /// zero blinking windows, works even when Windows WpnUserService is disabled).
  static Future<bool> showDesktopPopup({
    required String title,
    required String body,
    String kind = 'device',
    String? callPeerId,
    String appName = '',
    String otpCode = '',
    bool canReply = false,
    String notifKey = '',
    Uint8List? thumbnailBytes,
    Uint8List? appIconBytes,
    int accentRgb = 0xFFD54F,
    bool isDark = true,
  }) async {
    if (!Platform.isWindows) return false;
    try {
      Uint8List? thumbBgra;
      int thumbW = 0;
      int thumbH = 0;
      if (thumbnailBytes != null && thumbnailBytes.isNotEmpty) {
        final decoded = img.decodeImage(thumbnailBytes);
        if (decoded != null) {
          const maxW = 340;
          const maxH = 160;
          final scaleW = maxW / decoded.width;
          final scaleH = maxH / decoded.height;
          final scale = (scaleW < scaleH ? scaleW : scaleH).clamp(0.05, 1.0);
          final rw = (decoded.width * scale).round().clamp(16, maxW);
          final rh = (decoded.height * scale).round().clamp(16, maxH);
          final resized = img.copyResize(decoded, width: rw, height: rh);
          thumbW = resized.width;
          thumbH = resized.height;
          final buf = Uint8List(thumbW * thumbH * 4);
          var off = 0;
          for (var y = 0; y < thumbH; y++) {
            for (var x = 0; x < thumbW; x++) {
              final px = resized.getPixel(x, y);
              buf[off++] = px.b.toInt();
              buf[off++] = px.g.toInt();
              buf[off++] = px.r.toInt();
              buf[off++] = 255;
            }
          }
          thumbBgra = buf;
        }
      }

      // Premultiplied 32-bit BGRA app icon for GDI AlphaBlend
      Uint8List? iconBgra;
      int iconW = 0;
      int iconH = 0;
      if (appIconBytes != null && appIconBytes.isNotEmpty) {
        final decodedIcon = img.decodeImage(appIconBytes);
        if (decodedIcon != null) {
          final resizedIcon = img.copyResize(
            decodedIcon,
            width: 32,
            height: 32,
            interpolation: img.Interpolation.average,
          );
          iconW = resizedIcon.width;
          iconH = resizedIcon.height;
          final buf = Uint8List(iconW * iconH * 4);
          var off = 0;
          for (var y = 0; y < iconH; y++) {
            for (var x = 0; x < iconW; x++) {
              final px = resizedIcon.getPixel(x, y);
              final a = px.a.toInt().clamp(0, 255);
              buf[off++] = ((px.b.toInt() * a) ~/ 255);
              buf[off++] = ((px.g.toInt() * a) ~/ 255);
              buf[off++] = ((px.r.toInt() * a) ~/ 255);
              buf[off++] = a;
            }
          }
          iconBgra = buf;
        }
      }

      final ok = await _win32Channel.invokeMethod<bool>('showDesktopPopup', {
        'title': title,
        'body': body,
        'kind': kind,
        'peerId': callPeerId ?? '',
        'appName': appName,
        'otpCode': otpCode,
        'canReply': canReply,
        'notifKey': notifKey,
        'thumbBgra': thumbBgra ?? Uint8List(0),
        'thumbW': thumbW,
        'thumbH': thumbH,
        'iconBgra': iconBgra ?? Uint8List(0),
        'iconW': iconW,
        'iconH': iconH,
        'accentRgb': accentRgb & 0xFFFFFF,
        'isDark': isDark,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Copies an encoded image (JPEG/PNG) into the Windows clipboard as CF_DIB.
  static bool copyImageToClipboard(Uint8List imageBytes) {
    if (!Platform.isWindows || imageBytes.isEmpty) return false;
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return false;
    final w = decoded.width;
    final h = decoded.height;
    final rowStride = ((w * 3 + 3) ~/ 4) * 4;
    final pixelSize = rowStride * h;
    final headerSize = sizeOf<BITMAPINFOHEADER>();
    final totalSize = headerSize + pixelSize;

    final hMem = GlobalAlloc(GMEM_MOVEABLE, totalSize);
    if (hMem == nullptr) return false;
    final ptr = GlobalLock(hMem);
    if (ptr == nullptr) {
      GlobalFree(hMem);
      return false;
    }
    try {
      final hdr = ptr.cast<BITMAPINFOHEADER>();
      hdr.ref
        ..biSize = headerSize
        ..biWidth = w
        ..biHeight = h
        ..biPlanes = 1
        ..biBitCount = 24
        ..biCompression = BI_RGB
        ..biSizeImage = pixelSize;

      final dst = ptr.cast<Uint8>().asTypedList(totalSize);
      // CF_DIB is bottom-up BGR
      for (var y = 0; y < h; y++) {
        final srcY = h - 1 - y;
        var rowOff = headerSize + y * rowStride;
        for (var x = 0; x < w; x++) {
          final px = decoded.getPixel(x, srcY);
          dst[rowOff++] = px.b.toInt();
          dst[rowOff++] = px.g.toInt();
          dst[rowOff++] = px.r.toInt();
        }
      }
    } finally {
      GlobalUnlock(hMem);
    }

    if (OpenClipboard(0) == 0) {
      GlobalFree(hMem);
      return false;
    }
    try {
      EmptyClipboard();
      SetClipboardData(CF_DIB, hMem.address);
      return true;
    } catch (_) {
      GlobalFree(hMem);
      return false;
    } finally {
      CloseClipboard();
    }
  }

  /// Checks real Windows OS permission & system capability states natively in C++
  /// (zero PowerShell, zero console flash).
  static Future<Map<String, bool>> checkWindowsPermissions() async {
    if (!Platform.isWindows) return {};
    try {
      final raw = await _win32Channel.invokeMethod<Map<dynamic, dynamic>>('checkWindowsPermissions');
      if (raw != null) {
        return raw.map((k, v) => MapEntry(k.toString(), v == true));
      }
    } catch (_) {}
    return {'microphone': true, 'notifications': true, 'firewall': false, 'startup': false};
  }

  static Future<void> openWindowsSettingsUri(String uri) async {
    if (!Platform.isWindows) return;
    try {
      await Process.start('explorer.exe', [uri], mode: ProcessStartMode.detached);
    } catch (_) {}
  }

  /// Copies one or more local file paths to the Windows clipboard as CF_HDROP
  /// so the user can press Ctrl+V directly in File Explorer or any app.
  static bool copyFilesToClipboard(List<String> filePaths) {
    if (!Platform.isWindows || filePaths.isEmpty) return false;
    final joined = filePaths.map((e) => e.replaceAll('/', '\\')).join('\u0000') + '\u0000\u0000';
    final pathUnits = joined.codeUnits;
    const dropFilesSize = 20; // sizeof(DROPFILES)
    final totalBytes = dropFilesSize + pathUnits.length * 2;
    final hMem = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, totalBytes);
    if (hMem == nullptr) return false;
    final ptr = GlobalLock(hMem);
    if (ptr == nullptr) {
      GlobalFree(hMem);
      return false;
    }
    try {
      final bd = ptr.cast<Uint8>().asTypedList(totalBytes).buffer.asByteData();
      bd.setUint32(0, dropFilesSize, Endian.little); // pFiles offset
      bd.setUint32(16, 1, Endian.little); // fWide = TRUE
      final utf16Dst = ptr.cast<Uint8>().asTypedList(totalBytes);
      for (var i = 0; i < pathUnits.length; i++) {
        final unit = pathUnits[i];
        utf16Dst[dropFilesSize + i * 2] = unit & 0xFF;
        utf16Dst[dropFilesSize + i * 2 + 1] = (unit >> 8) & 0xFF;
      }
    } finally {
      GlobalUnlock(hMem);
    }

    if (OpenClipboard(0) == 0) {
      GlobalFree(hMem);
      return false;
    }
    try {
      EmptyClipboard();
      SetClipboardData(CF_HDROP, hMem.address);
      return true;
    } catch (_) {
      GlobalFree(hMem);
      return false;
    } finally {
      CloseClipboard();
    }
  }

  /// Shows an immediate native Win32 floating desktop notification outside the app
  /// matching the user's current theme and accent color.
  static Future<void> enableWindowsToastNotifications({
    int accentRgb = 0xFFD54F,
    bool isDark = false,
  }) async {
    if (!Platform.isWindows) return;
    await showDesktopPopup(
      title: 'Desktop Notifications Ready',
      body: 'Phone notifications, OTPs & screenshots will appear here.',
      appName: 'LocoShare',
      kind: 'device',
      accentRgb: accentRgb,
      isDark: isDark,
    );
  }

  /// Requests Windows UAC elevation to add a real Windows Defender Firewall inbound allow rule.
  static Future<bool> requestWindowsFirewallRule() async {
    if (!Platform.isWindows) return false;
    final exePath = Platform.resolvedExecutable.replaceAll('"', '');
    final psScript = '''
\$arg = 'advfirewall firewall add rule name="LocoShare" dir=in action=allow program="$exePath" enable=yes profile=any'
Start-Process -FilePath 'netsh.exe' -ArgumentList \$arg -Verb RunAs -Wait -WindowStyle Hidden
''';
    try {
      final res = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-EncodedCommand', _encodePowerShell(psScript)],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Displays a floating native Win32 desktop notification outside the app
  /// (replaces PowerShell Toast so zero console windows blink and works reliably).
  static Future<bool> showWindowsToast({
    required String title,
    required String body,
    bool isCall = false,
    String? callPeerId,
    int accentRgb = 0xFFD54F,
    bool isDark = true,
  }) async {
    return showDesktopPopup(
      title: title,
      body: body,
      kind: isCall ? 'call' : 'device',
      callPeerId: callPeerId,
      accentRgb: accentRgb,
      isDark: isDark,
    );
  }

  /// Enumerates real Windows Microphone (waveIn) devices.
  static List<AudioDeviceInfo> listMicrophones() {
    if (!Platform.isWindows) return [];
    final count = waveInGetNumDevs();
    final list = <AudioDeviceInfo>[];
    final caps = calloc<WAVEINCAPS>();
    try {
      for (var i = 0; i < count; i++) {
        final res = waveInGetDevCaps(i, caps, sizeOf<WAVEINCAPS>());
        if (res == MMSYSERR_NOERROR) {
          final name = caps.ref.szPname;
          list.add(AudioDeviceInfo(index: i, name: name.isNotEmpty ? name : 'Microphone $i'));
        }
      }
    } finally {
      free(caps);
    }
    return list;
  }

  /// Enumerates real Windows Speaker (waveOut) devices.
  static List<AudioDeviceInfo> listSpeakers() {
    if (!Platform.isWindows) return [];
    final count = waveOutGetNumDevs();
    final list = <AudioDeviceInfo>[];
    final caps = calloc<WAVEOUTCAPS>();
    try {
      for (var i = 0; i < count; i++) {
        final res = waveOutGetDevCaps(i, caps, sizeOf<WAVEOUTCAPS>());
        if (res == MMSYSERR_NOERROR) {
          final name = caps.ref.szPname;
          list.add(AudioDeviceInfo(index: i, name: name.isNotEmpty ? name : 'Speaker $i'));
        }
      }
    } finally {
      free(caps);
    }
    return list;
  }

  /// Captures the primary Windows desktop screen and encodes a compact JPEG
  /// frame off the UI isolate for low-latency screen mirroring.
  static Future<Uint8List?> captureScreenJpeg({int maxWidth = 1024, int quality = 55}) async {
    if (!Platform.isWindows) return null;
    final screenW = GetSystemMetrics(SM_CXSCREEN);
    final screenH = GetSystemMetrics(SM_CYSCREEN);
    if (screenW <= 0 || screenH <= 0) return null;

    final hdcScreen = GetDC(NULL);
    final hdcMem = CreateCompatibleDC(hdcScreen);
    final hBitmap = CreateCompatibleBitmap(hdcScreen, screenW, screenH);
    final hOld = SelectObject(hdcMem, hBitmap);

    BitBlt(hdcMem, 0, 0, screenW, screenH, hdcScreen, 0, 0, SRCCOPY);

    final bmi = calloc<BITMAPINFO>();
    bmi.ref.bmiHeader.biSize = sizeOf<BITMAPINFOHEADER>();
    bmi.ref.bmiHeader.biWidth = screenW;
    bmi.ref.bmiHeader.biHeight = -screenH; // top-down
    bmi.ref.bmiHeader.biPlanes = 1;
    bmi.ref.bmiHeader.biBitCount = 32;
    bmi.ref.bmiHeader.biCompression = BI_RGB;

    final byteCount = screenW * screenH * 4;
    final buffer = calloc<Uint8>(byteCount);
    Uint8List? bgraCopy;
    try {
      final lines = GetDIBits(hdcMem, hBitmap, 0, screenH, buffer, bmi, DIB_RGB_COLORS);
      if (lines > 0) {
        bgraCopy = Uint8List.fromList(buffer.asTypedList(byteCount));
      }
    } finally {
      free(buffer);
      free(bmi);
      SelectObject(hdcMem, hOld);
      DeleteObject(hBitmap);
      DeleteDC(hdcMem);
      ReleaseDC(NULL, hdcScreen);
    }

    if (bgraCopy == null) return null;
    final raw = bgraCopy;
    return Isolate.run(() {
      var decoded = img.Image.fromBytes(
        width: screenW,
        height: screenH,
        bytes: raw.buffer,
        numChannels: 4,
        order: img.ChannelOrder.bgra,
      );
      if (screenW > maxWidth) {
        decoded = img.copyResize(decoded, width: maxWidth);
      }
      return Uint8List.fromList(img.encodeJpg(decoded, quality: quality));
    });
  }

  /// Injects normalized (0..1) remote mouse input into Windows.
  static void injectRemoteMouse({
    required double normX,
    required double normY,
    required String action, // move, down, up, rightClick, scrollUp, scrollDown
  }) {
    if (!Platform.isWindows) return;
    final screenW = GetSystemMetrics(SM_CXSCREEN);
    final screenH = GetSystemMetrics(SM_CYSCREEN);
    if (screenW <= 0 || screenH <= 0) return;

    final absX = (normX.clamp(0.0, 1.0) * 65535).round();
    final absY = (normY.clamp(0.0, 1.0) * 65535).round();

    final input = calloc<INPUT>();
    try {
      input.ref.type = INPUT_MOUSE;
      input.ref.mi.dx = absX;
      input.ref.mi.dy = absY;
      input.ref.mi.dwFlags = MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_MOVE;
      if (action == 'down') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_LEFTDOWN;
      } else if (action == 'up') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_LEFTUP;
      } else if (action == 'tap') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_LEFTDOWN;
        SendInput(1, input, sizeOf<INPUT>());
        input.ref.mi.dwFlags = MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_MOVE | MOUSEEVENTF_LEFTUP;
      } else if (action == 'rightClick') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_RIGHTDOWN;
        SendInput(1, input, sizeOf<INPUT>());
        input.ref.mi.dwFlags = MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_MOVE | MOUSEEVENTF_RIGHTUP;
      } else if (action == 'scrollUp') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_WHEEL;
        input.ref.mi.mouseData = 120;
      } else if (action == 'scrollDown') {
        input.ref.mi.dwFlags |= MOUSEEVENTF_WHEEL;
        input.ref.mi.mouseData = -120;
      }
      SendInput(1, input, sizeOf<INPUT>());
    } finally {
      free(input);
    }
  }

  /// Injects a virtual key press (or text character) into Windows.
  static void injectRemoteKey({int? virtualKey, String? character}) {
    if (!Platform.isWindows) return;
    final input = calloc<INPUT>();
    try {
      input.ref.type = INPUT_KEYBOARD;
      if (character != null && character.isNotEmpty) {
        final codeUnit = character.codeUnitAt(0);
        input.ref.ki.wScan = codeUnit;
        input.ref.ki.dwFlags = KEYEVENTF_UNICODE;
        SendInput(1, input, sizeOf<INPUT>());
        input.ref.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
        SendInput(1, input, sizeOf<INPUT>());
      } else if (virtualKey != null) {
        input.ref.ki.wVk = virtualKey;
        input.ref.ki.dwFlags = 0;
        SendInput(1, input, sizeOf<INPUT>());
        input.ref.ki.dwFlags = KEYEVENTF_KEYUP;
        SendInput(1, input, sizeOf<INPUT>());
      }
    } finally {
      free(input);
    }
  }
}
