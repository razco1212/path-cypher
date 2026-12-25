import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// WAVEHDR of Windows
final class _Header extends Struct {
  external Pointer<Uint8> data;
  @Uint32()
  external int length;
  @Uint32()
  external int recorded;
  @UintPtr()
  external int user;
  @Uint32()
  external int flags;
  @Uint32()
  external int loops;
  external Pointer<Void> next;
  @UintPtr()
  external int reserved;
}

/// Records the default microphone on Windows: 16 kHz, 16 bit, one channel
class Microphone {
  static const int bytesPerSecond = 32000;
  static const int _bufferSize = bytesPerSecond ~/ 10;
  // Two seconds, so nothing is lost while the app is busy
  static const int _bufferCount = 20;
  static const int _done = 1;

  static final _lib = DynamicLibrary.open('winmm.dll');
  static final _open = _lib.lookupFunction<
      Uint32 Function(
          Pointer<IntPtr>, Uint32, Pointer<Uint8>, UintPtr, UintPtr, Uint32),
      int Function(
          Pointer<IntPtr>, int, Pointer<Uint8>, int, int, int)>('waveInOpen');
  static int Function(int) _simple(String name) =>
      _lib.lookupFunction<Uint32 Function(IntPtr), int Function(int)>(name);
  static int Function(int, Pointer<_Header>, int) _withHeader(String name) =>
      _lib.lookupFunction<Uint32 Function(IntPtr, Pointer<_Header>, Uint32),
          int Function(int, Pointer<_Header>, int)>(name);

  final int _device;
  final Pointer<_Header> _headers;
  final Pointer<Uint8> _memory;
  final BytesBuilder _sound = BytesBuilder();
  Timer? _timer;
  int _next = 0;

  Microphone._(this._device, this._headers, this._memory);

  /// Starts to record. Throws a [StateError] with a message for the user.
  factory Microphone.start() {
    final format = calloc<Uint8>(18);
    final handle = calloc<IntPtr>();
    try {
      ByteData.sublistView(format.asTypedList(18))
        ..setUint16(0, 1, Endian.little) // PCM
        ..setUint16(2, 1, Endian.little)
        ..setUint32(4, 16000, Endian.little)
        ..setUint32(8, bytesPerSecond, Endian.little)
        ..setUint16(12, 2, Endian.little)
        ..setUint16(14, 16, Endian.little);
      const defaultDevice = 0xFFFFFFFF;
      if (_open(handle, defaultDevice, format, 0, 0, 0) != 0) {
        throw StateError(
            'The microphone could not be used. Check that it is connected, and allowed in the privacy settings of Windows.');
      }

      final mic = Microphone._(handle.value, calloc<_Header>(_bufferCount),
          calloc<Uint8>(_bufferCount * _bufferSize));
      for (int i = 0; i < _bufferCount; i++) {
        final header = mic._headers + i;
        header.ref.data = mic._memory + i * _bufferSize;
        header.ref.length = _bufferSize;
        _withHeader('waveInPrepareHeader')(
            mic._device, header, sizeOf<_Header>());
        _withHeader('waveInAddBuffer')(mic._device, header, sizeOf<_Header>());
      }
      _simple('waveInStart')(mic._device);
      mic._timer = Timer.periodic(
          const Duration(milliseconds: 50), (_) => mic._collect(true));
      return mic;
    } finally {
      calloc.free(format);
      calloc.free(handle);
    }
  }

  /// Everything that was recorded until now
  Uint8List get sound => _sound.toBytes();
  int get length => _sound.length;

  void _collect(bool reuse) {
    for (int i = 0; i < _bufferCount; i++) {
      final header = _headers + _next;
      if (header.ref.flags & _done == 0) return;
      _sound.add(header.ref.data.asTypedList(header.ref.recorded));
      header.ref.flags &= ~_done;
      header.ref.recorded = 0;
      if (reuse) {
        _withHeader('waveInAddBuffer')(_device, header, sizeOf<_Header>());
      }
      _next = (_next + 1) % _bufferCount;
    }
  }

  /// Ends the recording and returns it
  Uint8List stop() {
    if (_timer == null) return sound;
    _timer!.cancel();
    _timer = null;
    _collect(true);
    // Hands back all buffers, also the one that is half full
    _simple('waveInReset')(_device);
    _collect(false);
    for (int i = 0; i < _bufferCount; i++) {
      _withHeader('waveInUnprepareHeader')(
          _device, _headers + i, sizeOf<_Header>());
    }
    _simple('waveInClose')(_device);
    calloc.free(_headers);
    calloc.free(_memory);
    return sound;
  }
}
