import 'dart:async';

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

  static const _translationKey = 'labs.translationDelegation.v1';
  bool _translation = false;
  bool get translationDelegation => _unlocked && _translation;

  Future<void> setTranslationDelegation(bool enabled) async {
    if (!_unlocked) return;
    final epoch = _epoch;
    final revision = ++_revision;
    await _enqueueWrite(() async {
      if (!_unlocked || _epoch != epoch || _revision != revision) return;
      final prefs = await SharedPreferences.getInstance();
      if (!_unlocked || _epoch != epoch || _revision != revision) return;
      if (!await prefs.setBool(_translationKey, enabled)) {
        throw StateError('无法保存翻译委派设置');
      }
      if (!_unlocked || _epoch != epoch || _revision != revision) return;
      _translation = enabled;
      notifyListeners();
    });
  }

  static const _downloaderKey = 'labs.localDownloader.v1';
  List<String>? _downloader;
  List<String>? get downloader => _unlocked ? _downloader : null;

  Future<void> saveDownloader(List<String> value) async {
    if (!_unlocked) throw StateError('实验功能已关闭');
    final epoch = _epoch;
    ++_revision;
    final snapshot = List<String>.unmodifiable(value);
    await _enqueueWrite(() async {
      if (!_unlocked || _epoch != epoch) throw StateError('实验功能已关闭');
      final prefs = await SharedPreferences.getInstance();
      if (!_unlocked || _epoch != epoch) throw StateError('实验功能已关闭');
      if (!await prefs.setStringList(_downloaderKey, snapshot)) {
        throw StateError('无法保存下载器设置');
      }
      if (!_unlocked || _epoch != epoch) throw StateError('实验功能已关闭');
      _downloader = snapshot;
      notifyListeners();
    });
  }

  bool _unlocked = false;
  bool _loaded = false;
  int _revision = 0;
  int _epoch = 0;
  bool _isWriting = false;
  final List<Future<void> Function()> _pendingWrites =
      <Future<void> Function()>[];
  final List<Future<void> Function()> _resetHooks = <Future<void> Function()>[];

  Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();

    Future<void> run() async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      } finally {
        if (_pendingWrites.isNotEmpty) {
          final next = _pendingWrites.removeAt(0);
          unawaited(next());
        } else {
          _isWriting = false;
        }
      }
    }

    if (_isWriting) {
      _pendingWrites.add(run);
    } else {
      _isWriting = true;
      unawaited(run());
    }
    return completer.future;
  }

  bool get unlocked => _unlocked;
  bool get loaded => _loaded;

  /// Reads the persisted device-local unlock state from [SharedPreferences].
  ///
  /// Safe to call multiple times; notifies listeners only if state
  /// changed as a result of this read.
  Future<void> load() async {
    final epochAtStart = _epoch;
    final revisionAtStart = _revision;
    try {
      final prefs = await SharedPreferences.getInstance();
      final nextUnlocked = prefs.getBool(prefsKeyUnlocked) ?? false;
      if (_epoch != epochAtStart || _revision != revisionAtStart) {
        return;
      }
      final translation =
          nextUnlocked && (prefs.getBool(_translationKey) ?? false);
      final saved = prefs.getStringList(_downloaderKey);
      final nextDownloader = nextUnlocked && saved != null && saved.length >= 2
          ? List<String>.unmodifiable(saved)
          : null;
      final changed = _unlocked != nextUnlocked ||
          translation != _translation ||
          !listEquals(_downloader, nextDownloader);
      _translation = translation;
      _downloader = nextDownloader;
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
      if (_epoch == epochAtStart && _revision == revisionAtStart) {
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
    final epoch = _epoch;
    final revision = ++_revision;
    _unlocked = true;
    _loaded = true;
    await _enqueueWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_epoch == epoch && _revision == revision) {
          await prefs.setBool(prefsKeyUnlocked, true);
        }
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          'LabsConfig',
          'Failed to persist $prefsKeyUnlocked=true: $e\n$s',
        );
      }
    });
    if (_epoch == epoch && _revision == revision) {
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
    final epoch = ++_epoch;
    final revision = ++_revision;
    _unlocked = false;
    _translation = false;
    _downloader = null;
    _loaded = true;

    await _enqueueWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_epoch == epoch && _revision == revision) {
          await prefs.setBool(prefsKeyUnlocked, false);
          await prefs.remove(_downloaderKey);
          await prefs.remove(_translationKey);
        }
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          'LabsConfig',
          'Failed to persist $prefsKeyUnlocked=false: $e\n$s',
        );
      }
    });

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

    if (_epoch == epoch && _revision == revision) {
      notifyListeners();
    }
  }

  @visibleForTesting
  void resetForTesting({
    bool unlocked = false,
    bool loaded = true,
  }) {
    _epoch++;
    _revision++;
    _unlocked = unlocked;
    _loaded = loaded;
    _translation = false;
    _downloader = null;
    _isWriting = false;
    _pendingWrites.clear();
    _resetHooks.clear();
  }
}
