import 'dart:convert';

import 'package:flutter/services.dart';

abstract class OpenCC {
  static bool _initialized = false;
  static bool get initialized => _initialized;
  static late final Map<int, int> _s2t;
  static late final Map<int, int> _t2s;

  static Future<void> init() async {
    if (_initialized) return;
    var data = await rootBundle.load("assets/opencc.txt");
    var txt = utf8.decode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    final s2t = <int, int>{};
    final t2s = <int, int>{};
    for (var line in txt.split('\n')) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final runes = line.runes.toList(growable: false);
      if (runes.length != 2) continue;
      final s = runes[0];
      final t = runes[1];
      s2t[s] = t;
      t2s[t] = s;
    }
    if (!_initialized) {
      _s2t = s2t;
      _t2s = t2s;
      _initialized = true;
    }
  }

  static bool hasChineseSimplified(String text) {
    for (var rune in text.runes) {
      if (_s2t.containsKey(rune)) {
        return true;
      }
    }
    return false;
  }

  static bool hasChineseTraditional(String text) {
    for (var rune in text.runes) {
      if (_t2s.containsKey(rune)) {
        return true;
      }
    }
    return false;
  }

  static String simplifiedToTraditional(String text) {
    var sb = StringBuffer();
    for (var rune in text.runes) {
      if (_s2t.containsKey(rune)) {
        sb.write(String.fromCharCodes([_s2t[rune]!]));
      } else {
        sb.write(String.fromCharCodes([rune]));
      }
    }
    return sb.toString();
  }

  static String traditionalToSimplified(String text) {
    var sb = StringBuffer();
    for (var rune in text.runes) {
      if (_t2s.containsKey(rune)) {
        sb.write(String.fromCharCodes([_t2s[rune]!]));
      } else {
        sb.write(String.fromCharCodes([rune]));
      }
    }
    return sb.toString();
  }
}