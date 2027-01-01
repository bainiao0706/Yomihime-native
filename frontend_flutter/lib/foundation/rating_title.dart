import 'package:unorm_dart/unorm_dart.dart' as unorm;
import '../utils/opencc.dart';

/// Keep original Japanese spelling for remote searches. Use script folding
/// for comparisons and Chinese queries only.
class RatingTitle {
  RatingTitle(String text) : original = unorm.nfkc(text).trim();
  final String original;
  static final _kana = RegExp(r'[\u3040-\u30ff]');
  static final _noise = RegExp(r'[^\p{L}\p{N}]', unicode: true);
  static String _simplify(String text) =>
      (OpenCC.initialized ? OpenCC.traditionalToSimplified(text) : text)
          .replaceAll('迴', '回');
  static String fold(String text) =>
      _simplify(unorm.nfkc(text)).toLowerCase().replaceAll(_noise, '');
  late final key = fold(original);
  late final query = _kana.hasMatch(original) ? original : _simplify(original);
  late final _parts = original
      .split(RegExp(r'[\s。！？!?、，,.;；:：|｜~～/【】「」\[\]()\-—]+'))
      .where((s) => fold(s).runes.length >= 2)
      .toList();
  late final _tokens = _parts.map(fold).toSet();
  late final _pairs = _bigrams(key);

  static Set<String> _bigrams(String text) {
    final chars = text.runes.toList();
    return {
      for (int i = 1; i < chars.length; i++)
        String.fromCharCodes([chars[i - 1], chars[i]])
    };
  }

  String? get keyword {
    if (_parts.isEmpty) return null;
    final first = _parts.first;
    final part =
        RegExp('[A-Za-z]').hasMatch(first) ? _parts.take(3).join(' ') : first;
    final shorter = String.fromCharCodes(part.runes.take(14));
    if (fold(shorter) == key || shorter.runes.length < 3) return null;
    return RatingTitle(shorter).query;
  }

  bool exact(Iterable<String> names) =>
      key.isNotEmpty && names.any((name) => fold(name) == key);

  // A partial match is useful for sorting, never proof of identity.
  double score(String name) {
    final value = fold(name);
    if (value.isEmpty || key.isEmpty) return 0;
    if (value == key) return 1;
    final other = _bigrams(value);
    final overlap = _pairs.intersection(other).length;
    final dice = 2 * overlap / (_pairs.length + other.length + 0.001);
    final coverage = _tokens.isEmpty
        ? 0.0
        : _tokens.where(value.contains).length / _tokens.length;
    final contained = value.contains(key) || key.contains(value);
    return (.65 * dice + .25 * coverage + (contained ? .32 : 0))
        .clamp(0.0, .99);
  }

  double best(Iterable<String> names) => names.fold<double>(0, (best, name) {
        final rank = score(name);
        return rank > best ? rank : best;
      });
}
