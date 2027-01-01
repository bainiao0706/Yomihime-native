import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'xbox_gamepad_service.dart';

/// Only sample a decoded cover already displayed by the focused tile.
/// Never start another image request, or hold the full-size frame across an await.
class PadCoverTint extends ValueNotifier<Color?> {
  PadCoverTint() : super(null);
  final _colors = <int, Color?>{};
  Timer? _timer;
  RenderObject? _lastBox;
  int? _key;
  int _revision = 0;
  bool _disposed = false;

  void observe(RenderObject? tile) {
    if (_disposed) return;
    if (tile != null && identical(tile, _lastBox) && _key != null) return;
    RenderImage? cover;
    var bestArea = 0.0;
    void visit(RenderObject o) {
      if (o is RenderImage && o.image != null && o.hasSize) {
        if (o.size.shortestSide >= 64) {
          final area = o.size.width * o.size.height;
          if (area > bestArea) {
            bestArea = area;
            cover = o;
          }
        }
        return;
      }
      o.visitChildren(visit);
    }

    if (tile != null) visit(tile);
    final image = cover?.image;
    final key = image == null ? null : identityHashCode(image);
    _lastBox = tile;
    if (key == _key) return;
    _key = key;
    final revision = ++_revision;
    _timer?.cancel();
    _scheduleSample(revision, key, cover, const Duration(milliseconds: 140));
  }

  void _scheduleSample(
      int revision, int? key, RenderImage? cover, Duration delay) {
    _timer = Timer(delay, () async {
      if (_disposed || revision != _revision) return;
      if (XboxGamepadService.instance.fullscreenTransitioning.value) {
        _scheduleSample(
            revision, key, cover, const Duration(milliseconds: 220));
        return;
      }
      final node = cover;
      if (key == null || node == null || !node.attached || node.image == null) {
        value = null;
        return;
      }
      if (_colors.containsKey(key)) {
        final color = _colors.remove(key);
        _colors[key] = color;
        value = color;
        return;
      }
      Color? result;
      try {
        result = await _sample(node.image!);
      } catch (_) {
        // Images may be evicted while scrolling. Keep the theme fallback.
      }
      if (_disposed || revision != _revision) return;
      if (_colors.length >= 40) _colors.remove(_colors.keys.first);
      _colors[key] = result;
      value = result;
    });
  }

  static Future<Color?> _sample(ui.Image source) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
        source,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        const Rect.fromLTWH(0, 0, 24, 24),
        Paint()..filterQuality = FilterQuality.low);
    final picture = recorder.endRecording();
    try {
      final thumbnail = await picture.toImage(24, 24);
      try {
        final bytes =
            await thumbnail.toByteData(format: ui.ImageByteFormat.rawRgba);
        return bytes == null
            ? null
            : dominant(bytes.buffer
                .asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      } finally {
        thumbnail.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  @visibleForTesting
  static Color? dominant(Uint8List rgba) {
    final bins = List.filled(24, 0.0);
    for (int i = 0; i + 3 < rgba.length; i += 4) {
      if (rgba[i + 3] < 170) continue;
      final hsl = HSLColor.fromColor(
          Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]));
      if (hsl.lightness < .12 || hsl.lightness > .9 || hsl.saturation < .15) {
        continue;
      }
      bins[((hsl.hue + 7.5) / 15).floor() % 24] +=
          hsl.saturation * (1 - (hsl.lightness - .5).abs());
    }
    var best = 0;
    for (int i = 1; i < bins.length; i++) {
      if (bins[i] > bins[best]) best = i;
    }
    if (bins[best] < rgba.length / 4 * .012) return null;
    return HSLColor.fromAHSL(1, best * 15.0, .62, .51).toColor();
  }

  @override
  void dispose() {
    _disposed = true;
    _lastBox = null;
    _timer?.cancel();
    _colors.clear();
    super.dispose();
  }
}
