import 'dart:async' show Future, StreamController;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import '../image_manager.dart';
import 'base_image_provider.dart';

/// Function which is called after loading the image failed.
typedef ErrorListener = void Function();

class StreamImageProvider
    extends BaseImageProvider<StreamImageProvider> {

  /// Image provider with [Stream<DownloadProgress>].
  const StreamImageProvider(this.streamBuilder, this.key, {this.diskCacheKey});

  final Stream<DownloadProgress> Function() streamBuilder;

  @override
  final String key;

  final String? diskCacheKey;

  @override
  String get cacheKey =>
      ImageManager.resolveCustomCacheKey(diskCacheKey ?? key);

  @override
  Future<Uint8List> load(StreamController<ImageChunkEvent> chunkEvents) async{
    chunkEvents.add(const ImageChunkEvent(
        cumulativeBytesLoaded: 0,
        expectedTotalBytes: 100)
    );
    DownloadProgress? finishProgress;

    await for (var progress in streamBuilder()) {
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
  Future<StreamImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }
}
