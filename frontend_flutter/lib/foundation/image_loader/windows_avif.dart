import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

typedef _Decode = Pointer<Uint8> Function(
    Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Uint32>);
typedef _DartDecode = Pointer<Uint8> Function(
    Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Uint32>);
typedef WicFrame = ({int width, int height, Uint8List data});

const int _maxWicInputBytes = 128 * 1024 * 1024;
const int _maxWicPixels = 48000000;

Future<WicFrame?> decodeWindowsAvif(Uint8List bytes) async {
  if (!Platform.isWindows) return null;
  if (bytes.isEmpty || bytes.length > _maxWicInputBytes) return null;
  final path = File(Platform.resolvedExecutable).parent.path;
  final library = File('$path/yomihime_wic.dll');
  if (!library.existsSync() &&
      !Platform.environment.containsKey('FLUTTER_TEST')) {
    return null;
  }
  final dll = library.existsSync()
      ? library.path
      : File('build/windows/x64/runner/Release/yomihime_wic.dll').absolute.path;
  if (!File(dll).existsSync()) return null;
  return Isolate.run(() => _decode(dll, bytes));
}

WicFrame? _decode(String path, Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > _maxWicInputBytes) return null;
  DynamicLibrary? lib;
  Pointer<Uint8> input = nullptr;
  Pointer<Uint32> size = nullptr;
  Pointer<Uint8> rgba = nullptr;
  void Function(Pointer<Uint8>)? release;
  try {
    lib = DynamicLibrary.open(path);
    final decode = lib.lookupFunction<_Decode, _DartDecode>('DecodeWic');
    release = lib.lookupFunction<Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)>('ReleaseWic');
    input = calloc<Uint8>(bytes.length);
    size = calloc<Uint32>(2);
    size[0] = 0;
    size[1] = 0;
    input.asTypedList(bytes.length).setAll(0, bytes);
    rgba = decode(input, bytes.length, size, size + 1);
    if (rgba == nullptr) return null;
    final width = size[0];
    final height = size[1];
    if (width <= 0 || height <= 0 || width > _maxWicPixels ~/ height) {
      return null;
    }
    return (
      width: width,
      height: height,
      data: Uint8List.fromList(rgba.asTypedList(width * height * 4))
    );
  } catch (_) {
    return null;
  } finally {
    if (rgba != nullptr && release != null) release(rgba);
    if (size != nullptr) calloc.free(size);
    if (input != nullptr) calloc.free(input);
    lib?.close();
  }
}
