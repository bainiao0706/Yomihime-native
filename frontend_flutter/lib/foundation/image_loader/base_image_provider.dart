import 'dart:async' show Future, StreamController, scheduleMicrotask;
import 'dart:convert';
import 'dart:ui' as ui show Codec;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/log.dart';

abstract class BaseImageProvider<T extends BaseImageProvider<T>>
    extends ImageProvider<T> {
  const BaseImageProvider();

  @override
  ImageStreamCompleter loadImage(T key, ImageDecoderCallback decode) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadBufferAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: 1.0,
      informationCollector: () sync* {
        yield DiagnosticsProperty<ImageProvider>(
          'Image provider: $this \n Image key: $key',
          this,
          style: DiagnosticsTreeStyle.errorProperty,
        );
      },
    );
  }

  Future<ui.Codec> _loadBufferAsync(
    T key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      int retryTime = 1;

      bool stop = false;

      chunkEvents.onCancel = () {
        stop = true;
      };

      Uint8List? data;
      bool fromCache = false;

      while (data == null && !stop) {
        try {
          if (_cache.containsKey(key.key)) {
            data = _cache[key.key];
            fromCache = true;
          } else {
            data = await load(chunkEvents);
          }
        } catch (e) {
          if(e.toString().contains("Maximum image loading limit reached")) {
            rethrow;
          }
          if (e.toString().contains("Your IP address")) {
            rethrow;
          }
          if (e is BadRequestException) {
            rethrow;
          }
          if (e.toString().contains("handshake")) {
            if (retryTime < 5) {
              retryTime = 5;
            }
          }
          retryTime <<= 1;
          if (retryTime > (1 << 3) || stop) {
            rethrow;
          }
          await Future.delayed(Duration(seconds: retryTime));
        }
      }

      if(stop) {
        throw Exception("Image loading is stopped");
      }

      if (data!.isEmpty) {
        _removeCache(key.key);
        await deleteCache();
        throw Exception("Empty image data");
      }

      if (isAvifBytes(data)) {
        try {
          final codec = await decodeAvifToCodec(data);
          if (!fromCache) {
            _putCache(key.key, data);
          }
          return codec;
        } catch (avifError) {
          final msg = 'AVIF 解码失败 (${data.length}B): $avifError';
          LogManager.addLog(LogLevel.error, 'AVIF', msg);
          try {
            final buffer = await ImmutableBuffer.fromUint8List(data);
            final codec = await decode(buffer);
            if (!fromCache) {
              _putCache(key.key, data);
            }
            return codec;
          } catch (fallbackError) {
            _removeCache(key.key);
            await deleteCache();
            throw Exception('$msg (引擎回退错误: $fallbackError)');
          }
        }
      }

      try {
        final buffer = await ImmutableBuffer.fromUint8List(data);
        final codec = await decode(buffer);
        if (!fromCache) {
          _putCache(key.key, data);
        }
        return codec;
      } catch (e) {
        _removeCache(key.key);
        final headerHex = data
            .take(12)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join(' ');
        LogManager.addLog(
          LogLevel.error,
          'ImageDecode',
          '图片解码失败 (${data.length}B, header=[$headerHex]): $e',
        );
        await deleteCache();
        Object error = e;
        if (data.length < 2 * 1024) {
          // data is too short, it's likely that the data is text, not image
          try {
            var text = const Utf8Codec(allowMalformed: false).decoder.convert(data);
            error = Exception("Expected image data, but got text: $text");
          } catch (e) {
            // ignore
          }
        }
        throw error;
      }
    } catch (e) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      chunkEvents.close();
    }
  }

  static final _cache = <String, Uint8List>{};

  static var _cacheSize = 0;

  static var _cacheSizeLimit = 50 * 1024 * 1024;

  static void _putCache(String cacheKey, Uint8List data) {
    final prev = _cache.remove(cacheKey);
    if (prev != null) {
      _cacheSize -= prev.length;
    }
    _checkCacheSize();
    _cache[cacheKey] = data;
    _cacheSize += data.length;
  }

  static void _removeCache(String cacheKey) {
    final prev = _cache.remove(cacheKey);
    if (prev != null) {
      _cacheSize -= prev.length;
    }
  }

  static void _checkCacheSize(){
    while (_cacheSize > _cacheSizeLimit && _cache.isNotEmpty){
      var firstKey = _cache.keys.first;
      _cacheSize -= _cache[firstKey]!.length;
      _cache.remove(firstKey);
    }
  }

  static void clearCache(){
    _cache.clear();
    _cacheSize = 0;
  }

  static void setCacheSizeLimit(int size){
    _cacheSizeLimit = size;
    _checkCacheSize();
  }

  Future<Uint8List> load(StreamController<ImageChunkEvent> chunkEvents);

  String get key;

  /// Key used for disk cache lookup/eviction in [CacheManager].
  String get cacheKey => key;

  /// Deletes the backing disk cache entry for this image provider.
  Future<void> deleteCache() => CacheManager().delete(cacheKey);

  @override
  bool operator ==(Object other) {
    return other is BaseImageProvider<T> && key == other.key;
  }

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() {
    return "$runtimeType($key)";
  }
}

typedef FileDecoderCallback = Future<ui.Codec> Function(Uint8List);
