import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/appdata.dart';
import 'package:pica_comic/foundation/log.dart';

/// Loads and owns the render-time image enhancement [ui.FragmentShader].
///
/// The shader is compiled once, lazily, and reused for every painted frame.
/// If compilation fails (e.g. an old Android device without a working Vulkan
/// backend) the enhancer permanently disables itself and callers fall back to
/// drawing the original image unchanged — the reader must never break because
/// of this optional effect.
class ImageEnhanceShader {
  ImageEnhanceShader._();

  static final ImageEnhanceShader instance = ImageEnhanceShader._();

  /// Upper bound for the user-facing enhancement strength.
  static const double maxStrength = 10.0;
  static const int maxCustomPresets = 12;

  static const enabledSettingIndex = 107;
  static const strengthSettingIndex = 108;
  static const claritySettingIndex = 109;
  static const contrastSettingIndex = 110;
  static const vibranceSettingIndex = 111;
  static const denoiseSettingIndex = 141;
  static const gammaSettingIndex = 142;
  static const customPresetsSettingIndex = 143;

  // Only committed adjustments should reprocess full-size reader images.
  final revision = ValueNotifier<int>(0);

  ui.FragmentProgram? _program;

  /// `null` = not attempted yet, `true`/`false` = compile result.
  bool? _available;
  Future<void>? _preloadFuture;

  bool get isAvailable => _available == true;

  /// Safely grows [appdata.settings] before writing [index].
  static void writeSetting(int index, String value) {
    while (appdata.settings.length <= index) {
      final i = appdata.settings.length;
      appdata.settings.add(
        i == customPresetsSettingIndex ? '' : '0',
      );
    }
    appdata.settings[index] = value;
  }

  /// Whether the effect should be applied right now: the asset compiled
  /// successfully and the user enabled it.
  bool get isEnabled =>
      isAvailable &&
      appdata.settings.length > enabledSettingIndex &&
      appdata.settings[enabledSettingIndex] == '1';

  double _setting(int index, double fallback) {
    if (appdata.settings.length <= index) return fallback;
    final value = double.tryParse(appdata.settings[index]);
    return value != null && value.isFinite ? value : fallback;
  }

  /// Current strength from settings, clamped to [0, maxStrength].
  double get strength => _setting(strengthSettingIndex, 0.5).clamp(
        0.0,
        maxStrength,
      );

  /// Level-stretch (contrast) amount, clamped to [0, 1].
  double get contrast => _setting(contrastSettingIndex, 0.0).clamp(0.0, 1.0);

  /// Clarity (mid-radius local contrast) amount, clamped to [0, 1].
  double get clarity => _setting(claritySettingIndex, 0.0).clamp(0.0, 1.0);

  /// Vibrance (colour-page saturation lift), clamped to [0, 1].
  double get vibrance => _setting(vibranceSettingIndex, 0.0).clamp(0.0, 1.0);

  /// Edge-preserving denoise amount, clamped to [0, 1].
  double get denoise => _setting(denoiseSettingIndex, 0.0).clamp(0.0, 1.0);

  /// Exposure / ink-density gamma shift, clamped to [-0.5, 0.5].
  double get gamma => _setting(gammaSettingIndex, 0.0).clamp(-0.5, 0.5);

  /// Normalized list of user-saved presets.
  /// Order of values: [strength, clarity, contrast, vibrance, denoise, gamma].
  List<({String name, List<double> values})> get customPresets {
    if (appdata.settings.length <= customPresetsSettingIndex) return const [];
    final raw = appdata.settings[customPresetsSettingIndex].trim();
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final result = <({String name, List<double> values})>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        final rawValues = item['values'];
        if (name.isEmpty || rawValues is! List || rawValues.length < 4) {
          continue;
        }
        double pick(int i, double min, double max) {
          if (i >= rawValues.length) return 0.0;
          final v = rawValues[i];
          final parsed = v is num ? v.toDouble() : double.tryParse('$v');
          if (parsed == null || !parsed.isFinite) return 0.0;
          return double.parse(parsed.clamp(min, max).toStringAsFixed(2));
        }

        result.add((
          name: name,
          values: [
            pick(0, 0.0, maxStrength),
            pick(1, 0.0, 1.0),
            pick(2, 0.0, 1.0),
            pick(3, 0.0, 1.0),
            pick(4, 0.0, 1.0),
            pick(5, -0.5, 0.5),
          ],
        ));
        if (result.length >= maxCustomPresets) break;
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  void _writeCustomPresets(List<({String name, List<double> values})> list) {
    final encoded = list.isEmpty
        ? ''
        : jsonEncode([
            for (final p in list.take(maxCustomPresets))
              {
                'name': p.name,
                'values': [
                  for (final v in p.values) double.parse(v.toStringAsFixed(2)),
                ],
              },
          ]);
    writeSetting(customPresetsSettingIndex, encoded);
  }

  void saveCustomPreset(String name, List<double> values) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    double norm(int i, double min, double max) {
      if (i >= values.length || !values[i].isFinite) return 0.0;
      return double.parse(values[i].clamp(min, max).toStringAsFixed(2));
    }

    final normalized = <double>[
      norm(0, 0.0, maxStrength),
      norm(1, 0.0, 1.0),
      norm(2, 0.0, 1.0),
      norm(3, 0.0, 1.0),
      norm(4, 0.0, 1.0),
      norm(5, -0.5, 0.5),
    ];
    final current = List<({String name, List<double> values})>.of(customPresets);
    final idx = current.indexWhere((p) => p.name == trimmed);
    if (idx >= 0) {
      current[idx] = (name: trimmed, values: normalized);
    } else {
      if (current.length >= maxCustomPresets) {
        current.removeAt(0);
      }
      current.add((name: trimmed, values: normalized));
    }
    _writeCustomPresets(current);
  }

  void deleteCustomPreset(String name) {
    final trimmed = name.trim();
    final current = customPresets.where((p) => p.name != trimmed).toList();
    _writeCustomPresets(current);
  }

  /// Compile the shader program. Safe to call multiple times; concurrent
  /// callers share the same in-flight future. Errors are swallowed and disable
  /// the feature.
  Future<void> preload() {
    if (_available != null) return Future.value();
    return _preloadFuture ??= _doPreload();
  }

  Future<void> _doPreload() async {
    try {
      _program = await ui.FragmentProgram.fromAsset(
        'shaders/image_enhance.frag',
      );
      _available = true;
    } catch (e, s) {
      _program = null;
      _available = false;
      Log.error("ImageEnhanceShader", "Failed to load shader: $e\n$s");
    } finally {
      _preloadFuture = null;
    }
  }

  /// Build a configured [ui.FragmentShader] for an image of [size], or `null`
  /// if the effect is unavailable/disabled.
  ui.FragmentShader? shaderFor(ui.Image image, {double? strengthOverride}) {
    if (!isEnabled || _program == null || image.width <= 0 || image.height <= 0) {
      return null;
    }
    final s = (strengthOverride ?? strength).clamp(0.0, maxStrength);
    final cl = clarity;
    final c = contrast;
    final v = vibrance;
    final d = denoise;
    final g = gamma;
    // Nothing to do if every effect is at zero.
    if (s <= 0.0 &&
        cl <= 0.0 &&
        c <= 0.0 &&
        v <= 0.0 &&
        d <= 0.0 &&
        g.abs() <= 0.001) {
      return null;
    }
    final shader = _program!.fragmentShader();
    try {
      // Uniform layout must match image_enhance.frag:
      //   uSize (vec2 -> 0,1), uStrength (2), uClarity (3), uContrast (4),
      //   uVibrance (5), uDenoise (6), uGamma (7), uTexture (sampler 0)
      shader.setFloat(0, image.width.toDouble());
      shader.setFloat(1, image.height.toDouble());
      shader.setFloat(2, s);
      shader.setFloat(3, cl);
      shader.setFloat(4, c);
      shader.setFloat(5, v);
      shader.setFloat(6, d);
      shader.setFloat(7, g);
      shader.setImageSampler(0, image);
      return shader;
    } catch (_) {
      shader.dispose();
      rethrow;
    }
  }
}

/// Convenience wrapper used by callers that just want a notifier-free check.
bool readerImageEnhanceEnabled() => ImageEnhanceShader.instance.isEnabled;
