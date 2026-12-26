import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

// Windows CurrentUser DPAPI. Never fall back to plaintext storage.
final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _Native = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>,
    Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _Call = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>,
    Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

Uint8List _transform(List<int> input, bool protect) {
  final DynamicLibrary crypt32;
  final DynamicLibrary kernel32;
  try {
    crypt32 = DynamicLibrary.open('crypt32.dll');
    kernel32 = DynamicLibrary.open('kernel32.dll');
  } catch (_) {
    throw StateError('无法访问当前 Windows 用户的凭据保护接口');
  }
  final call = crypt32.lookupFunction<_Native, _Call>(
      protect ? 'CryptProtectData' : 'CryptUnprotectData');
  final free = kernel32.lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  final source = calloc<_Blob>(), target = calloc<_Blob>();
  try {
    source.ref.length = input.length;
    // Windows CryptProtectData requires a non-null pbData even when cbData is 0.
    source.ref.data = calloc<Uint8>(input.isEmpty ? 1 : input.length);
    if (input.isNotEmpty) {
      source.ref.data.asTypedList(input.length).setAll(0, input);
    }
    if (call(source, nullptr, nullptr, nullptr, nullptr, 1, target) == 0) {
      throw StateError('无法访问当前 Windows 用户的凭据，请重新设置');
    }
    if (target.ref.length == 0 || target.ref.data == nullptr) {
      return Uint8List(0);
    }
    return Uint8List.fromList(target.ref.data.asTypedList(target.ref.length));
  } finally {
    if (source.ref.data != nullptr) {
      if (input.isNotEmpty) {
        source.ref.data.asTypedList(input.length).fillRange(0, input.length, 0);
      }
      calloc.free(source.ref.data);
    }
    if (target.ref.data != nullptr) {
      if (target.ref.length > 0) {
        target.ref.data
            .asTypedList(target.ref.length)
            .fillRange(0, target.ref.length, 0);
      }
      free(target.ref.data.cast());
    }
    calloc.free(source);
    calloc.free(target);
  }
}

String protectSecret(String value) {
  final raw = utf8.encode(value);
  try {
    return base64Encode(_transform(raw, true));
  } finally {
    raw.fillRange(0, raw.length, 0);
  }
}

String openSecret(String value) {
  final Uint8List encrypted;
  try {
    encrypted = base64Decode(value);
  } catch (_) {
    // Never propagate FormatException: base64Decode includes the input value.
    throw StateError('无法读取已保存的凭据，请重新设置');
  }
  final plain = _transform(encrypted, false);
  try {
    return utf8.decode(plain);
  } catch (_) {
    throw StateError('无法解析已保存的凭据，请重新设置');
  } finally {
    plain.fillRange(0, plain.length, 0);
  }
}
