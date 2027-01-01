import 'dart:async' show Future, StreamController;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../image_manager.dart';
import 'base_image_provider.dart';
import 'cached_image.dart' as image_provider;

/// Function which is called after loading the image failed.
typedef ErrorListener = void Function();

class CachedImageProvider
    extends BaseImageProvider<image_provider.CachedImageProvider> {

  /// Image provider for normal image.
  const CachedImageProvider(this.url, {this.headers, this.sourceKey});

  final String url;

  final Map<String, String>? headers;

  final String? sourceKey;

  @override
  Future<Uint8List> load(StreamController<ImageChunkEvent> chunkEvents) async{
    chunkEvents.add(const ImageChunkEvent(
        cumulativeBytesLoaded: 0,
        expectedTotalBytes: 100)
    );
    var manager = ImageManager();
    DownloadProgress? finishProgress;

    var stream = sourceKey == null 
      ? manager.getImage(url, headers)
      : manager.getCustomThumbnail(url, sourceKey!);
    await for (var progress in stream) {
      if (progress.currentBytes == progress.expectedBytes) {
        finishProgress = progress;
      }
      chunkEvents.add(ImageChunkEvent(
          cumulativeBytesLoaded: progress.currentBytes,
          expectedTotalBytes: progress.expectedBytes)
      );
    }

    if (finishProgress == null) {
      throw StateError('Image stream ended without final data');
    }

    if (finishProgress.data != null) {
      return finishProgress.data!;
    }

    var file = finishProgress.getFile();
    return await file.readAsBytes();
  }

  @override
  Future<CachedImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get cacheKey => sourceKey == null ? url : '$sourceKey$url';

  @override
  String get key {
    if (sourceKey == null && (headers == null || headers!.isEmpty)) {
      return url;
    }
    final headerSuffix = headers == null || headers!.isEmpty
        ? ''
        : '#h:${Object.hashAllUnordered(headers!.entries.map((e) => '${e.key}=${e.value}'))}';
    return '${sourceKey ?? ''}$url$headerSuffix';
  }
}
