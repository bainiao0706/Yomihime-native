import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:window_manager/window_manager.dart';
import '../embedded/bookshelf.dart';
import '../foundation/comic_source/comic_source.dart';
import '../suwayomi/suwayomi_service.dart';
import '../suwayomi/xbox_gamepad_service.dart';

const _kTitleBarHeight = 36.0;

class WindowFrameController extends InheritedWidget {
  /// Whether the window frame is hidden.
  final bool isWindowFrameHidden;

  /// Sets the visibility of the window frame.
  final void Function(bool) setWindowFrame;

  /// Adds a listener that will be called when close button is clicked.
  /// The listener should return `true` to allow the window to be closed.
  final void Function(WindowCloseListener listener) addCloseListener;

  /// Removes a close listener.
  final void Function(WindowCloseListener listener) removeCloseListener;

  const WindowFrameController._create({
    required this.isWindowFrameHidden,
    required this.setWindowFrame,
    required this.addCloseListener,
    required this.removeCloseListener,
    required super.child,
  });

  @override
  bool updateShouldNotify(covariant InheritedWidget oldWidget) {
    return false;
  }
}

class WindowFrame extends StatefulWidget {
  const WindowFrame(this.child, {super.key});

  final Widget child;

  @override
  State<WindowFrame> createState() => _WindowFrameState();

  static WindowFrameController of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<WindowFrameController>()!;
  }
}

typedef WindowCloseListener = bool Function();

class _WindowFrameState extends State<WindowFrame> with WindowListener {
  bool isWindowFrameHidden = false;
  bool useDarkTheme = false;
  bool _closing = false;
  bool _confirmingClose = false;
  var closeListeners = <WindowCloseListener>[];

  @override
  void initState() {
    super.initState();
    if (App.isDesktop) {
      windowManager.addListener(this);
      windowManager.setPreventClose(true);
      if (App.isWindows) {
        XboxGamepadService.instance.console.addListener(_consoleChanged);
        if (XboxGamepadService.instance.console.value) _consoleChanged();
      }
    }
  }

  @override
  void dispose() {
    _consoleScreenDebounce?.cancel();
    _consoleScreenDebounce = null;
    if (App.isDesktop) {
      if (App.isWindows) {
        XboxGamepadService.instance.console.removeListener(_consoleChanged);
      }
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  void onWindowClose() {
    _onClose();
  }

  static const _nativeFullScreenChannel =
      MethodChannel('pica_comic/full_screen');
  Timer? _consoleScreenDebounce;
  Future<void> _screenChange = Future.value();
  bool _consoleOwnsScreen = false;
  bool _restoreMaximized = false;
  Rect? _restoreBounds;

  void _consoleChanged() {
    final enabled = XboxGamepadService.instance.console.value;
    if (mounted &&
        isWindowFrameHidden != enabled &&
        (enabled || _consoleOwnsScreen)) {
      setWindowFrame(!enabled);
    }
    _consoleScreenDebounce?.cancel();
    _consoleScreenDebounce = Timer(
      const Duration(milliseconds: 100),
      _syncConsoleFullScreen,
    );
  }

  void _syncConsoleFullScreen() {
    _screenChange = _screenChange.then((_) async {
      if (!mounted || _closing) return;
      final enabled = XboxGamepadService.instance.console.value;
      final useNativeWin32 =
          App.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');
      try {
        if (useNativeWin32) {
          if (enabled && !_consoleOwnsScreen) {
            WindowPlacement.paused = true;
            XboxGamepadService.instance.fullscreenTransitioning.value = true;
            final alreadyFull = (await _nativeFullScreenChannel
                        .invokeMethod<bool>('get')
                        .timeout(const Duration(seconds: 2)) ==
                    true) ||
                await windowManager
                    .isFullScreen()
                    .timeout(const Duration(seconds: 2));
            if (alreadyFull) {
              _consoleOwnsScreen = false;
              if (mounted) setWindowFrame(false);
              return;
            }
            if (!mounted ||
                _closing ||
                !XboxGamepadService.instance.console.value) {
              return;
            }
            await _nativeFullScreenChannel
                .invokeMethod<void>('set', true)
                .timeout(const Duration(seconds: 2));
            _consoleOwnsScreen = true;
            if (mounted) setWindowFrame(false);
            await Future<void>.delayed(const Duration(milliseconds: 180));
          } else if (!enabled && _consoleOwnsScreen) {
            WindowPlacement.paused = true;
            XboxGamepadService.instance.fullscreenTransitioning.value = true;
            await _nativeFullScreenChannel
                .invokeMethod<void>('set', false)
                .timeout(const Duration(seconds: 2));
            _consoleOwnsScreen = false;
            if (mounted) setWindowFrame(true);
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          return;
        }
        if (enabled && !_consoleOwnsScreen) {
          WindowPlacement.paused = true;
          XboxGamepadService.instance.fullscreenTransitioning.value = true;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (!mounted ||
              _closing ||
              !XboxGamepadService.instance.console.value) {
            return;
          }
          final alreadyFull = await windowManager
              .isFullScreen()
              .timeout(const Duration(seconds: 3));
          if (alreadyFull) {
            _consoleOwnsScreen = true;
            if (mounted) setWindowFrame(false);
            return;
          }
          _restoreMaximized = await windowManager
              .isMaximized()
              .timeout(const Duration(seconds: 3));
          _restoreBounds = _restoreMaximized
              ? null
              : await windowManager
                  .getBounds()
                  .timeout(const Duration(seconds: 3));
          if (!mounted ||
              _closing ||
              !XboxGamepadService.instance.console.value) {
            return;
          }
          await windowManager
              .setFullScreen(true)
              .timeout(const Duration(seconds: 3));
          _consoleOwnsScreen = true;
          if (mounted) setWindowFrame(false);
          await Future<void>.delayed(const Duration(milliseconds: 220));
        } else if (!enabled && _consoleOwnsScreen) {
          WindowPlacement.paused = true;
          XboxGamepadService.instance.fullscreenTransitioning.value = true;
          await windowManager
              .setFullScreen(false)
              .timeout(const Duration(seconds: 3));
          _consoleOwnsScreen = false;
          if (mounted) setWindowFrame(true);
          await Future<void>.delayed(const Duration(milliseconds: 40));
          if (!mounted ||
              _closing ||
              XboxGamepadService.instance.console.value) {
            return;
          }
          if (_restoreMaximized) {
            final isMax = await windowManager
                .isMaximized()
                .timeout(const Duration(seconds: 3));
            if (!isMax) {
              await windowManager
                  .maximize()
                  .timeout(const Duration(seconds: 3));
            }
          } else if (_restoreBounds != null) {
            await windowManager
                .setBounds(_restoreBounds!)
                .timeout(const Duration(seconds: 3));
          }
        }
      } finally {
        WindowPlacement.paused = _consoleOwnsScreen;
        XboxGamepadService.instance.fullscreenTransitioning.value = false;
      }
    }).catchError((Object error) {
      debugPrint('Gamepad fullscreen failed: $error');
    });
  }

  /// Sets the visibility of the window frame.
  void setWindowFrame(bool show) {
    setState(() {
      isWindowFrameHidden = !show;
    });
  }

  /// Adds a listener that will be called when close button is clicked.
  /// The listener should return `true` to allow the window to be closed.
  void addCloseListener(WindowCloseListener listener) {
    closeListeners.add(listener);
  }

  /// Removes a close listener.
  void removeCloseListener(WindowCloseListener listener) {
    closeListeners.remove(listener);
  }

  Future<void> _onClose() async {
    if (_closing || _confirmingClose) return;
    for (var listener in closeListeners) {
      if (!listener()) {
        return;
      }
    }
    final locked = SuwayomiService.instance.appLockEnabled &&
        !SuwayomiService.instance.appUnlocked;
    if (hasActiveEmbeddedDownloads() && !locked) {
      final dialogContext = App.navigatorKey.currentContext ??
          App.mainNavigatorKey?.currentContext;
      if (dialogContext != null) {
        _confirmingClose = true;
        bool? confirmClose;
        try {
          confirmClose = await showDialog<bool>(
            context: dialogContext,
            builder: (ctx) => AlertDialog(
              title: const Text('仍有下载任务进行中'),
              content: const Text('当前仍有正在下载或排队中的章节，退出将取消这些任务。确定要退出吗？'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('退出'),
                ),
              ],
            ),
          );
        } finally {
          _confirmingClose = false;
        }
        if (confirmClose != true) return;
      }
    }
    _closing = true;
    _consoleScreenDebounce?.cancel();
    _consoleScreenDebounce = null;
    WindowPlacement.timer?.cancel();
    WindowPlacement.timer = null;
    WindowPlacement._writeDebounce?.cancel();
    WindowPlacement._writeDebounce = null;
    try {
      XboxGamepadService.instance.stop();
    } catch (_) {}
    try {
      await disposeEmbeddedLibrary().timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (!SuwayomiService.instance.isEmbeddedMode) {
      try {
        await SuwayomiService.instance.processManager
            .stop()
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    if (App.isDesktop) {
      try {
        await windowManager.setPreventClose(false);
        await windowManager.close();
      } catch (_) {
        try {
          await windowManager.destroy();
        } catch (_) {}
      }
      return;
    }
    exit(0);
  }

  @override
  Widget build(BuildContext context) {
    if (App.isMobile) return widget.child;

    final parentMq = MediaQuery.of(context);
    // Keep the Column + Expanded structure stable when toggling the title bar
    // so overlays (GamepadOverlay, PadWelcome, Navigator) are never torn down
    // and remounted during fullscreen/hot-switch transitions.
    Widget body = Column(
      children: [
        if (!isWindowFrameHidden)
          Material(
            color: useDarkTheme
                ? Colors.black
                : Theme.of(context).colorScheme.surface,
            child: Theme(
              data: Theme.of(context).copyWith(
                brightness: useDarkTheme ? Brightness.dark : null,
              ),
              child: Builder(builder: (context) {
                return Container(
                  height: _kTitleBarHeight,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: Theme.of(context)
                            .colorScheme
                            .outlineVariant
                            .withValues(alpha: 0.6),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (App.isMacOS)
                        const DragToMoveArea(
                          child: SizedBox(
                            height: double.infinity,
                            width: 16,
                          ),
                        ).paddingRight(52)
                      else
                        const SizedBox(width: 4),
                      Expanded(
                        child: DragToMoveArea(
                          child: Row(
                            children: [
                              if (!App.isMacOS) ...[
                                const SizedBox(width: 4),
                                const Image(
                                  image:
                                      AssetImage('images/app_icon_no_bg.png'),
                                  width: 18,
                                  height: 18,
                                  filterQuality: FilterQuality.medium,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Flexible(
                                child: Text(
                                  'Yomihime',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: (useDarkTheme ||
                                            context.brightness ==
                                                Brightness.dark)
                                        ? Colors.white
                                        : Colors.black,
                                  ),
                                ),
                              ),
                            ],
                          )
                              .toAlign(Alignment.centerLeft)
                              .paddingLeft(App.isMacOS ? 29 : 0),
                        ),
                      ),
                      if (kDebugMode)
                        const TextButton(
                          onPressed: debug,
                          child: Text('Debug'),
                        ),
                      if (!App.isMacOS)
                        _WindowButtons(
                          onClose: _onClose,
                        )
                    ],
                  ),
                );
              }),
            ),
          ),
        Expanded(
          key: const ValueKey('window-frame-body'),
          child: ClipRect(
            child: MediaQuery(
              data: isWindowFrameHidden
                  ? parentMq
                  : parentMq.copyWith(
                      padding: parentMq.padding.copyWith(top: 0),
                      viewPadding: parentMq.viewPadding.copyWith(top: 0),
                    ),
              child: widget.child,
            ),
          ),
        ),
      ],
    );

    if (App.isLinux) {
      body = VirtualWindowFrame(child: body);
    }

    return WindowFrameController._create(
      isWindowFrameHidden: isWindowFrameHidden,
      setWindowFrame: setWindowFrame,
      addCloseListener: addCloseListener,
      removeCloseListener: removeCloseListener,
      child: body,
    );
  }
}

class _WindowButtons extends StatefulWidget {
  const _WindowButtons({required this.onClose});

  final void Function() onClose;

  @override
  State<_WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<_WindowButtons> with WindowListener {
  bool isMaximized = false;

  @override
  void initState() {
    windowManager.addListener(this);
    _updateState();
    Future.delayed(const Duration(milliseconds: 200), _updateState);
    super.initState();
  }

  void _updateState() {
    windowManager.isMaximized().then((value) {
      if (mounted && isMaximized != value) {
        setState(() {
          isMaximized = value;
        });
      }
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    if (!mounted) return;
    setState(() {
      isMaximized = true;
    });
    super.onWindowMaximize();
  }

  @override
  void onWindowUnmaximize() {
    if (!mounted) return;
    setState(() {
      isMaximized = false;
    });
    super.onWindowUnmaximize();
  }

  @override
  void onWindowEnterFullScreen() {}

  @override
  void onWindowLeaveFullScreen() {
    _updateState();
    Future.delayed(const Duration(milliseconds: 300), _updateState);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = dark ? Colors.white : Colors.black;
    final hoverColor = dark ? Colors.white30 : Colors.black12;

    return SizedBox(
      width: 138,
      height: _kTitleBarHeight,
      child: Row(
        children: [
          WindowButton(
            icon: MinimizeIcon(color: color),
            hoverColor: hoverColor,
            onPressed: () async {
              bool isMinimized = await windowManager.isMinimized();
              if (isMinimized) {
                windowManager.restore();
              } else {
                windowManager.minimize();
              }
            },
          ),
          if (isMaximized)
            WindowButton(
              icon: RestoreIcon(
                color: color,
              ),
              hoverColor: hoverColor,
              onPressed: () {
                windowManager.unmaximize();
                setState(() {
                  isMaximized = false;
                });
              },
            )
          else
            WindowButton(
              icon: MaximizeIcon(
                color: color,
              ),
              hoverColor: hoverColor,
              onPressed: () {
                windowManager.maximize();
                setState(() {
                  isMaximized = true;
                });
              },
            ),
          WindowButton(
            icon: CloseIcon(
              color: color,
            ),
            hoverIcon: CloseIcon(
              color: !dark ? Colors.white : Colors.black,
            ),
            hoverColor: Colors.red,
            onPressed: widget.onClose,
          )
        ],
      ),
    );
  }
}

class WindowButton extends StatefulWidget {
  const WindowButton(
      {required this.icon,
      required this.onPressed,
      required this.hoverColor,
      this.hoverIcon,
      super.key});

  final Widget icon;

  final void Function() onPressed;

  final Color hoverColor;

  final Widget? hoverIcon;

  @override
  State<WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<WindowButton> {
  bool isHovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (event) => setState(() {
        isHovering = true;
      }),
      onExit: (event) => setState(() {
        isHovering = false;
      }),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Container(
          width: 46,
          height: double.infinity,
          decoration:
              BoxDecoration(color: isHovering ? widget.hoverColor : null),
          child: isHovering ? widget.hoverIcon ?? widget.icon : widget.icon,
        ),
      ),
    );
  }
}

/// Close
class CloseIcon extends StatelessWidget {
  final Color color;

  const CloseIcon({super.key, required this.color});

  @override
  Widget build(BuildContext context) => _AlignedPaint(_ClosePainter(color));
}

class _ClosePainter extends _IconPainter {
  _ClosePainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    Paint p = getPaint(color, true);
    canvas.drawLine(const Offset(0, 0), Offset(size.width, size.height), p);
    canvas.drawLine(Offset(0, size.height), Offset(size.width, 0), p);
  }
}

/// Maximize
class MaximizeIcon extends StatelessWidget {
  final Color color;

  const MaximizeIcon({super.key, required this.color});

  @override
  Widget build(BuildContext context) => _AlignedPaint(_MaximizePainter(color));
}

class _MaximizePainter extends _IconPainter {
  _MaximizePainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    Paint p = getPaint(color);
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width - 1, size.height - 1), p);
  }
}

/// Restore
class RestoreIcon extends StatelessWidget {
  final Color color;

  const RestoreIcon({
    super.key,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => _AlignedPaint(_RestorePainter(color));
}

class _RestorePainter extends _IconPainter {
  _RestorePainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    Paint p = getPaint(color);
    canvas.drawRect(Rect.fromLTRB(0, 2, size.width - 2, size.height), p);
    canvas.drawLine(const Offset(2, 2), const Offset(2, 0), p);
    canvas.drawLine(const Offset(2, 0), Offset(size.width, 0), p);
    canvas.drawLine(
        Offset(size.width, 0), Offset(size.width, size.height - 2), p);
    canvas.drawLine(Offset(size.width, size.height - 2),
        Offset(size.width - 2, size.height - 2), p);
  }
}

/// Minimize
class MinimizeIcon extends StatelessWidget {
  final Color color;

  const MinimizeIcon({super.key, required this.color});

  @override
  Widget build(BuildContext context) => _AlignedPaint(_MinimizePainter(color));
}

class _MinimizePainter extends _IconPainter {
  _MinimizePainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    Paint p = getPaint(color);
    canvas.drawLine(
        Offset(0, size.height / 2), Offset(size.width, size.height / 2), p);
  }
}

/// Helpers
abstract class _IconPainter extends CustomPainter {
  _IconPainter(this.color);

  final Color color;

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _AlignedPaint extends StatelessWidget {
  const _AlignedPaint(this.painter);

  final CustomPainter painter;

  @override
  Widget build(BuildContext context) {
    return Align(
        alignment: Alignment.center,
        child: CustomPaint(size: const Size(10, 10), painter: painter));
  }
}

Paint getPaint(Color color, [bool isAntiAlias = false]) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..isAntiAlias = isAntiAlias
  ..strokeWidth = 1;

class WindowPlacement {
  final Rect rect;

  final bool isMaximized;

  const WindowPlacement(this.rect, this.isMaximized);

  Future<void> applyToWindow() async {
    if (validate(rect)) {
      await windowManager.setBounds(rect);
    } else {
      await windowManager.setBounds(defaultPlacement.rect);
      await windowManager.center();
    }

    if (isMaximized) {
      await windowManager.maximize();
    }
  }

  Future<void> writeToFile() async {
    final targetPath = "${App.dataPath}/window_placement";
    final tempFile = File("$targetPath.tmp");
    try {
      final dir = Directory(App.dataPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      await tempFile.writeAsString(
        jsonEncode({
          'width': rect.width,
          'height': rect.height,
          'x': rect.topLeft.dx,
          'y': rect.topLeft.dy,
          'isMaximized': isMaximized
        }),
        flush: true,
      );
      final targetFile = File(targetPath);
      File? backupFile;
      if (Platform.isWindows && await targetFile.exists()) {
        backupFile = File("$targetPath.bak");
        if (await backupFile.exists()) {
          await backupFile.delete();
        }
        await targetFile.rename(backupFile.path);
      }
      try {
        await tempFile.rename(targetPath);
      } catch (_) {
        if (backupFile != null && await backupFile.exists()) {
          await backupFile.rename(targetPath);
        }
        rethrow;
      }
      if (backupFile != null && await backupFile.exists()) {
        try {
          await backupFile.delete();
        } catch (_) {}
      }
    } catch (_) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      // Ignore transient disk errors while persisting window placement.
    }
  }

  static Future<WindowPlacement> loadFromFile() async {
    try {
      var file = File("${App.dataPath}/window_placement");
      if (!file.existsSync()) {
        return defaultPlacement;
      }
      var json = jsonDecode(await file.readAsString());
      var rect = Rect.fromLTWH(
        (json['x'] as num).toDouble(),
        (json['y'] as num).toDouble(),
        (json['width'] as num).toDouble(),
        (json['height'] as num).toDouble(),
      );
      if (!validate(rect)) {
        return defaultPlacement;
      }
      return WindowPlacement(rect, json['isMaximized'] == true);
    } catch (e) {
      return defaultPlacement;
    }
  }

  static Rect? lastValidRect;

  static Future<WindowPlacement> get current async {
    var rect = await windowManager.getBounds();
    if (validate(rect)) {
      lastValidRect = rect;
    } else {
      rect = lastValidRect ?? defaultPlacement.rect;
    }
    var isMaximized = await windowManager.isMaximized();
    return WindowPlacement(rect, isMaximized);
  }

  static const defaultPlacement =
      WindowPlacement(Rect.fromLTWH(10, 10, 900, 600), false);

  static WindowPlacement cache = defaultPlacement;

  static Timer? timer;

  static Timer? _writeDebounce;

  static bool _updating = false;

  static bool paused = false;

  static void loop() async {
    timer ??= Timer.periodic(const Duration(milliseconds: 100), (timer) async {
      if (_updating || paused) return;
      _updating = true;
      try {
        var placement = await WindowPlacement.current;
        if (placement.rect != cache.rect ||
            placement.isMaximized != cache.isMaximized) {
          cache = placement;
          _writeDebounce?.cancel();
          _writeDebounce = Timer(const Duration(milliseconds: 500), () {
            unawaited(cache.writeToFile());
          });
        }
      } catch (_) {
        // Ignore transient windowManager errors during shutdown.
      } finally {
        _updating = false;
      }
    });
  }

  static bool validate(Rect rect) {
    return rect.topLeft.dx.isFinite &&
        rect.topLeft.dy.isFinite &&
        rect.width.isFinite &&
        rect.height.isFinite &&
        rect.width >= 400 &&
        rect.height >= 300;
  }
}

class VirtualWindowFrame extends StatefulWidget {
  const VirtualWindowFrame({
    super.key,
    required this.child,
  });

  /// The [child] contained by the VirtualWindowFrame.
  final Widget child;

  @override
  State<StatefulWidget> createState() => _VirtualWindowFrameState();
}

class _VirtualWindowFrameState extends State<VirtualWindowFrame>
    with WindowListener {
  bool _isFocused = true;
  bool _isMaximized = false;
  bool _isFullScreen = false;

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Widget _buildVirtualWindowFrame(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_isMaximized ? 0 : 8),
        color: Colors.transparent,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: _isFocused ? 0.4 : 0.2),
            blurRadius: 4,
          )
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: widget.child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DragToResizeArea(
      enableResizeEdges: (_isMaximized || _isFullScreen) ? [] : null,
      child: Padding(
        padding: EdgeInsets.all(_isMaximized ? 0 : 4),
        child: _buildVirtualWindowFrame(context),
      ),
    );
  }

  @override
  void onWindowFocus() {
    if (!mounted) return;
    setState(() {
      _isFocused = true;
    });
  }

  @override
  void onWindowBlur() {
    if (!mounted) return;
    setState(() {
      _isFocused = false;
    });
  }

  @override
  void onWindowMaximize() {
    if (!mounted) return;
    setState(() {
      _isMaximized = true;
    });
  }

  @override
  void onWindowUnmaximize() {
    if (!mounted) return;
    setState(() {
      _isMaximized = false;
    });
  }

  @override
  void onWindowEnterFullScreen() {
    if (!mounted) return;
    setState(() {
      _isFullScreen = true;
    });
  }

  @override
  void onWindowLeaveFullScreen() {
    if (!mounted) return;
    setState(() {
      _isFullScreen = false;
    });
  }
}

// ignore: non_constant_identifier_names
TransitionBuilder VirtualWindowFrameInit() {
  return (_, Widget? child) {
    return VirtualWindowFrame(
      child: child ?? const SizedBox.shrink(),
    );
  };
}

void debug() {
  ComicSource.reload();
}
