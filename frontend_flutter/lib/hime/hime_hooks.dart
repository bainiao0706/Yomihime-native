import 'dart:async';
import '../suwayomi/suwayomi_service.dart';
import 'dart:collection';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/utils/translations.dart';

/// Extension points currently supported by the `.hime` plugin runtime.
const List<Map<String, String>> kSupportedExtensionPoints = <Map<String, String>>[
  <String, String>{
    'id': 'theme.appearance',
    'area': 'theme',
    'status': 'supported',
    'description':
        'Declarative background image, opacity, accent color, and optional font family (always rendered below AppLock and permission dialogs).',
  },
  <String, String>{
    'id': 'locale.translations',
    'area': 'i18n',
    'status': 'supported',
    'description':
        'Plugin translation bundles with fallback chain, RTL directionality, optional font family, and instant rollback when disabled or locked.',
  },
  <String, String>{
    'id': 'events.lifecycle',
    'area': 'events',
    'status': 'supported',
    'description':
        'Read-only versioned lifecycle event bus (shelf.opened, book.opened, reader.chapter_opened, reader.page_changed, download.completed, settings.opened).',
  },
  <String, String>{
    'id': 'settings.plugins_panel',
    'area': 'settings',
    'status': 'supported',
    'description':
        'Labs-gated plugin management panel and dynamic locale registration.',
  },
];

/// Extension points that are intentionally unsupported or not yet implemented.
const List<Map<String, String>> kUnsupportedExtensionPoints = <Map<String, String>>[
  <String, String>{
    'id': 'shelf.custom_ui',
    'area': 'shelf',
    'status': 'unsupported',
    'description': 'Custom bookshelf cards, tabs, or layout mutations are not supported.',
  },
  <String, String>{
    'id': 'detail.custom_ui',
    'area': 'detail',
    'status': 'unsupported',
    'description': 'Custom book detail sections, badges, or action buttons are not supported.',
  },
  <String, String>{
    'id': 'reader.custom_overlay',
    'area': 'reader',
    'status': 'unsupported',
    'description': 'Custom reader overlays, gestures, or rendering shaders are not supported.',
  },
  <String, String>{
    'id': 'download.interceptor',
    'area': 'download',
    'status': 'unsupported',
    'description': 'Intercepting or mutating download pipelines is not supported.',
  },
  <String, String>{
    'id': 'security.applock_override',
    'area': 'security',
    'status': 'permanently_unsupported',
    'description':
        'Plugins can never cover, intercept, or bypass AppLock overlays or permission dialogs.',
  },
  <String, String>{
    'id': 'runtime.arbitrary_code',
    'area': 'runtime',
    'status': 'permanently_unsupported',
    'description': 'Arbitrary native, Dart, or JS code execution is not supported.',
  },
];

/// Immutable, versioned lifecycle event emitted on [HimeEventBus].
class HimeEvent {
  HimeEvent({
    required this.type,
    Map<String, Object?> payload = const <String, Object?>{},
    DateTime? timestamp,
    this.version = currentVersion,
  })  : payload = Map<String, Object?>.unmodifiable(payload),
        timestamp = timestamp ?? DateTime.now().toUtc();

  static const int currentVersion = 1;

  final int version;
  final String type;
  final DateTime timestamp;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{
        'version': version,
        'type': type,
        'timestamp': timestamp.toIso8601String(),
        'payload': payload,
      };
}

/// Read-only versioned lifecycle event bus with a bounded ring buffer.
class HimeEventBus {
  HimeEventBus({this.maxEvents = defaultMaxEvents})
      : assert(maxEvents > 0, 'maxEvents must be positive');

  static const int defaultMaxEvents = 200;

  static const String shelfOpened = 'shelf.opened';
  static const String bookOpened = 'book.opened';
  static const String readerChapterOpened = 'reader.chapter_opened';
  static const String readerPageChanged = 'reader.page_changed';
  static const String downloadCompleted = 'download.completed';
  static const String settingsOpened = 'settings.opened';

  static const List<String> knownEventTypes = <String>[
    shelfOpened,
    bookOpened,
    readerChapterOpened,
    readerPageChanged,
    downloadCompleted,
    settingsOpened,
  ];

  static void emitAppEvent(String type) {
    if (!LabsConfig.instance.unlocked) return;
    final prefs = SuwayomiService.instance;
    if (prefs.incognitoMode || (prefs.appLockEnabled && !prefs.appUnlocked)) {
      return;
    }
    instance.emit(type);
  }

  static final HimeEventBus instance = HimeEventBus();

  final int maxEvents;
  final ListQueue<HimeEvent> _buffer = ListQueue<HimeEvent>();
  final StreamController<HimeEvent> _controller =
      StreamController<HimeEvent>.broadcast();

  Stream<HimeEvent> get stream => _controller.stream;

  int get bufferedCount => _buffer.length;

  /// Emits a read-only lifecycle event and stores it in the bounded ring buffer.
  void emit(
    String type, [
    Map<String, Object?> payload = const <String, Object?>{},
  ]) {
    final event = HimeEvent(type: type, payload: payload);
    if (_buffer.length >= maxEvents) {
      _buffer.removeFirst();
    }
    _buffer.addLast(event);
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }

  /// Returns up to [limit] most recent events in chronological order (oldest -> newest).
  List<HimeEvent> recentEvents({int limit = 50}) {
    if (limit <= 0 || _buffer.isEmpty) {
      return const <HimeEvent>[];
    }
    final all = _buffer.toList(growable: false);
    if (all.length <= limit) {
      return List<HimeEvent>.unmodifiable(all);
    }
    return List<HimeEvent>.unmodifiable(all.sublist(all.length - limit));
  }

  void clear() {
    _buffer.clear();
  }

  Future<void> dispose() async {
    _buffer.clear();
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

/// Bridges [HimeRegistry] and [LabsConfig] state into app-wide hooks
/// (translations, theme font/background activation).
class HimeHooks {
  HimeHooks._();

  static HimeRegistry? _registry;
  static LabsConfig? _labs;
  static VoidCallback? _listener;

  /// Attaches listeners to [registry] and [labs] and syncs translations immediately.
  static void attach({
    HimeRegistry? registry,
    LabsConfig? labs,
  }) {
    detach();
    final targetRegistry = registry ?? HimeRegistry.instance;
    final targetLabs = labs ?? LabsConfig.instance;
    _registry = targetRegistry;
    _labs = targetLabs;
    _listener = () => syncTranslations(
          registry: targetRegistry,
          labs: targetLabs,
        );
    targetRegistry.addListener(_listener!);
    targetLabs.addListener(_listener!);
    syncTranslations(registry: targetRegistry, labs: targetLabs);
  }

  /// Detaches any active listeners registered via [attach].
  static void detach() {
    final listener = _listener;
    if (listener != null) {
      _registry?.removeListener(listener);
      _labs?.removeListener(listener);
    }
    _listener = null;
    _registry = null;
    _labs = null;
  }

  /// Synchronizes active plugin locales into [AppTranslation].
  ///
  /// When Labs is locked, all plugin locales are immediately cleared so built-in
  /// translations are restored.
  static void syncTranslations({
    HimeRegistry? registry,
    LabsConfig? labs,
  }) {
    final targetLabs = labs ?? _labs ?? LabsConfig.instance;
    if (!targetLabs.unlocked) {
      HimeEventBus.instance.clear();
      AppTranslation.setPluginLocales(const <String, PluginLocaleBundle>{});
      return;
    }
    final targetRegistry = registry ?? _registry ?? HimeRegistry.instance;
    final activeLocales = targetRegistry.activeLocales;
    if (activeLocales.isEmpty) {
      AppTranslation.setPluginLocales(const <String, PluginLocaleBundle>{});
      return;
    }
    final bundles = <String, PluginLocaleBundle>{};
    for (final entry in activeLocales.entries) {
      final loc = entry.value;
      bundles[entry.key] = PluginLocaleBundle(
        code: loc.code,
        name: loc.name,
        fallback: loc.fallback,
        rtl: loc.rtl,
        fontFamily: loc.fontFamily,
        strings: loc.strings,
      );
    }
    AppTranslation.setPluginLocales(bundles);
  }

  /// Returns whether a plugin theme is currently active and Labs is unlocked.
  static bool isThemeActive({
    HimeRegistry? registry,
    LabsConfig? labs,
  }) {
    final targetLabs = labs ?? _labs ?? LabsConfig.instance;
    if (!targetLabs.unlocked) return false;
    final targetRegistry = registry ?? _registry ?? HimeRegistry.instance;
    return targetRegistry.activeTheme != null;
  }

  /// Returns an optional plugin font family when Labs is unlocked and an active
  /// theme or locale plugin specifies one.
  static String? activeFontFamily({
    HimeRegistry? registry,
    LabsConfig? labs,
    Locale? locale,
  }) {
    final targetLabs = labs ?? _labs ?? LabsConfig.instance;
    if (!targetLabs.unlocked) return null;
    final targetRegistry = registry ?? _registry ?? HimeRegistry.instance;
    final themeFont = targetRegistry.activeTheme?.fontFamily?.trim();
    if (themeFont != null && themeFont.isNotEmpty) {
      return themeFont;
    }
    return AppTranslation.pluginFontFamily(locale ?? App.locale);
  }
}

/// Renders an active `.hime` theme background image strictly behind [child].
///
/// Uses [IgnorePointer] so the background never steals input events, and
/// immediately returns [child] directly when Labs is locked, no theme is active,
/// or the image file is unavailable.
class HimeBackgroundLayer extends StatelessWidget {
  const HimeBackgroundLayer({
    super.key,
    required this.child,
    this.registry,
    this.labs,
  });

  final Widget child;
  final HimeRegistry? registry;
  final LabsConfig? labs;

  @override
  Widget build(BuildContext context) {
    final targetLabs = labs ?? LabsConfig.instance;
    final targetRegistry = registry ?? HimeRegistry.instance;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[targetLabs, targetRegistry]),
      builder: (context, _) {
        if (!targetLabs.unlocked) {
          return child;
        }
        final theme = targetRegistry.activeTheme;
        final bgPath = theme?.backgroundPath?.trim();
        if (theme == null || bgPath == null || bgPath.isEmpty) {
          return child;
        }
        final file = File(bgPath);
        if (!file.existsSync()) {
          return child;
        }
        final opacity = theme.opacity.clamp(0.0, 1.0).toDouble();
        return Stack(
          fit: StackFit.passthrough,
          children: <Widget>[
            Positioned.fill(
              child: IgnorePointer(
                ignoring: true,
                child: Opacity(
                  opacity: opacity,
                  child: Image.file(
                    file,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            child,
          ],
        );
      },
    );
  }
}
