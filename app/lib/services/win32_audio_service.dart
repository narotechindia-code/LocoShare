import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Polled WinMM 16kHz 16-bit mono PCM audio engine for Windows.
/// Uses WHDR_DONE flag polling on a 15ms Dart timer so no background-thread
/// Win32 callbacks ever touch the Dart isolate directly.
class Win32AudioService {
  static const int sampleRate = 16000;
  static const int channels = 1;
  static const int bitsPerSample = 16;
  static const int frameBytes = 640; // 20ms @ 16kHz 16-bit mono
  static const int _numBuffers = 6;
  static const int _waveMapper = 0xFFFFFFFF;
  static const int _whdrDone = 0x00000001;

  Pointer<IntPtr>? _hWaveIn;
  Pointer<IntPtr>? _hWaveOut;
  final List<Pointer<WAVEHDR>> _inHeaders = [];
  final List<Pointer<Uint8>> _inBuffers = [];
  final List<({Pointer<WAVEHDR> hdr, Pointer<Uint8> buf})> _outPending = [];
  Timer? _pollTimer;
  bool _running = false;
  bool isMuted = false;

  void Function(Uint8List pcmChunk)? onMicData;

  bool get isRunning => _running;

  Future<void> start({int micIndex = 0, int speakerIndex = 0}) async {
    if (!Platform.isWindows || _running) return;

    final wfx = calloc<WAVEFORMATEX>();
    wfx.ref.wFormatTag = WAVE_FORMAT_PCM;
    wfx.ref.nChannels = channels;
    wfx.ref.nSamplesPerSec = sampleRate;
    wfx.ref.wBitsPerSample = bitsPerSample;
    wfx.ref.nBlockAlign = (channels * bitsPerSample) ~/ 8;
    wfx.ref.nAvgBytesPerSec = sampleRate * wfx.ref.nBlockAlign;
    wfx.ref.cbSize = 0;

    try {
      // Open Output (Speaker) with automatic fallback to Windows default (_waveMapper)
      _hWaveOut = calloc<IntPtr>();
      var outRes = waveOutOpen(
        _hWaveOut!,
        speakerIndex < 0 ? _waveMapper : speakerIndex,
        wfx,
        0,
        0,
        CALLBACK_NULL,
      );
      if (outRes != MMSYSERR_NOERROR && speakerIndex >= 0) {
        outRes = waveOutOpen(_hWaveOut!, _waveMapper, wfx, 0, 0, CALLBACK_NULL);
      }
      if (outRes != MMSYSERR_NOERROR) {
        free(_hWaveOut!);
        _hWaveOut = null;
      }

      // Open Input (Microphone) with automatic fallback to Windows default (_waveMapper)
      _hWaveIn = calloc<IntPtr>();
      var inRes = waveInOpen(
        _hWaveIn!,
        micIndex < 0 ? _waveMapper : micIndex,
        wfx,
        0,
        0,
        CALLBACK_NULL,
      );
      if (inRes != MMSYSERR_NOERROR && micIndex >= 0) {
        inRes = waveInOpen(_hWaveIn!, _waveMapper, wfx, 0, 0, CALLBACK_NULL);
      }
      if (inRes == MMSYSERR_NOERROR) {
        final hIn = _hWaveIn!.value;
        for (var i = 0; i < _numBuffers; i++) {
          final buf = calloc<Uint8>(frameBytes);
          final hdr = calloc<WAVEHDR>();
          hdr.ref.lpData = buf.cast<Utf8>();
          hdr.ref.dwBufferLength = frameBytes;
          hdr.ref.dwFlags = 0;
          waveInPrepareHeader(hIn, hdr, sizeOf<WAVEHDR>());
          waveInAddBuffer(hIn, hdr, sizeOf<WAVEHDR>());
          _inBuffers.add(buf);
          _inHeaders.add(hdr);
        }
        waveInStart(hIn);
      } else {
        free(_hWaveIn!);
        _hWaveIn = null;
      }

      _running = true;
      _pollTimer = Timer.periodic(const Duration(milliseconds: 15), (_) => _pollMic());
    } finally {
      free(wfx);
    }
  }

  void _pollMic() {
    if (!_running) return;
    // Free completed playback buffers ONLY after WinMM sets WHDR_DONE (prevents use-after-free).
    if (_hWaveOut != null && _outPending.isNotEmpty) {
      final hOut = _hWaveOut!.value;
      _outPending.removeWhere((item) {
        if ((item.hdr.ref.dwFlags & _whdrDone) != 0) {
          try {
            waveOutUnprepareHeader(hOut, item.hdr, sizeOf<WAVEHDR>());
          } catch (_) {}
          try {
            free(item.buf);
            free(item.hdr);
          } catch (_) {}
          return true;
        }
        return false;
      });
    }
    if (_hWaveIn == null) return;
    final hIn = _hWaveIn!.value;
    for (var i = 0; i < _inHeaders.length; i++) {
      final hdr = _inHeaders[i];
      if ((hdr.ref.dwFlags & _whdrDone) != 0) {
        final recorded = hdr.ref.dwBytesRecorded;
        if (recorded > 0 && !isMuted && onMicData != null) {
          final bytes = Uint8List.fromList(_inBuffers[i].asTypedList(recorded));
          onMicData!(bytes);
        }
        hdr.ref.dwFlags &= ~_whdrDone;
        waveInAddBuffer(hIn, hdr, sizeOf<WAVEHDR>());
      }
    }
  }

  void playPcmChunk(Uint8List pcm) {
    if (!_running || _hWaveOut == null || pcm.isEmpty) return;
    // Cap queued playback buffers to avoid unbounded lag/memory if stalled
    if (_outPending.length > 60) return;
    final hOut = _hWaveOut!.value;
    final buf = calloc<Uint8>(pcm.length);
    buf.asTypedList(pcm.length).setAll(0, pcm);
    final hdr = calloc<WAVEHDR>();
    hdr.ref.lpData = buf.cast<Utf8>();
    hdr.ref.dwBufferLength = pcm.length;
    hdr.ref.dwFlags = 0;
    final prep = waveOutPrepareHeader(hOut, hdr, sizeOf<WAVEHDR>());
    if (prep != MMSYSERR_NOERROR) {
      free(buf);
      free(hdr);
      return;
    }
    final wr = waveOutWrite(hOut, hdr, sizeOf<WAVEHDR>());
    if (wr != MMSYSERR_NOERROR) {
      waveOutUnprepareHeader(hOut, hdr, sizeOf<WAVEHDR>());
      free(buf);
      free(hdr);
      return;
    }
    _outPending.add((hdr: hdr, buf: buf));
  }

  Future<void> stop() async {
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;

    if (_hWaveIn != null) {
      final hIn = _hWaveIn!.value;
      try {
        waveInStop(hIn);
        waveInReset(hIn);
        for (final hdr in _inHeaders) {
          waveInUnprepareHeader(hIn, hdr, sizeOf<WAVEHDR>());
          free(hdr);
        }
        for (final buf in _inBuffers) {
          free(buf);
        }
        waveInClose(hIn);
      } catch (_) {}
      _inHeaders.clear();
      _inBuffers.clear();
      free(_hWaveIn!);
      _hWaveIn = null;
    }

    if (_hWaveOut != null) {
      final hOut = _hWaveOut!.value;
      try {
        waveOutReset(hOut);
      } catch (_) {}
      for (final item in _outPending) {
        try {
          waveOutUnprepareHeader(hOut, item.hdr, sizeOf<WAVEHDR>());
        } catch (_) {}
        try {
          free(item.buf);
          free(item.hdr);
        } catch (_) {}
      }
      _outPending.clear();
      try {
        waveOutClose(hOut);
      } catch (_) {}
      free(_hWaveOut!);
      _hWaveOut = null;
    }
  }
}
