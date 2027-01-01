import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:pica_comic/foundation/image_translation/translation_types.dart';

/// Renders the translated page: draws [decoded] as the base, then lays each
/// region's translated text over it. Returns PNG bytes.
///
/// In [InpaintMode.patch] the base is the untouched original and each region is
/// covered with an opaque rounded plate in the sampled background colour (the
/// legacy look). In [InpaintMode.smart] the caller has already
/// erased the original lettering in [decoded.pixels], so the base is clean and
/// each region only gets a backing plate where the placed text would otherwise
/// be hard to read against the artwork.
Future<Uint8List> renderTranslatedPage(
  RgbaImage decoded,
  List<TranslatedRegion> regions, {
  InpaintMode mode = InpaintMode.smart,
}) async {
  var base = await _baseImage(decoded);
  try {
    var recorder = ui.PictureRecorder();
    var canvas = ui.Canvas(recorder);
    canvas.drawImage(base, ui.Offset.zero, ui.Paint());
    final occupied = regions.map((r) => _rectOf(r)).toList();
    for (final (index, region) in regions.indexed) {
      if (mode == InpaintMode.patch) {
        _drawPatchRegion(canvas, region);
      } else {
        final rect = fitBubbleInterior(decoded, occupied, index);
        occupied[index] = rect;
        _drawErasedRegion(canvas, decoded, region, rect);
      }
    }
    var picture = recorder.endRecording();
    late final ui.Image rendered;
    try {
      rendered = await picture.toImage(decoded.width, decoded.height);
    } finally {
      picture.dispose();
    }
    try {
      var data = await rendered.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw Exception('Failed to encode translated page');
      }
      return data.buffer.asUint8List();
    } finally {
      rendered.dispose();
    }
  } finally {
    base.dispose();
  }
}

/// Patch mode leaves the decoded pixels untouched. Reuse them in all modes.
Future<ui.Image> _baseImage(RgbaImage decoded) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(decoded.pixels);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: decoded.width,
      height: decoded.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

ui.Rect _rectOf(TranslatedRegion region) => ui.Rect.fromLTRB(
      region.rect.left.toDouble(),
      region.rect.top.toDouble(),
      region.rect.right.toDouble(),
      region.rect.bottom.toDouble(),
    );

/// Legacy patch mode: opaque rounded plate + feathered halo, then the text.
void _drawPatchRegion(ui.Canvas canvas, TranslatedRegion region) {
  var rect = _rectOf(region);
  var background = ui.Color(region.backgroundColor);

  // Coverage margin scales with the region so original text bleeding past the
  // detected box is still hidden instead of leaving edges poking out.
  var minSide = math.min(rect.width, rect.height);
  var margin = math.max(3.0, minSide * 0.14);
  var core = rect.inflate(margin);
  var radius = ui.Radius.circular(math.min(margin, 4.0));

  // Feathered halo blends the fill into textured/translucent bubbles; the
  // opaque core on top still guarantees the original text is covered.
  var sigma = math.max(1.5, margin * 0.6);
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(core.inflate(sigma * 0.5), radius),
    ui.Paint()
      ..color = background
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma),
  );
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(core, radius),
    ui.Paint()..color = background,
  );

  _drawText(canvas, region, rect, ui.Color(region.textColor));
}

/// Grow only into contiguous, nearly uniform paper after ink removal.
/// The source masks and the other bubbles remain immutable.
ui.Rect fitBubbleInterior(RgbaImage image, List<ui.Rect> occupied, int index) {
  final initial = occupied[index];
  if (initial.width < 8 ||
      initial.height < 8 ||
      initial.left < 0 ||
      initial.top < 0 ||
      initial.right > image.width ||
      initial.bottom > image.height) {
    return initial;
  }
  final stats = _regionLuminanceStats(
      image,
      IntRect(initial.left.toInt(), initial.top.toInt(), initial.right.toInt(),
          initial.bottom.toInt()));
  if (stats.stdDev > 19 || (stats.mean < 208 && stats.mean > 48)) {
    return initial;
  }
  final limit = (initial.shortestSide * .58).round().clamp(4, 42);
  var box = initial;
  bool clear(ui.Rect strip) {
    if (strip.left < 0 ||
        strip.top < 0 ||
        strip.right > image.width ||
        strip.bottom > image.height) {
      return false;
    }
    for (var j = 0; j < occupied.length; j++) {
      if (j != index && occupied[j].inflate(3).overlaps(strip)) return false;
    }
    for (var y = strip.top.floor(); y < strip.bottom; y++) {
      for (var x = strip.left.floor(); x < strip.right; x++) {
        final i = (y * image.width + x) * 4;
        for (var c = 0; c < 3; c++) {
          if ((image.pixels[i + c] - stats.mean).abs() > 28) return false;
        }
      }
    }
    return true;
  }

  // Scan in small increments to stop at a contour or another caption.
  for (var side = 0; side < 4; side++) {
    for (var step = 0; step < limit; step += 2) {
      final l = box.left, t = box.top, r = box.right, b = box.bottom;
      final strip = switch (side) {
        0 => ui.Rect.fromLTRB(l - 2, t, l, b),
        1 => ui.Rect.fromLTRB(r, t, r + 2, b),
        2 => ui.Rect.fromLTRB(l, t - 2, r, t),
        _ => ui.Rect.fromLTRB(l, b, r, b + 2),
      };
      if (!clear(strip)) break;
      box = box.expandToInclude(strip);
    }
  }
  return box;
}

/// Erase mode: the base is already clean, so choose a crisp foreground tone
/// (preserving light ink on translucent gray bubbles) and scale the outline to
/// match the background smoothness instead of painting a heavy halo.
void _drawErasedRegion(
  ui.Canvas canvas,
  RgbaImage decoded,
  TranslatedRegion region,
  ui.Rect rect,
) {
  var stats = _regionLuminanceStats(decoded, region.rect);
  var origTextLum = 0.299 * ((region.textColor >> 16) & 0xFF) +
      0.587 * ((region.textColor >> 8) & 0xFF) +
      0.114 * (region.textColor & 0xFF);
  var useLightText = stats.mean < 128 ||
      (origTextLum > 195 && stats.mean < 172 ||
          origTextLum > 225 && stats.mean < 212);
  var textColor =
      useLightText ? const ui.Color(0xFFFFFFFF) : const ui.Color(0xFF1A1A1A);
  var isSmoothBg = stats.stdDev < 18.0;
  var outline = isSmoothBg
      ? (useLightText ? const ui.Color(0x88000000) : const ui.Color(0x99FFFFFF))
      : (useLightText
          ? const ui.Color(0xCC000000)
          : const ui.Color(0xD8FFFFFF));
  var strokeScale = isSmoothBg ? 0.08 : 0.12;
  var minStroke = isSmoothBg ? 1.0 : 1.4;
  _drawText(
    canvas,
    region,
    rect,
    textColor,
    outline: outline,
    strokeScale: strokeScale,
    minStroke: minStroke,
  );
}

/// Mean luminance and standard deviation of the region on the (erased) base.
({double mean, double stdDev}) _regionLuminanceStats(
  RgbaImage image,
  IntRect rect,
) {
  var w = image.width;
  if (w <= 0 || image.height <= 0) return (mean: 255.0, stdDev: 0.0);
  var left = rect.left.clamp(0, w - 1);
  var top = rect.top.clamp(0, image.height - 1);
  var right = rect.right.clamp(1, w);
  var bottom = rect.bottom.clamp(1, image.height);
  var pixels = image.pixels;

  var sum = 0.0;
  var sumSq = 0.0;
  var count = 0;
  var stepX = math.max(1, (right - left) ~/ 24);
  var stepY = math.max(1, (bottom - top) ~/ 24);
  for (var y = top; y < bottom; y += stepY) {
    for (var x = left; x < right; x += stepX) {
      var i = (y * w + x) * 4;
      var l = 0.299 * pixels[i] + 0.587 * pixels[i + 1] + 0.114 * pixels[i + 2];
      sum += l;
      sumSq += l * l;
      count++;
    }
  }
  if (count == 0) return (mean: 255.0, stdDev: 0.0);
  var mean = sum / count;
  var variance = math.max(0.0, sumSq / count - mean * mean);
  return (mean: mean, stdDev: math.sqrt(variance));
}

/// Draws the region's text (horizontal wrap or vertical columns). [outline],
/// when set, is painted as a stroke behind the fill so the text stays readable
/// on a cleaned background without an opaque plate.
void _drawText(
  ui.Canvas canvas,
  TranslatedRegion region,
  ui.Rect rect,
  ui.Color color, {
  ui.Color? outline,
  double strokeScale = 0.12,
  double minStroke = 1.4,
}) {
  if (rect.width <= 4 || rect.height <= 4 || region.text.trim().isEmpty) {
    return;
  }
  canvas.save();
  canvas.clipRect(rect);
  try {
    if (_prefersVertical(region.text, rect)) {
      _drawVerticalText(
        canvas,
        region.text,
        color,
        rect,
        outline: outline,
        lineHeight: region.lineHeight,
        strokeScale: strokeScale,
        minStroke: minStroke,
      );
      return;
    }
    var isMultiLineCaption = region.text.contains('\n') ||
        (rect.width > rect.height * 1.4 && region.text.length >= 24);
    var pad = isMultiLineCaption
        ? math.max(4.0, math.min(rect.width, rect.height) * 0.05)
        : 2.0;
    pad = math.min(pad, math.min(rect.width, rect.height) * 0.25);
    var maxWidth = rect.width - pad * 2;
    var maxHeight = rect.height - pad * 2;
    if (maxWidth <= 0 || maxHeight <= 0) return;
    var weight = isMultiLineCaption ? FontWeight.w500 : FontWeight.w600;
    var align = isMultiLineCaption ? TextAlign.left : TextAlign.center;
    var size = _fitFontSize(
      region.text,
      maxWidth,
      maxHeight,
      lineHeight: region.lineHeight,
      weight: weight,
      align: align,
    );
    var lettering = region.text;
    if (!isMultiLineCaption &&
        !lettering.contains(' ') &&
        lettering.length <= 120 &&
        RegExp(r'[一-鿿ぁ-ヿ]').hasMatch(lettering)) {
      final probe = _horizontalPainter(
          lettering, size, _fillStyle(color, size, weight: weight), maxWidth,
          align: align);
      final lines = probe.computeLineMetrics().length;
      probe.dispose();
      if (lines > 1) {
        final candidate = balanceDialogue(lettering, lines);
        final check = _horizontalPainter(
            candidate, size, _fillStyle(color, size, weight: weight), maxWidth,
            align: align);
        if (check.height <= maxHeight &&
            check.computeLineMetrics().length == lines) {
          lettering = candidate;
        }
        check.dispose();
      }
    }
    final measured = _horizontalPainter(
        lettering, size, _fillStyle(color, size, weight: weight), maxWidth,
        align: align);
    final actualWidth = measured
        .computeLineMetrics()
        .fold<double>(measured.width, (w, line) => math.max(w, line.width));
    final scale = math.min(
        1.0,
        math.min(maxHeight / math.max(1.0, measured.height),
            maxWidth / math.max(1.0, actualWidth)));
    measured.dispose();
    if (scale < 1) {
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.scale(scale);
      canvas.translate(-rect.center.dx, -rect.center.dy);
    }
    if (outline != null) {
      var strokePainter = _horizontalPainter(
        lettering,
        size,
        _strokeStyle(
          outline,
          size,
          weight: weight,
          strokeScale: strokeScale,
          minStroke: minStroke,
        ),
        maxWidth,
        align: align,
      );
      var strokeOffset = ui.Offset(
        isMultiLineCaption
            ? rect.left + pad
            : rect.left + (rect.width - strokePainter.width) / 2,
        rect.top + (rect.height - strokePainter.height) / 2,
      );
      strokePainter.paint(canvas, strokeOffset);
      strokePainter.dispose();
    }
    var painter = _horizontalPainter(
      lettering,
      size,
      _fillStyle(color, size, weight: weight),
      maxWidth,
      align: align,
    );
    var offset = ui.Offset(
      isMultiLineCaption
          ? rect.left + pad
          : rect.left + (rect.width - painter.width) / 2,
      rect.top + (rect.height - painter.height) / 2,
    );
    painter.paint(canvas, offset);
    painter.dispose();
  } finally {
    canvas.restore();
  }
}

/// Prefer balanced breaths, keeping closing punctuation with its phrase.
String balanceDialogue(String text, int lines) {
  final chars = text.characters.toList();
  if (lines <= 1 || lines >= chars.length) return text;
  final result = <String>[];
  var start = 0;
  for (var left = lines; left > 1; left--) {
    final goal = (chars.length - start) / left;
    var best = start + goal.ceil();
    var score = double.infinity;
    for (var end = math.max(start + 1, best - 2);
        end <= math.min(chars.length - left + 1, start + goal.ceil() + 2);
        end++) {
      final previous = chars[end - 1], next = chars[end];
      final cost = (end - start - goal).abs() +
          ('，。！？：；、…」』）】》,.!?'.contains(next) ? 10 : 0) +
          ('「『（【《'.contains(previous) ? 10 : 0) -
          ('，。！？：；、'.contains(previous) ? 0.8 : 0);
      if (cost < score) {
        best = end;
        score = cost.toDouble();
      }
    }
    result.add(chars.sublist(start, best).join());
    start = best;
  }
  result.add(chars.sublist(start).join());
  return result.join('\n');
}

const _cjkFontFallback = [
  'Microsoft YaHei UI',
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'sans-serif',
];

/// Stroke width scales with the glyph so the outline reads at any size.
double _strokeWidth(
  double fontSize, {
  double scale = 0.12,
  double minStroke = 1.4,
}) =>
    math.max(minStroke, fontSize * scale);

/// Hard floor for the shrink-to-fit search. Nothing below this is legible, and
/// without it a box the text can never fit into makes the search unbounded.
const _minGlyphSize = 4.0;

/// Narrowest width [_horizontalPainter] will lay out at. The fit test must use
/// this, not the caller's box: `TextPainter.width` reports the layout
/// constraint, so comparing against a narrower value is never satisfiable.
const _minLayoutWidth = 8.0;

TextStyle _fillStyle(
  ui.Color color,
  double fontSize, {
  FontWeight weight = FontWeight.w500,
}) =>
    TextStyle(
      color: color,
      fontSize: fontSize,
      height: 1.2,
      fontWeight: weight,
      fontFamilyFallback: _cjkFontFallback,
    );

TextStyle _strokeStyle(
  ui.Color outline,
  double fontSize, {
  FontWeight weight = FontWeight.w500,
  double strokeScale = 0.12,
  double minStroke = 1.4,
}) =>
    TextStyle(
      fontSize: fontSize,
      height: 1.2,
      fontWeight: weight,
      fontFamilyFallback: _cjkFontFallback,
      foreground: ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _strokeWidth(
          fontSize,
          scale: strokeScale,
          minStroke: minStroke,
        )
        ..strokeJoin = ui.StrokeJoin.round
        ..color = outline,
    );

TextPainter _horizontalPainter(
  String text,
  double fontSize,
  TextStyle style,
  double maxWidth, {
  TextAlign align = TextAlign.center,
}) {
  var painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: align,
    textDirection: TextDirection.ltr,
  );
  painter.layout(maxWidth: math.max(_minLayoutWidth, maxWidth));
  return painter;
}

/// Whether [text] should be laid out vertically inside [rect]: the region is
/// clearly taller than wide and the text is dominated by CJK characters.
bool _prefersVertical(String text, ui.Rect rect) {
  if (rect.height < rect.width * 1.6) return false;
  var cjk = 0, total = 0;
  for (var r in text.runes) {
    if (r <= 0x20) continue;
    total++;
    if ((r >= 0x4E00 && r <= 0x9FFF) ||
        (r >= 0x3400 && r <= 0x4DBF) ||
        (r >= 0x3040 && r <= 0x30FF) ||
        (r >= 0xAC00 && r <= 0xD7AF)) {
      cjk++;
    }
  }
  if (total < 2) return false;
  return cjk / total >= 0.7;
}

/// Draws [text] as vertical right-to-left columns fitted to [rect], one
/// character per cell, wrapping to a new column on the left when full. When
/// [outline] is set each glyph is stroked behind its fill for legibility.
String _verticalPunct(String ch) => switch (ch) {
      '…' => '⋮',
      '—' => '｜',
      '（' || '(' => '︵',
      '）' || ')' => '︶',
      '「' => '﹁',
      '」' => '﹂',
      '『' => '﹃',
      '』' => '﹄',
      '《' => '︽',
      '》' => '︾',
      '【' => '︻',
      '】' => '︼',
      '～' || '~' => '︱',
      _ => ch,
    };

void _drawVerticalText(
  ui.Canvas canvas,
  String text,
  ui.Color color,
  ui.Rect rect, {
  ui.Color? outline,
  int lineHeight = 0,
  double strokeScale = 0.12,
  double minStroke = 1.4,
}) {
  var chars = text.characters
      .map(_verticalPunct)
      .where((c) => c.trim().isNotEmpty)
      .toList();
  if (chars.isEmpty) return;

  var maxWidth = rect.width - 4;
  var maxHeight = rect.height - 4;

  TextPainter glyph(String c, double fontSize, TextStyle style) {
    var painter = TextPainter(
      text: TextSpan(text: c, style: style),
      textDirection: TextDirection.ltr,
    );
    painter.layout();
    return painter;
  }

  // Cap by the original lettering size when known, so a small vertical caption
  // stays small instead of growing to fill the column width.
  var cap = 42.0;
  if (lineHeight > 0) {
    cap = math.min(cap, math.max(10.0, lineHeight * 0.9));
  }
  var chosen = 0.0;
  var columns = 1;
  for (var count = 1; count <= chars.length; count++) {
    final rows = (chars.length / count).ceil();
    final candidate =
        math.min(cap, math.min(maxWidth / count, maxHeight / rows) / 1.15);
    if (candidate > chosen) {
      chosen = candidate;
      columns = count;
    }
    if (chosen >= cap || maxWidth / count / 1.15 < chosen) break;
  }
  if (chosen <= 0) return;
  final cellH = chosen * 1.15;
  final cellW = cellH;
  final perColumn = (chars.length / columns).ceil();
  final groups = balanceDialogue(text.replaceAll(RegExp(r'\s+'), ''), columns)
      .split('\n')
      .map((line) => line.characters.map(_verticalPunct).toList())
      .toList();
  final balanced = groups.length == columns &&
      groups.every((g) => g.length * cellH <= maxHeight);
  var blockW = columns * cellW;

  var startRight = rect.left + (rect.width + blockW) / 2;

  var fillStyle =
      _fillStyle(color, chosen, weight: FontWeight.w600).copyWith(height: 1.0);
  var strokeStyle = outline == null
      ? null
      : _strokeStyle(
          outline,
          chosen,
          weight: FontWeight.w600,
          strokeScale: strokeScale,
          minStroke: minStroke,
        ).copyWith(height: 1.0);

  for (var col = 0; col < columns; col++) {
    var colCenterX = startRight - (col + 0.5) * cellW;
    final column = balanced
        ? groups[col]
        : chars.skip(col * perColumn).take(perColumn).toList();
    final top = rect.center.dy - column.length * cellH / 2;
    for (var row = 0; row < column.length; row++) {
      var dyBase = top + row * cellH;
      if (strokeStyle != null) {
        var sp = glyph(column[row], chosen, strokeStyle);
        sp.paint(
          canvas,
          ui.Offset(
            colCenterX - sp.width / 2,
            dyBase + (cellH - sp.height) / 2,
          ),
        );
        sp.dispose();
      }
      var painter = glyph(column[row], chosen, fillStyle);
      var dx = colCenterX - painter.width / 2;
      var dy = dyBase + (cellH - painter.height) / 2;
      painter.paint(canvas, ui.Offset(dx, dy));
      painter.dispose();
    }
  }
}

/// Largest font size whose wrapped horizontal layout fits [maxWidth]x[maxHeight].
///
/// [lineHeight] is the original lettering's approximate size (px, 0 = unknown).
/// When known it caps the glyph size so the translation stays close to the
/// source scale — a small caption stays small instead of being blown up to fill
/// the detected box. The detector's line box already spans the full line with
/// leading and CJK glyphs fill the em, so the cap sits slightly *below* the box
/// height (0.9x) to keep the translation from reading larger than the source.
double _fitFontSize(
  String text,
  double maxWidth,
  double maxHeight, {
  int lineHeight = 0,
  FontWeight weight = FontWeight.w500,
  TextAlign align = TextAlign.center,
}) {
  var cap = 42.0;
  if (lineHeight > 0) {
    cap = math.min(cap, math.max(10.0, lineHeight * 0.95));
  }
  var upper = math.max(10.0, math.min(cap, maxHeight * 0.8));
  var layoutWidth = math.max(_minLayoutWidth, maxWidth);
  bool fitsSize(double candidate) {
    var painter = _horizontalPainter(
      text,
      candidate,
      _fillStyle(const ui.Color(0xFF000000), candidate, weight: weight),
      maxWidth,
      align: align,
    );
    var fits = painter.height <= maxHeight && painter.width <= layoutWidth;
    painter.dispose();
    return fits;
  }

  if (fitsSize(upper)) return upper;
  var lo = _minGlyphSize;
  var hi = upper;
  var best = _minGlyphSize;
  for (var i = 0; i < 8; i++) {
    final mid = (lo + hi) / 2;
    if (fitsSize(mid)) {
      best = mid;
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return best;
}
