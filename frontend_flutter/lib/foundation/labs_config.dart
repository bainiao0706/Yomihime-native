import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local state manager for experimental (Labs) features.
///
/// The unlock flag is intentionally stored in device-local [SharedPreferences]
/// under [prefsKeyUnlocked] and must never be exported into or auto-enabled by
/// backup snapshots.
class LabsConfig extends ChangeNotifier {
  LabsConfig._();

  static final LabsConfig instance = LabsConfig._();

  static const String prefsKeyUnlocked = 'labs.unlocked';

  static const _downloaderKey = 'labs.localDownloader.v1';
  List<String>? _downloader;
  List<String>? get downloader => _unlocked ? _downloader : null;

  Future<void> saveDownloader(List<String> value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_unlocked) throw StateError('实验功能已关闭');
    if (!await prefs.setStringList(_downloaderKey, value)) {
      throw StateError('无法保存下载器设置');
    }
    if (!_unlocked) throw StateError('实验功能已关闭');
    _downloader = List.unmodifiable(value);
    notifyListeners();
  }

  bool _unlocked = false;
  bool _loaded = false;
  int _revision = 0;
  final List<Future<void> Function()> _resetHooks = <Future<void> Function()>[];

  bool get unlocked => _unlocked;
  bool get loaded => _loaded;

  /// Reads the persisted device-local unlock state from [SharedPreferences].
  ///
  /// Safe to call multiple times; notifies listeners only if [unlocked]
  /// changed as a result of this read.
  Future<void> load() async {
    final revisionAtStart = _revision;
    try {
      final prefs = await SharedPreferences.getInstance();
      final nextUnlocked = prefs.getBool(prefsKeyUnlocked) ?? false;
      if (_revision != revisionAtStart) {
        return;
      }
      final changed = _unlocked != nextUnlocked;
      final saved = prefs.getStringList(_downloaderKey);
      _downloader = nextUnlocked && saved != null && saved.length >= 2
          ? List.unmodifiable(saved)
          : null;
      _unlocked = nextUnlocked;
      _loaded = true;
      if (changed) {
        notifyListeners();
      }
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        'LabsConfig',
        'Failed to load $prefsKeyUnlocked: $e\n$s',
      );
      if (_revision == revisionAtStart) {
        _loaded = true;
      }
    }
  }

  /// Unlocks experimental features on this device.
  ///
  /// If already unlocked, returns immediately without repeating side effects.
  Future<void> unlock() async {
    if (_unlocked) {
      return;
    }
    final revision = ++_revision;
    _unlocked = true;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_revision == revision) {
        await prefs.setBool(prefsKeyUnlocked, true);
      }
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        'LabsConfig',
        'Failed to persist $prefsKeyUnlocked=true: $e\n$s',
      );
    }
    if (_revision == revision) {
      notifyListeners();
    }
  }

  /// Registers a callback invoked during [lockAndResetDefaults] to reset
  /// experimental settings to their safe defaults without deleting user files.
  ///
  /// Returns a callback that unregisters [hook].
  VoidCallback registerResetHook(Future<void> Function() hook) {
    if (!_resetHooks.contains(hook)) {
      _resetHooks.add(hook);
    }
    return () => unregisterResetHook(hook);
  }

  /// Unregisters a previously registered reset hook.
  void unregisterResetHook(Future<void> Function() hook) {
    _resetHooks.remove(hook);
  }

  /// Locks experimental features, persists `false`, runs all registered reset
  /// hooks and optional [onResetExperimental], and notifies listeners.
  ///
  /// Individual hook errors are caught and logged so locking always completes
  /// and user files are preserved.
  Future<void> lockAndResetDefaults({
    Future<void> Function()? onResetExperimental,
  }) async {
    final revision = ++_revision;
    _unlocked = false;
    _downloader = null;
    _loaded = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_revision == revision) {
        await prefs.setBool(prefsKeyUnlocked, false);
        await prefs.remove(_downloaderKey);
      }
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        'LabsConfig',
        'Failed to persist $prefsKeyUnlocked=false: $e\n$s',
      );
    }

    final hooks = List<Future<void> Function()>.of(_resetHooks);
    for (final hook in hooks) {
      try {
        await hook();
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          'LabsConfig',
          'Reset hook failed while locking Labs: $e\n$s',
        );
      }
    }

    if (onResetExperimental != null) {
      try {
        await onResetExperimental();
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          'LabsConfig',
          'onResetExperimental callback failed while locking Labs: $e\n$s',
        );
      }
    }

    if (_revision == revision) {
      notifyListeners();
    }
  }

  @visibleForTesting
  void resetForTesting({
    bool unlocked = false,
    bool loaded = true,
  }) {
    _revision++;
    _unlocked = unlocked;
    _loaded = loaded;
    _downloader = null;
    _resetHooks.clear();
  }
}
