import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../suwayomi/gamepad_console.dart';
import '../suwayomi/gamepad_focus.dart';
import '../suwayomi/xbox_gamepad_service.dart';

/// Normalizes a raw language tag: trims, lowercases, replaces `_` with `-`,
/// and maps empty or `'multi'` to `'all'`.
String normalizeLangCode(String? raw) {
  final cleaned = (raw ?? '').trim().toLowerCase().replaceAll('_', '-');
  if (cleaned.isEmpty || cleaned == 'multi') return 'all';
  return cleaned;
}

const Map<String, String> _kLangDisplayNames = <String, String>{
  'all': '多语言',
  'zh': '中文',
  'zh-hans': '简体中文',
  'zh-cn': '简体中文',
  'zh-hant': '繁体中文',
  'zh-tw': '繁体中文',
  'zh-hk': '中文（香港）',
  'ja': '日语',
  'en': '英语',
  'ko': '韩语',
  'fr': '法语',
  'de': '德语',
  'es': '西班牙语',
  'es-419': '西班牙语（拉美）',
  'pt': '葡萄牙语',
  'pt-br': '葡萄牙语（巴西）',
  'ru': '俄语',
  'it': '意大利语',
  'id': '印度尼西亚语',
  'vi': '越南语',
  'th': '泰语',
  'ar': '阿拉伯语',
  'pl': '波兰语',
  'tr': '土耳其语',
  'uk': '乌克兰语',
  'nl': '荷兰语',
  'ro': '罗马尼亚语',
  'cs': '捷克语',
  'hu': '匈牙利语',
  'sv': '瑞典语',
  'fi': '芬兰语',
  'no': '挪威语',
  'da': '丹麦语',
  'el': '希腊语',
  'he': '希伯来语',
  'hi': '印地语',
  'ms': '马来语',
  'fil': '菲律宾语',
  'tl': '菲律宾语',
  'fa': '波斯语',
  'bg': '保加利亚语',
  'ca': '加泰罗尼亚语',
};

const Map<String, String> _kLangShortLabels = <String, String>{
  'all': '多语',
  'zh': '中文',
  'zh-hans': '简中',
  'zh-cn': '简中',
  'zh-hant': '繁中',
  'zh-tw': '繁中',
  'zh-hk': '港繁',
  'ja': '日语',
  'en': '英语',
  'ko': '韩语',
};

const List<String> _kPriorityLangOrder = <String>[
  'all',
  'zh',
  'zh-hans',
  'zh-cn',
  'zh-hant',
  'zh-tw',
  'zh-hk',
  'ja',
  'en',
  'ko',
];

/// Returns the localized Chinese display name for [code], falling back to the
/// uppercase normalized code.
String langDisplayName(String? code) {
  final norm = normalizeLangCode(code);
  return _kLangDisplayNames[norm] ?? norm.toUpperCase();
}

/// Returns a compact short label for [code], falling back to the uppercase
/// normalized code.
String langShortLabel(String? code) {
  final norm = normalizeLangCode(code);
  return _kLangShortLabels[norm] ?? norm.toUpperCase();
}

/// Deduplicates, normalizes, and sorts language codes: `'all'` first, then CJK
/// & English priority languages, then alphabetical.
List<String> sortLangCodes(Iterable<String> codes) {
  final unique = codes.map(normalizeLangCode).toSet().toList();
  unique.sort((a, b) {
    final ia = _kPriorityLangOrder.indexOf(a);
    final ib = _kPriorityLangOrder.indexOf(b);
    if (ia != -1 && ib != -1) return ia.compareTo(ib);
    if (ia != -1) return -1;
    if (ib != -1) return 1;
    return a.compareTo(b);
  });
  return unique;
}

const Set<String> _kSupportedVectorFlagCodes = <String>{
  'all',
  'zh',
  'zh-hans',
  'zh-cn',
  'zh-hant',
  'zh-tw',
  'zh-hk',
  'ja',
  'en',
  'ko',
  'fr',
  'de',
  'es',
  'es-419',
  'pt',
  'pt-br',
  'ru',
  'it',
  'id',
  'vi',
  'th',
  'ar',
  'pl',
  'tr',
  'uk',
  'nl',
  'ro',
  'cs',
  'hu',
  'sv',
  'fi',
  'no',
  'da',
  'el',
  'he',
  'hi',
  'ms',
  'fil',
  'tl',
  'fa',
  'bg',
  'ca',
};

/// Crisp vector mini-flag rendered via [CustomPainter] so it works reliably on
/// Windows (where Segoe UI Emoji does not render Unicode regional flags).
class LanguageFlagIcon extends StatelessWidget {
  const LanguageFlagIcon({
    super.key,
    required this.lang,
    this.width = 18,
    this.height = 12,
    this.borderRadius = 2.5,
  });

  final String lang;
  final double width;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final norm = normalizeLangCode(lang);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final outlineColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.18);

    if (!_kSupportedVectorFlagCodes.contains(norm)) {
      return _FallbackIsoFlagBadge(
        code: norm,
        width: width,
        height: height,
        borderRadius: borderRadius,
        outlineColor: outlineColor,
      );
    }

    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        size: Size(width, height),
        painter: _VectorFlagPainter(
          code: norm,
          borderRadius: borderRadius,
          outlineColor: outlineColor,
        ),
      ),
    );
  }
}

class _FallbackIsoFlagBadge extends StatelessWidget {
  const _FallbackIsoFlagBadge({
    required this.code,
    required this.width,
    required this.height,
    required this.borderRadius,
    required this.outlineColor,
  });

  final String code;
  final double width;
  final double height;
  final double borderRadius;
  final Color outlineColor;

  static const List<Color> _palette = <Color>[
    Color(0xFF3B6EA5),
    Color(0xFF2E7D6F),
    Color(0xFF6B5B95),
    Color(0xFFB55D4C),
    Color(0xFF4A7C59),
    Color(0xFF8C5E83),
    Color(0xFF3E6B89),
    Color(0xFF9A6B3F),
  ];

  @override
  Widget build(BuildContext context) {
    final primary = code.split('-').first.toUpperCase();
    final label = primary.length > 2 ? primary.substring(0, 2) : primary;
    var hash = 0;
    for (final unit in code.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    final bg = _palette[hash % _palette.length];
    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: outlineColor, width: 0.5),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: Colors.white,
              fontSize: height * 0.62,
              fontWeight: FontWeight.w700,
              height: 1.0,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _VectorFlagPainter extends CustomPainter {
  const _VectorFlagPainter({
    required this.code,
    required this.borderRadius,
    required this.outlineColor,
  });

  final String code;
  final double borderRadius;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(borderRadius));

    canvas.save();
    canvas.clipRRect(rrect);
    _paintFlag(canvas, size, code);
    canvas.restore();

    // Subtle 0.5px outline so white-field flags stay crisp on light surfaces.
    final strokePaint = Paint()
      ..color = outlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5;
    canvas.drawRRect(rrect.deflate(0.25), strokePaint);
  }

  void _paintFlag(Canvas canvas, Size s, String c) {
    final w = s.width;
    final h = s.height;
    switch (c) {
      case 'all':
        _paintGlobe(canvas, w, h);
      case 'zh':
      case 'zh-hans':
      case 'zh-cn':
        _paintChina(canvas, w, h);
      case 'zh-hant':
      case 'zh-tw':
        _paintTaiwan(canvas, w, h);
      case 'zh-hk':
        _paintHongKong(canvas, w, h);
      case 'ja':
        _fill(canvas, w, h, Colors.white);
        _circle(canvas, w * 0.5, h * 0.5, h * 0.30, const Color(0xFFBC002D));
      case 'en':
        _paintUs(canvas, w, h);
      case 'ko':
        _paintKorea(canvas, w, h);
      case 'fr':
        _vStripes(canvas, w, h, const [
          Color(0xFF0055A4),
          Colors.white,
          Color(0xFFEF4135),
        ]);
      case 'de':
        _hStripes(canvas, w, h, const [
          Color(0xFF000000),
          Color(0xFFDD0000),
          Color(0xFFFFCE00),
        ]);
      case 'es':
        _paintSpain(canvas, w, h);
      case 'es-419':
        _vStripes(canvas, w, h, const [
          Color(0xFF006847),
          Colors.white,
          Color(0xFFCE1126),
        ]);
        _circle(canvas, w * 0.5, h * 0.5, h * 0.13, const Color(0xFF7B4B2A));
      case 'pt':
        _paintPortugal(canvas, w, h);
      case 'pt-br':
        _paintBrazil(canvas, w, h);
      case 'ru':
        _hStripes(canvas, w, h, const [
          Colors.white,
          Color(0xFF0039A6),
          Color(0xFFD52B1E),
        ]);
      case 'it':
        _vStripes(canvas, w, h, const [
          Color(0xFF009246),
          Colors.white,
          Color(0xFFCE2B37),
        ]);
      case 'id':
        _hStripes(canvas, w, h, const [
          Color(0xFFCE1126),
          Colors.white,
        ]);
      case 'vi':
        _fill(canvas, w, h, const Color(0xFFDA251D));
        _star(canvas, w * 0.5, h * 0.5, h * 0.28, const Color(0xFFFFFF00));
      case 'th':
        _paintThailand(canvas, w, h);
      case 'ar':
        _paintArabic(canvas, w, h);
      case 'pl':
        _hStripes(canvas, w, h, const [
          Colors.white,
          Color(0xFFDC143C),
        ]);
      case 'tr':
        _paintTurkey(canvas, w, h);
      case 'uk':
        _hStripes(canvas, w, h, const [
          Color(0xFF0057B7),
          Color(0xFFFFD700),
        ]);
      case 'nl':
        _hStripes(canvas, w, h, const [
          Color(0xFFAE1C28),
          Colors.white,
          Color(0xFF21468B),
        ]);
      case 'ro':
        _vStripes(canvas, w, h, const [
          Color(0xFF002B7F),
          Color(0xFFFCD116),
          Color(0xFFCE1126),
        ]);
      case 'cs':
        _hStripes(canvas, w, h, const [
          Colors.white,
          Color(0xFFD7141A),
        ]);
        _triangle(
          canvas,
          const Offset(0, 0),
          Offset(w * 0.48, h * 0.5),
          Offset(0, h),
          const Color(0xFF11457E),
        );
      case 'hu':
        _hStripes(canvas, w, h, const [
          Color(0xFFCE2939),
          Colors.white,
          Color(0xFF477050),
        ]);
      case 'sv':
        _nordicCross(canvas, w, h, const Color(0xFF006AA7), const Color(0xFFFECC02));
      case 'fi':
        _nordicCross(canvas, w, h, Colors.white, const Color(0xFF003580));
      case 'no':
        _nordicCross(
          canvas,
          w,
          h,
          const Color(0xFFBA0C2F),
          const Color(0xFF00205B),
          fimbriation: Colors.white,
        );
      case 'da':
        _nordicCross(canvas, w, h, const Color(0xFFC8102E), Colors.white);
      case 'el':
        _paintGreece(canvas, w, h);
      case 'he':
        _paintIsrael(canvas, w, h);
      case 'hi':
        _hStripes(canvas, w, h, const [
          Color(0xFFFF9933),
          Colors.white,
          Color(0xFF138808),
        ]);
        final chakraPaint = Paint()
          ..color = const Color(0xFF000080)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.7, h * 0.06);
        canvas.drawCircle(Offset(w * 0.5, h * 0.5), h * 0.11, chakraPaint);
      case 'ms':
        _paintMalaysia(canvas, w, h);
      case 'fil':
      case 'tl':
        _paintPhilippines(canvas, w, h);
      case 'fa':
        _hStripes(canvas, w, h, const [
          Color(0xFF239F40),
          Colors.white,
          Color(0xFFDA0000),
        ]);
        _circle(canvas, w * 0.5, h * 0.5, h * 0.10, const Color(0xFFDA0000));
      case 'bg':
        _hStripes(canvas, w, h, const [
          Colors.white,
          Color(0xFF00966E),
          Color(0xFFD62612),
        ]);
      case 'ca':
        _hStripes(canvas, w, h, const [
          Color(0xFFFCDD09),
          Color(0xFFDA121A),
          Color(0xFFFCDD09),
          Color(0xFFDA121A),
          Color(0xFFFCDD09),
          Color(0xFFDA121A),
          Color(0xFFFCDD09),
          Color(0xFFDA121A),
          Color(0xFFFCDD09),
        ]);
    }
  }

  void _fill(Canvas canvas, double w, double h, Color color) {
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = color);
  }

  void _hStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final sh = h / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, sh * i, w, sh + 0.5),
        Paint()..color = colors[i],
      );
    }
  }

  void _vStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final sw = w / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawRect(
        Rect.fromLTWH(sw * i, 0, sw + 0.5, h),
        Paint()..color = colors[i],
      );
    }
  }

  void _circle(Canvas canvas, double cx, double cy, double r, Color color) {
    canvas.drawCircle(Offset(cx, cy), r, Paint()..color = color);
  }

  void _triangle(
    Canvas canvas,
    Offset a,
    Offset b,
    Offset c,
    Color color,
  ) {
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(c.dx, c.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _star(Canvas canvas, double cx, double cy, double r, Color color) {
    final path = Path();
    final inner = r * 0.382;
    for (var i = 0; i < 10; i++) {
      final rad = (i.isEven ? r : inner);
      final angle = -math.pi / 2 + i * math.pi / 5;
      final x = cx + rad * math.cos(angle);
      final y = cy + rad * math.sin(angle);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color);
  }

  void _nordicCross(
    Canvas canvas,
    double w,
    double h,
    Color bg,
    Color cross, {
    Color? fimbriation,
  }) {
    _fill(canvas, w, h, bg);
    final crossX = w * 0.34;
    final crossY = h * 0.5;
    if (fimbriation != null) {
      final outerThick = h * 0.28;
      final fp = Paint()..color = fimbriation;
      canvas.drawRect(Rect.fromLTWH(crossX - outerThick / 2, 0, outerThick, h), fp);
      canvas.drawRect(Rect.fromLTWH(0, crossY - outerThick / 2, w, outerThick), fp);
    }
    final thick = fimbriation != null ? h * 0.14 : h * 0.20;
    final cp = Paint()..color = cross;
    canvas.drawRect(Rect.fromLTWH(crossX - thick / 2, 0, thick, h), cp);
    canvas.drawRect(Rect.fromLTWH(0, crossY - thick / 2, w, thick), cp);
  }

  void _paintGlobe(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFF2B6CB0));
    final r = h * 0.36;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.7, h * 0.065);
    canvas.drawCircle(Offset(cx, cy), r, linePaint);
    // Equator
    canvas.drawLine(Offset(cx - r, cy), Offset(cx + r, cy), linePaint);
    // Meridian oval
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy), width: r * 1.05, height: r * 2),
      linePaint,
    );
  }

  void _paintChina(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFFDE2910));
    const gold = Color(0xFFFFDE00);
    _star(canvas, w * 0.20, h * 0.28, h * 0.17, gold);
    final sr = math.max(0.65, h * 0.055);
    _circle(canvas, w * 0.36, h * 0.14, sr, gold);
    _circle(canvas, w * 0.41, h * 0.24, sr, gold);
    _circle(canvas, w * 0.41, h * 0.37, sr, gold);
    _circle(canvas, w * 0.36, h * 0.47, sr, gold);
  }

  void _paintTaiwan(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFFFE0000));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w * 0.5, h * 0.5),
      Paint()..color = const Color(0xFF000095),
    );
    _circle(canvas, w * 0.25, h * 0.25, h * 0.13, Colors.white);
  }

  void _paintHongKong(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFFDE2910));
    final cx = w * 0.5;
    final cy = h * 0.5;
    final dist = h * 0.15;
    final petalR = h * 0.11;
    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / 5;
      _circle(
        canvas,
        cx + dist * math.cos(angle),
        cy + dist * math.sin(angle),
        petalR,
        Colors.white,
      );
    }
    _circle(canvas, cx, cy, h * 0.05, const Color(0xFFDE2910));
  }

  void _paintUs(Canvas canvas, double w, double h) {
    const red = Color(0xFFB22234);
    const blue = Color(0xFF3C3B6E);
    const stripeCount = 13;
    final sh = h / stripeCount;
    for (var i = 0; i < stripeCount; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, sh * i, w, sh + 0.3),
        Paint()..color = i.isEven ? red : Colors.white,
      );
    }
    final cw = w * 0.44;
    final ch = sh * 7;
    canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), Paint()..color = blue);
    final dotR = math.max(0.45, h * 0.032);
    final dotPaint = Paint()..color = Colors.white;
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 4; col++) {
        final dx = cw * (0.16 + col * 0.22);
        final dy = ch * (0.22 + row * 0.28);
        canvas.drawCircle(Offset(dx, dy), dotR, dotPaint);
      }
    }
  }

  void _paintKorea(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, Colors.white);
    final cx = w * 0.5;
    final cy = h * 0.5;
    final r = h * 0.25;
    final rect = Rect.fromCircle(center: Offset(cx, cy), radius: r);
    // Top red semicircle, bottom blue semicircle
    canvas.drawArc(rect, math.pi, math.pi, true, Paint()..color = const Color(0xFFCD2E3A));
    canvas.drawArc(rect, 0, math.pi, true, Paint()..color = const Color(0xFF0047A0));
    // Inner yin-yang lobes
    _circle(canvas, cx - r * 0.5, cy, r * 0.5, const Color(0xFFCD2E3A));
    _circle(canvas, cx + r * 0.5, cy, r * 0.5, const Color(0xFF0047A0));

    // Simplified 4 corner trigram bars
    final barPaint = Paint()
      ..color = const Color(0xFF1A1A1A)
      ..strokeWidth = math.max(0.7, h * 0.065)
      ..strokeCap = StrokeCap.butt;
    void drawCorner(double x1, double y1, double x2, double y2) {
      canvas.drawLine(Offset(x1, y1), Offset(x2, y2), barPaint);
    }

    drawCorner(w * 0.14, h * 0.30, w * 0.26, h * 0.16);
    drawCorner(w * 0.74, h * 0.16, w * 0.86, h * 0.30);
    drawCorner(w * 0.14, h * 0.70, w * 0.26, h * 0.84);
    drawCorner(w * 0.74, h * 0.84, w * 0.86, h * 0.70);
  }

  void _paintSpain(Canvas canvas, double w, double h) {
    const red = Color(0xFFAA151B);
    const yellow = Color(0xFFF1BF00);
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h * 0.25), Paint()..color = red);
    canvas.drawRect(Rect.fromLTWH(0, h * 0.25, w, h * 0.50), Paint()..color = yellow);
    canvas.drawRect(Rect.fromLTWH(0, h * 0.75, w, h * 0.25), Paint()..color = red);
    canvas.drawRect(
      Rect.fromCenter(center: Offset(w * 0.30, h * 0.5), width: w * 0.12, height: h * 0.24),
      Paint()..color = const Color(0xFFAD1519),
    );
  }

  void _paintPortugal(Canvas canvas, double w, double h) {
    final split = w * 0.40;
    canvas.drawRect(Rect.fromLTWH(0, 0, split, h), Paint()..color = const Color(0xFF006600));
    canvas.drawRect(Rect.fromLTWH(split, 0, w - split, h), Paint()..color = const Color(0xFFFF0000));
    _circle(canvas, split, h * 0.5, h * 0.19, const Color(0xFFFFCC00));
    _circle(canvas, split, h * 0.5, h * 0.10, const Color(0xFF003399));
  }

  void _paintBrazil(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFF009C3B));
    final diamond = Path()
      ..moveTo(w * 0.5, h * 0.12)
      ..lineTo(w * 0.88, h * 0.5)
      ..lineTo(w * 0.5, h * 0.88)
      ..lineTo(w * 0.12, h * 0.5)
      ..close();
    canvas.drawPath(diamond, Paint()..color = const Color(0xFFFFDF00));
    _circle(canvas, w * 0.5, h * 0.5, h * 0.21, const Color(0xFF002776));
    final bandPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = math.max(0.6, h * 0.055);
    canvas.drawLine(
      Offset(w * 0.37, h * 0.47),
      Offset(w * 0.63, h * 0.54),
      bandPaint,
    );
  }

  void _paintThailand(Canvas canvas, double w, double h) {
    const red = Color(0xFFA51931);
    const blue = Color(0xFF2D2A4A);
    final unit = h / 6;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, unit), Paint()..color = red);
    canvas.drawRect(Rect.fromLTWH(0, unit, w, unit), Paint()..color = Colors.white);
    canvas.drawRect(Rect.fromLTWH(0, unit * 2, w, unit * 2), Paint()..color = blue);
    canvas.drawRect(Rect.fromLTWH(0, unit * 4, w, unit), Paint()..color = Colors.white);
    canvas.drawRect(Rect.fromLTWH(0, unit * 5, w, unit + 0.5), Paint()..color = red);
  }

  void _paintArabic(Canvas canvas, double w, double h) {
    _fill(canvas, w, h, const Color(0xFF006C35));
    final p = Paint()
      ..color = Colors.white
      ..strokeWidth = math.max(0.8, h * 0.08)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(w * 0.22, h * 0.40), Offset(w * 0.78, h * 0.40), p);
    canvas.drawLine(
      Offset(w * 0.28, h * 0.63),
      Offset(w * 0.72, h * 0.63),
      Paint()
        ..color = Colors.white
        ..strokeWidth = math.max(0.6, h * 0.055),
    );
  }

  void _paintTurkey(Canvas canvas, double w, double h) {
    const red = Color(0xFFE30A17);
    _fill(canvas, w, h, red);
    _circle(canvas, w * 0.40, h * 0.5, h * 0.24, Colors.white);
    _circle(canvas, w * 0.45, h * 0.5, h * 0.19, red);
    _star(canvas, w * 0.62, h * 0.5, h * 0.12, Colors.white);
  }

  void _paintGreece(Canvas canvas, double w, double h) {
    const blue = Color(0xFF0D5EAF);
    final sh = h / 9;
    for (var i = 0; i < 9; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, sh * i, w, sh + 0.3),
        Paint()..color = i.isEven ? blue : Colors.white,
      );
    }
    final ch = sh * 5;
    final cw = ch;
    canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), Paint()..color = blue);
    canvas.drawRect(Rect.fromLTWH(cw * 0.40, 0, cw * 0.20, ch), Paint()..color = Colors.white);
    canvas.drawRect(Rect.fromLTWH(0, ch * 0.40, cw, ch * 0.20), Paint()..color = Colors.white);
  }

  void _paintIsrael(Canvas canvas, double w, double h) {
    const blue = Color(0xFF0038B8);
    _fill(canvas, w, h, Colors.white);
    canvas.drawRect(Rect.fromLTWH(0, h * 0.12, w, h * 0.14), Paint()..color = blue);
    canvas.drawRect(Rect.fromLTWH(0, h * 0.74, w, h * 0.14), Paint()..color = blue);
    final cx = w * 0.5;
    final cy = h * 0.5;
    final r = h * 0.19;
    final p = Paint()
      ..color = blue
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.7, h * 0.06);
    Path tri(double startAngle) {
      final path = Path();
      for (var i = 0; i < 3; i++) {
        final a = startAngle + i * 2 * math.pi / 3;
        final x = cx + r * math.cos(a);
        final y = cy + r * math.sin(a);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      return path..close();
    }

    canvas.drawPath(tri(-math.pi / 2), p);
    canvas.drawPath(tri(math.pi / 2), p);
  }

  void _paintMalaysia(Canvas canvas, double w, double h) {
    const red = Color(0xFFCC0001);
    const blue = Color(0xFF010066);
    const yellow = Color(0xFFFFCC00);
    const stripes = 14;
    final sh = h / stripes;
    for (var i = 0; i < stripes; i++) {
      canvas.drawRect(
        Rect.fromLTWH(0, sh * i, w, sh + 0.3),
        Paint()..color = i.isEven ? red : Colors.white,
      );
    }
    final cw = w * 0.48;
    final ch = sh * 8;
    canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), Paint()..color = blue);
    _circle(canvas, cw * 0.42, ch * 0.5, ch * 0.30, yellow);
    _circle(canvas, cw * 0.49, ch * 0.5, ch * 0.24, blue);
    _star(canvas, cw * 0.70, ch * 0.5, ch * 0.18, yellow);
  }

  void _paintPhilippines(Canvas canvas, double w, double h) {
    _hStripes(canvas, w, h, const [
      Color(0xFF0038A8),
      Color(0xFFCE1126),
    ]);
    _triangle(
      canvas,
      const Offset(0, 0),
      Offset(w * 0.44, h * 0.5),
      Offset(0, h),
      Colors.white,
    );
    _circle(canvas, w * 0.17, h * 0.5, h * 0.13, const Color(0xFFFCD116));
  }

  @override
  bool shouldRepaint(covariant _VectorFlagPainter oldDelegate) =>
      oldDelegate.code != code ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.outlineColor != outlineColor;
}

bool _isAmoledSurface(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark &&
      (theme.scaffoldBackgroundColor == Colors.black ||
          theme.colorScheme.surface == Colors.black);
}

Color _langPillSubtleBorder(BuildContext context, {double alpha = 1.0}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  if (_isAmoledSurface(context)) {
    return Colors.white.withValues(alpha: 0.10 * alpha);
  }
  return isDark
      ? Colors.white.withValues(alpha: 0.08 * alpha)
      : cs.outlineVariant.withValues(alpha: 0.55 * alpha);
}

/// Compact rounded pill matching `classicMetaPill` style (`classic_ui.dart`)
/// with a crisp vector [LanguageFlagIcon] and uppercase language code.
Widget classicLangMetaPill(
  BuildContext context,
  String lang, {
  Color? bg,
  Color? fg,
}) {
  final norm = normalizeLangCode(lang);
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final effectiveFg = fg ?? cs.onSurfaceVariant;
  final effectiveBg = bg ??
      (isDark
          ? Colors.white.withValues(alpha: 0.08)
          : cs.surfaceContainerHighest.withValues(alpha: 0.72));
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
    decoration: BoxDecoration(
      color: effectiveBg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: fg != null
            ? fg.withValues(alpha: 0.25)
            : _langPillSubtleBorder(context, alpha: 0.8),
        width: 0.6,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LanguageFlagIcon(lang: norm, width: 15, height: 10),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            norm.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.15,
              color: effectiveFg,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Searchable multi-select language picker dialog.
///
/// Returns `null` on cancel/dismiss, or a normalized [Set<String>] on confirm.
Future<Set<String>?> showMultiSelectLangDialog({
  required BuildContext context,
  required String title,
  required List<String> availableLangs,
  required Set<String> initialSelected,
  Map<String, int>? counts,
  bool emptyMeansAll = true,
  String emptyLabel = '全部语言',
}) {
  final sortedLangs = sortLangCodes(availableLangs);
  final normalizedCounts = <String, int>{};
  if (counts != null) {
    for (final entry in counts.entries) {
      final key = normalizeLangCode(entry.key);
      normalizedCounts[key] = (normalizedCounts[key] ?? 0) + entry.value;
    }
  }
  final selected = initialSelected.map(normalizeLangCode).toSet();

  return showDialog<Set<String>>(
    context: context,
    builder: (dialogContext) {
      return _MultiSelectLangDialog(
        title: title,
        sortedLangs: sortedLangs,
        initialSelected: selected,
        counts: counts == null ? null : normalizedCounts,
        emptyMeansAll: emptyMeansAll,
        emptyLabel: emptyLabel,
      );
    },
  );
}

class _MultiSelectLangDialog extends StatefulWidget {
  const _MultiSelectLangDialog({
    required this.title,
    required this.sortedLangs,
    required this.initialSelected,
    required this.counts,
    required this.emptyMeansAll,
    required this.emptyLabel,
  });

  final String title;
  final List<String> sortedLangs;
  final Set<String> initialSelected;
  final Map<String, int>? counts;
  final bool emptyMeansAll;
  final String emptyLabel;

  @override
  State<_MultiSelectLangDialog> createState() => _MultiSelectLangDialogState();
}

class _MultiSelectLangDialogState extends State<_MultiSelectLangDialog> {
  late final Set<String> _selected = Set<String>.from(widget.initialSelected);
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<String> get _filteredLangs {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return widget.sortedLangs;
    return widget.sortedLangs.where((code) {
      final name = langDisplayName(code).toLowerCase();
      final shortName = langShortLabel(code).toLowerCase();
      return code.contains(q) || name.contains(q) || shortName.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filteredLangs;
    final statusText = _selected.isEmpty
        ? (widget.emptyMeansAll ? widget.emptyLabel : '未选择')
        : '已选 ${_selected.length} 项';

    if (XboxGamepadService.instance.console.value) {
      return _buildConsoleDialog(context, cs, filtered, statusText);
    }

    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      content: SizedBox(
        width: 360,
        height: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索语言名称或代码',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    statusText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _selected.addAll(widget.sortedLangs);
                  }),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('全选'),
                ),
                TextButton(
                  onPressed: () => setState(_selected.clear),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('清空'),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        '无匹配语言',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final code = filtered[index];
                        final checked = _selected.contains(code);
                        final count = widget.counts?[code];
                        final subtitle = count != null
                            ? '${code.toUpperCase()} ($count)'
                            : code.toUpperCase();
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.trailing,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          secondary: LanguageFlagIcon(
                            lang: code,
                            width: 22,
                            height: 15,
                          ),
                          title: Text(langDisplayName(code)),
                          subtitle: Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          value: checked,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selected.add(code);
                              } else {
                                _selected.remove(code);
                              }
                            });
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop<Set<String>>(null),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop<Set<String>>(Set<String>.from(_selected)),
          child: const Text('确定'),
        ),
      ],
    );
  }

  Widget _buildConsoleDialog(
    BuildContext context,
    ColorScheme cs,
    List<String> filtered,
    String statusText,
  ) {
    final theme = Theme.of(context);
    Widget actionButton({
      required String label,
      required VoidCallback onTap,
      bool primary = false,
      bool preferred = false,
      double minHeight = 46,
    }) =>
        PadTile(
          preferred: preferred,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: minHeight, minWidth: 88),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary ? cs.primary : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              border: primary
                  ? null
                  : Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                    ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: primary ? cs.onPrimary : cs.onSurface,
              ),
            ),
          ),
        );

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      statusText,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: PadSearchField(
                controller: _searchController,
                hintText: '搜索语言名称或代码',
                onChanged: (v) => setState(() => _query = v),
                onClear: () => setState(() => _query = ''),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 10),
              child: Row(
                children: [
                  actionButton(
                    label: '全选',
                    minHeight: 44,
                    onTap: () => setState(() {
                      _selected.addAll(widget.sortedLangs);
                    }),
                  ),
                  const SizedBox(width: 10),
                  actionButton(
                    label: '清空',
                    minHeight: 44,
                    onTap: () => setState(_selected.clear),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        '无匹配语言',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final code = filtered[index];
                        final checked = _selected.contains(code);
                        final count = widget.counts?[code];
                        final subtitle = count != null
                            ? '${code.toUpperCase()} ($count)'
                            : code.toUpperCase();
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: PadTile(
                            preferred: index == 0,
                            onTap: () {
                              setState(() {
                                if (checked) {
                                  _selected.remove(code);
                                } else {
                                  _selected.add(code);
                                }
                              });
                            },
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 52),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: checked
                                    ? cs.primaryContainer
                                        .withValues(alpha: 0.45)
                                    : cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(14),
                                border: checked
                                    ? Border.all(
                                        color:
                                            cs.primary.withValues(alpha: 0.5),
                                      )
                                    : null,
                              ),
                              child: Row(
                                children: [
                                  LanguageFlagIcon(
                                    lang: code,
                                    width: 22,
                                    height: 15,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          langDisplayName(code),
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          subtitle,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Icon(
                                    checked
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    color: checked
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                    size: 24,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  actionButton(
                    label: '取消',
                    minHeight: 48,
                    onTap: () => Navigator.of(context).pop<Set<String>>(null),
                  ),
                  const SizedBox(width: 12),
                  actionButton(
                    label: '确定',
                    primary: true,
                    minHeight: 48,
                    onTap: () => Navigator.of(context)
                        .pop<Set<String>>(Set<String>.from(_selected)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    PadKeyHint('A', '切换 / 确认', cs.primary),
                    const PadKeyHint('B', '取消', Color(0xffff9a99)),
                    const PadKeyHint('Y', '键盘', Color(0xffffd78c)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
