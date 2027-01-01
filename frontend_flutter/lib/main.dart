import 'package:pica_comic/components/input_mode.dart';
import 'foundation/app_languages.dart';
import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:pica_comic/bean/dialog/dialog_helper.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/window_frame.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_page_route.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/platform_utils.dart';
import 'package:pica_comic/hime/hime_hooks.dart';
import 'package:pica_comic/hime/hime_manager_page.dart';
import 'package:pica_comic/hime/hime_registry.dart';
import 'package:pica_comic/init.dart';
import 'package:pica_comic/network/http_client.dart';
import 'package:pica_comic/pages/auth_page.dart';
import 'package:pica_comic/pages/welcome_page.dart';
import 'package:pica_comic/pages/main_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/suwayomi_privacy_advanced_pages.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/suwayomi/gamepad_overlay.dart';
import 'package:pica_comic/suwayomi/pad_route_tracker.dart';
import 'package:pica_comic/utils/block_screenshot.dart';
import 'package:pica_comic/utils/mouse_listener.dart';
import 'package:pica_comic/utils/ohos_device_info.dart';
import 'package:pica_comic/utils/android_widget.dart';
import 'package:pica_comic/utils/ohos_widget.dart';
import 'package:pica_comic/utils/android_first_use_manager.dart';
import 'package:pica_comic/utils/tags_translation.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:window_manager/window_manager.dart';

import 'components/components.dart';

void main(List<String> args) {
  if (runWebViewTitleBarWidget(args)) {
    return;
  }
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      await ImageEnhanceShader.instance.preload();
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        "Startup",
        "Failed to preload ImageEnhanceShader: $e\n$s",
      );
    }
    try {
      await LiquidGlassWidgets.initialize();
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.warning,
        "Startup",
        "Failed to initialize LiquidGlassWidgets: $e\n$s",
      );
    }
    try {
      await init();
      // Resolve app lock and privacy settings before rendering any books.
      await SuwayomiService.instance.init(preferencesOnly: true);
    } catch (e, s) {
      LogManager.addLog(
        LogLevel.error,
        "Startup",
        "Fatal initialization error: $e\n$s",
      );
      runApp(
        MaterialApp(
          title: 'Yomihime',
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SelectableText(
                  'Failed to initialize app:\n$e',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    await _initHimePluginsSafely();
    FlutterError.onError = (details) {
      LogManager.addLog(LogLevel.error, "Unhandled Exception",
          "${details.exception}\n${details.stack}");
    };

    setNetworkProxy();
    String? initialWidgetAction;
    if (PlatformUtils.isOhos) {
      try {
        await OhosWidgetService.instance.initialize();
        unawaited(HistoryManager().syncOhosWidgetHistory());
        initialWidgetAction = OhosWidgetService.instance.takePendingAction();
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          "Startup",
          "Failed to initialize OHOS widget bridge: $e\n$s",
        );
      }
    } else if (App.isAndroid) {
      try {
        await AndroidWidgetService.instance.initialize();
        unawaited(HistoryManager().syncOhosWidgetHistory());
        initialWidgetAction = AndroidWidgetService.instance.takePendingAction();
      } catch (e, s) {
        LogManager.addLog(
          LogLevel.warning,
          "Startup",
          "Failed to initialize Android widget bridge: $e\n$s",
        );
      }
    }
    runApp(MyApp(initialWidgetAction: initialWidgetAction));
    if (App.isDesktop) {
      unawaited(
        InputControlConfig.instance.load().then((_) {
          XboxGamepadService.instance.start();
        }),
      );
      await windowManager.ensureInitialized();
      windowManager.waitUntilReadyToShow().then((_) async {
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: App.isMacOS,
        );
        if (App.isLinux) {
          await windowManager.setBackgroundColor(Colors.transparent);
        }
        await windowManager.setMinimumSize(const Size(500, 600));
        if (!App.isLinux) {
          // https://github.com/leanflutter/window_manager/issues/460
          var placement = await WindowPlacement.loadFromFile();
          await placement.applyToWindow();
          await windowManager.show();
          WindowPlacement.loop();
        }
      });
    }
  }, (error, stack) {
    LogManager.addLog(LogLevel.error, "Unhandled Exception", "$error\n$stack");
  });
}

Future<void> _initHimePluginsSafely() async {
  try {
    await LabsConfig.instance.load();
  } catch (e, s) {
    LogManager.addLog(
      LogLevel.warning,
      "HimeInit",
      "Failed to load LabsConfig: $e\n$s",
    );
  }
  try {
    await HimeRegistry.instance.load();
  } catch (e, s) {
    LogManager.addLog(
      LogLevel.warning,
      "HimeInit",
      "Failed to load HimeRegistry: $e\n$s",
    );
  }
  try {
    HimeHooks.attach();
  } catch (e, s) {
    LogManager.addLog(
      LogLevel.warning,
      "HimeInit",
      "Failed to attach HimeHooks: $e\n$s",
    );
  }
  try {
    registerHimePluginsPanel();
  } catch (e, s) {
    LogManager.addLog(
      LogLevel.warning,
      "HimeInit",
      "Failed to register Hime plugins panel: $e\n$s",
    );
  }
}

class _CustomScrollBehavior extends MaterialScrollBehavior {
  const _CustomScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.initialWidgetAction});

  static void Function()? updater;

  final String? initialWidgetAction;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  DateTime time = DateTime.fromMillisecondsSinceEpoch(0);

  bool forceRebuild = false;

  bool get enableLiquidGlassUi =>
      appdata.settings.length > 103 && appdata.settings[103] == "1";

  OverlayEntry? hideContentOverlay;
  late String? _initialWidgetAction;

  void hideContent() {
    if (hideContentOverlay != null) return;
    final overlay = App.navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    final entry = OverlayEntry(
      builder: (context) => Container(
        width: MediaQuery.of(context).size.width,
        height: MediaQuery.of(context).size.height,
        color: Theme.of(context).colorScheme.surface,
      ),
    );
    overlay.insert(entry);
    hideContentOverlay = entry;
  }

  void showContent() {
    final entry = hideContentOverlay;
    hideContentOverlay = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 安全检查settings数组
    bool enableAuth = false;
    try {
      enableAuth =
          appdata.settings.length > 13 ? appdata.settings[13] == "1" : false;
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp.didChangeAppLifecycleState",
          "Error checking auth settings: $e");
      enableAuth = false;
    }

    if (App.isAndroid) {
      try {
        bool highRefreshRate =
            appdata.settings.length > 38 ? appdata.settings[38] == "1" : false;
        if (highRefreshRate) {
          FlutterDisplayMode.setHighRefreshRate();
        }
      } catch (e) {
        LogManager.addLog(LogLevel.error, "MyApp.didChangeAppLifecycleState",
            "Error checking refresh rate settings: $e");
      }
    }

    setNetworkProxy();
    scheduleMicrotask(() {
      final service = SuwayomiService.instance;
      final background = state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused;
      if (background && service.appLockEnabled && service.appUnlocked) {
        service.lockAppNow();
      }
      if (state == AppLifecycleState.hidden && enableAuth) {
        final context = App.globalContext;
        if (!AuthPage.lock && enableAuth && context != null) {
          AuthPage.initial = false;
          AuthPage.lock = true;
          App.to(context, () => const AuthPage());
        }
      }

      if ((state == AppLifecycleState.inactive || background) &&
          (enableAuth || service.appLockEnabled)) {
        hideContent();
      } else if (state == AppLifecycleState.resumed) {
        showContent();
      }
    });
  }

  @override
  void initState() {
    _initialWidgetAction = widget.initialWidgetAction;
    MyApp.updater = () {
      if (mounted) {
        setState(() => forceRebuild = true);
      }
    };
    time = DateTime.now();
    TagsTranslation.readData();

    // 安全检查Android高刷新率设置
    if (App.isAndroid) {
      try {
        bool highRefreshRate =
            appdata.settings.length > 38 ? appdata.settings[38] == "1" : false;
        if (highRefreshRate) {
          FlutterDisplayMode.setHighRefreshRate();
        }
      } catch (e) {
        LogManager.addLog(LogLevel.error, "MyApp.initState",
            "Error setting high refresh rate: $e");
      }
    }

    listenMouseSideButtonToBack();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (App.isAndroid || App.isIOS) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else if (OhosDeviceInfoBridge.shouldLockAppPortrait) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    } else if (PlatformUtils.isOhos) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    WidgetsBinding.instance.addObserver(this);
    LabsConfig.instance.addListener(_onHimeStateChanged);
    HimeRegistry.instance.addListener(_onHimeStateChanged);
    notifications.init();

    // 安全检查截图阻止设置
    try {
      bool shouldBlockScreenshot =
          appdata.settings.length > 12 ? appdata.settings[12] == "1" : false;
      if (shouldBlockScreenshot) {
        blockScreenshot();
      }
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp.initState",
          "Error setting screenshot block: $e");
    }

    final imageCache = PaintingBinding.instance.imageCache;
    if (App.isDesktop) {
      imageCache.maximumSizeBytes = 256 * 1024 * 1024;
      imageCache.maximumSize = 500;
    } else {
      imageCache.maximumSizeBytes = 200 * 1024 * 1024;
    }
    super.initState();
  }

  void _onHimeStateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    MyApp.updater = null;
    showContent();
    LabsConfig.instance.removeListener(_onHimeStateChanged);
    HimeRegistry.instance.removeListener(_onHimeStateChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _buildRootPage() {
    Widget root(bool firstUse) {
      final requireAuth =
          appdata.settings.length > 13 && appdata.settings[13] == "1";
      if (firstUse &&
          !requireAuth &&
          SuwayomiService.instance.isEmbeddedMode) {
        return const WelcomePage();
      }
      final initialWidgetAction = _initialWidgetAction;
      _initialWidgetAction = null;
      return requireAuth
          ? const AuthPage()
          : MainPage(initialWidgetAction: initialWidgetAction);
    }

    // init() has already read desktop settings. A second read can race
    // the language write and reset the wizard while it is on screen.
    if (!App.isAndroid) {
      return root(appdata.firstUse.length <= 3 || appdata.firstUse[3] != '1');
    }
    return FutureBuilder<bool>(
      future: _checkFirstUse(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          );
        } else if (snapshot.hasError) {
          LogManager.addLog(LogLevel.error, "MyApp.onGenerateRoute",
              "Error checking firstUse: ${snapshot.error}");
          return MainPage(initialWidgetAction: _initialWidgetAction);
        } else {
          return root(snapshot.data == true);
        }
      },
    );
  }

  List<Route<dynamic>> _buildInitialRoutes(String initialRouteName) {
    final routes = <Route<dynamic>>[
      AppPageRoute(
        builder: (context) => _buildRootPage(),
        settings: const RouteSettings(name: '/'),
        isRootRoute: true,
      ),
    ];

    return routes;
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (mounted &&
        appdata.settings.length > 50 &&
        appdata.settings[50].isEmpty) {
      setState(() => forceRebuild = true);
    }
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  /// Bridges a `ColorScheme` returned by `flex_seed_scheme` (from
  /// `package:flutter/material.dart`) into `package:material_ui`'s `ColorScheme`
  /// without importing the deprecated `flutter/material.dart` library.
  ColorScheme _toMaterialUiColorScheme(dynamic s) => ColorScheme(
        brightness: s.brightness as Brightness,
        primary: s.primary as Color,
        onPrimary: s.onPrimary as Color,
        primaryContainer: s.primaryContainer as Color,
        onPrimaryContainer: s.onPrimaryContainer as Color,
        primaryFixed: s.primaryFixed as Color,
        primaryFixedDim: s.primaryFixedDim as Color,
        onPrimaryFixed: s.onPrimaryFixed as Color,
        onPrimaryFixedVariant: s.onPrimaryFixedVariant as Color,
        secondary: s.secondary as Color,
        onSecondary: s.onSecondary as Color,
        secondaryContainer: s.secondaryContainer as Color,
        onSecondaryContainer: s.onSecondaryContainer as Color,
        secondaryFixed: s.secondaryFixed as Color,
        secondaryFixedDim: s.secondaryFixedDim as Color,
        onSecondaryFixed: s.onSecondaryFixed as Color,
        onSecondaryFixedVariant: s.onSecondaryFixedVariant as Color,
        tertiary: s.tertiary as Color,
        onTertiary: s.onTertiary as Color,
        tertiaryContainer: s.tertiaryContainer as Color,
        onTertiaryContainer: s.onTertiaryContainer as Color,
        tertiaryFixed: s.tertiaryFixed as Color,
        tertiaryFixedDim: s.tertiaryFixedDim as Color,
        onTertiaryFixed: s.onTertiaryFixed as Color,
        onTertiaryFixedVariant: s.onTertiaryFixedVariant as Color,
        error: s.error as Color,
        onError: s.onError as Color,
        errorContainer: s.errorContainer as Color,
        onErrorContainer: s.onErrorContainer as Color,
        surface: s.surface as Color,
        onSurface: s.onSurface as Color,
        surfaceDim: s.surfaceDim as Color,
        surfaceBright: s.surfaceBright as Color,
        surfaceContainerLowest: s.surfaceContainerLowest as Color,
        surfaceContainerLow: s.surfaceContainerLow as Color,
        surfaceContainer: s.surfaceContainer as Color,
        surfaceContainerHigh: s.surfaceContainerHigh as Color,
        surfaceContainerHighest: s.surfaceContainerHighest as Color,
        onSurfaceVariant: s.onSurfaceVariant as Color,
        outline: s.outline as Color,
        outlineVariant: s.outlineVariant as Color,
        shadow: s.shadow as Color,
        scrim: s.scrim as Color,
        inverseSurface: s.inverseSurface as Color,
        onInverseSurface: s.onInverseSurface as Color,
        inversePrimary: s.inversePrimary as Color,
        surfaceTint: s.surfaceTint as Color,
      );

  (ColorScheme, ColorScheme) _generateColorSchemes(Color? dynamicPrimary) {
    Color? color;

    // 安全检查主题设置
    try {
      int themeIndex =
          appdata.settings.length > 27 ? int.parse(appdata.settings[27]) : 0;
      if (themeIndex != 0) {
        color = colors[themeIndex - 1];
      } else {
        color = dynamicPrimary ?? Colors.blueAccent;
      }
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp._generateColorSchemes",
          "Error getting theme color: $e");
      color = dynamicPrimary ?? Colors.blueAccent;
    }

    // 使用与venera一致的flex_seed_scheme配色方案
    final lightScheme = _toMaterialUiColorScheme(
      SeedColorScheme.fromSeeds(
        primaryKey: color,
        brightness: Brightness.light,
        tones: FlexTones.vividBackground(Brightness.light),
      ),
    );
    final darkScheme = _toMaterialUiColorScheme(
      SeedColorScheme.fromSeeds(
        primaryKey: color,
        brightness: Brightness.dark,
        tones: FlexTones.vividBackground(Brightness.dark),
      ),
    );

    // 安全检查纯黑色模式设置
    if (_pureBlackMode) {
      return (
        lightScheme,
        darkScheme.copyWith(
          surface: Colors.black,
          surfaceContainerLowest: Colors.black,
          surfaceContainerLow: const Color(0xFF0A0A0D),
          surfaceContainer: const Color(0xFF111116),
          surfaceContainerHigh: const Color(0xFF18181F),
          surfaceContainerHighest: const Color(0xFF202029),
        ),
      );
    }
    return (lightScheme, darkScheme);
  }

  bool get _pureBlackMode =>
      appdata.settings.length > 84 && appdata.settings[84] == "1";

  fluent.AccentColor _accent(Color base) => fluent.AccentColor('normal', {
        'lightest': Color.lerp(base, Colors.white, .60)!,
        'lighter': Color.lerp(base, Colors.white, .40)!,
        'light': Color.lerp(base, Colors.white, .20)!,
        'normal': base,
        'dark': Color.lerp(base, Colors.black, .15)!,
        'darker': Color.lerp(base, Colors.black, .30)!,
        'darkest': Color.lerp(base, Colors.black, .45)!,
      });

  ThemeData _desktopTheme(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    final (family, fallback) = _getFontConfig();
    final outline = BorderSide(
      color: scheme.outlineVariant.withValues(alpha: isDark ? 0.45 : 0.65),
      width: 0.8,
    );
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return ThemeData(
      extensions: [InteractionTheme(enableBlur: enableLiquidGlassUi, enableLiquidGlass: enableLiquidGlassUi)],
      useMaterial3: true,
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: isDark && _pureBlackMode ? Colors.black : null,
      fontFamily: family,
      fontFamilyFallback: fallback,
      appBarTheme: AppBarTheme(
          backgroundColor: scheme.surface,
          surfaceTintColor: Colors.transparent),
      popupMenuTheme: PopupMenuThemeData(
          color: scheme.surfaceContainerHigh,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12), side: outline)),
      menuTheme: MenuThemeData(
          style: MenuStyle(
              backgroundColor:
                  WidgetStatePropertyAll(scheme.surfaceContainerHigh),
              surfaceTintColor:
                  const WidgetStatePropertyAll(Colors.transparent),
              side: WidgetStatePropertyAll(outline))),
      cardTheme: CardThemeData(
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: outline,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16), side: outline),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainer,
        selectedColor: scheme.secondaryContainer,
        surfaceTintColor: Colors.transparent,
        side: outline,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      dividerTheme: DividerThemeData(
        thickness: outline.width,
        color: outline.color,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: inputBorder,
        enabledBorder: inputBorder.copyWith(borderSide: outline),
      ),
    );
  }

  Widget _wrapRootAppLock(Widget child) {
    return ListenableBuilder(
      listenable: SuwayomiService.instance,
      builder: (context, _) {
        final service = SuwayomiService.instance;
        final locked = service.appLockEnabled && !service.appUnlocked;
        return Stack(
          children: [
            PopScope(
              canPop: !locked,
              child: BlockSemantics(
                blocking: locked,
                child: ExcludeSemantics(
                  excluding: locked,
                  child: ExcludeFocus(
                    excluding: locked,
                    child: IgnorePointer(
                      ignoring: locked,
                      child: HimeBackgroundLayer(child: child),
                    ),
                  ),
                ),
              ),
            ),
            if (locked) const Positioned.fill(child: SuwayomiAppLockOverlay()),
            if (App.isWindows) const Positioned.fill(child: GamepadOverlay()),
          ],
        );
      },
    );
  }

  // 获取字体配置（与venera一致，支持自定义字体覆盖）
  (String?, List<String>?) _getFontConfig() {
    // 读取独立字体槽位 settings[140]（自动迁移旧 settings[95]）
    final val = appdata.appSettings.customFontFamily.trim();
    if (val.isNotEmpty) {
      return (val, null);
    }

    final pluginFont = HimeHooks.activeFontFamily();
    if (pluginFont != null && pluginFont.isNotEmpty) {
      return (pluginFont, null);
    }

    String? font;
    List<String>? fallback;
    if (App.isLinux || App.isWindows) {
      font = 'Noto Sans CJK';
      fallback = [
        'Segoe UI',
        'Noto Sans SC',
        'Noto Sans TC',
        'Noto Sans JP',
        'Noto Sans KR',
        'DejaVu Sans',
        'Arial',
        'sans-serif',
      ];
    } else if (App.isMacOS) {
      font = 'PingFang SC';
      fallback = [
        'Heiti SC',
        'STHeiti',
        'Noto Sans SC',
        'Noto Sans TC',
        'Noto Sans JP',
        'Noto Sans KR',
        'Arial',
        'sans-serif',
      ];
    }
    return (font, fallback);
  }

  // 异步检查firstUse[3]的值
  Future<bool> _checkFirstUse() async {
    try {
      return await AndroidFirstUseManager.isFirstUse();
    } catch (e) {
      LogManager.addLog(LogLevel.error, "MyApp._checkFirstUse",
          "Error checking firstUse: $e");
      return true; // 发生错误时，显示欢迎页面
    }
  }

  List<Locale> _buildSupportedLocales() {
    final builtIn = AppLanguages.choices.values.map((entry) => entry.$2);
    final result = <Locale>[...builtIn];
    final seen = <String>{
      for (final l in builtIn) l.toLanguageTag(),
    };
    for (final bundle in AppTranslation.availablePluginLocales) {
      final parsed = AppTranslation.parseLocaleCode(bundle.code);
      final key = parsed.toLanguageTag();
      if (seen.add(key)) {
        result.add(parsed);
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    if (forceRebuild) {
      forceRebuild = false;
      void rebuild(Element el) {
        el.markNeedsBuild();
        el.visitChildren(rebuild);
      }

      (context as Element).visitChildren(rebuild);
    }

    if (appdata.settings.length > 91 &&
        appdata.settings[91] == "1" &&
        appdata.settings.length > 103 &&
        appdata.settings[103] == "1") {
      appdata.settings[91] = "0";
      appdata.settings[103] = "0";
      WidgetsBinding.instance.addPostFrameCallback((_) {
        appdata.updateSettings();
      });
    }
    return DynamicColorBuilder(builder: (light, dark) {
      var (lightColor, darkColor) = _generateColorSchemes(light?.primary);
      if (PlatformUtils.isOhos) {
        unawaited(OhosWidgetService.instance.updateThemeColors(
          lightScheme: lightColor,
          darkScheme: darkColor,
          themeMode: appdata.appSettings.darkMode,
        ));
      }
      if (appdata.settings.length > 91 && appdata.settings[91] == "1") {
        Widget app = fluent.FluentApp(
          title: 'Yomihime',
          debugShowCheckedModeBanner: false,
          navigatorKey: App.navigatorKey,
          navigatorObservers: [KazumiDialog.observer, PadRouteTracker.instance.createObserver()],
          theme: fluent.FluentThemeData(
            accentColor: _accent(lightColor.primary),
            brightness: fluent.Brightness.light,
            fontFamily: _getFontConfig().$1,
          ),
          darkTheme: fluent.FluentThemeData(
            accentColor: _accent(darkColor.primary),
            scaffoldBackgroundColor: _pureBlackMode ? Colors.black : null,
            micaBackgroundColor: _pureBlackMode ? Colors.black : null,
            brightness: fluent.Brightness.dark,
            fontFamily: _getFontConfig().$1,
          ),
          themeMode: appdata.appSettings.darkMode == 2
              ? fluent.ThemeMode.dark
              : appdata.appSettings.darkMode == 1
                  ? fluent.ThemeMode.light
                  : fluent.ThemeMode.system,
          scrollBehavior: const _CustomScrollBehavior(),
          onGenerateInitialRoutes: _buildInitialRoutes,
          onGenerateRoute: (settings) => AppPageRoute(
            builder: (context) => _buildRootPage(),
          ),
          localizationsDelegates: const [
            fluent.FluentLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          locale: App.locale,
          supportedLocales: _buildSupportedLocales(),
          builder: (context, widget) {
            ErrorWidget.builder = (details) {
              LogManager.addLog(LogLevel.error, "Unhandled Exception",
                  "${details.exception}\n${details.stack}");
              return Material(
                child: Center(
                  child: Text(details.exception.toString()),
                ),
              );
            };
            if (widget != null) {
              widget = InputTracker(child: _wrapRootAppLock(OverlayWidget(widget)));
              if (AppTranslation.isRtl(App.locale)) {
                widget = Directionality(
                  textDirection: TextDirection.rtl,
                  child: widget,
                );
              }
              if (App.isDesktop) {
                widget = Shortcuts(
                  shortcuts: {
                    LogicalKeySet(LogicalKeyboardKey.escape):
                        VoidCallbackIntent(
                      () {
                        final service = SuwayomiService.instance;
                        if (service.appLockEnabled && !service.appUnlocked) {
                          return;
                        }
                        final globalNavigator = App.navigatorKey.currentState;
                        if (globalNavigator != null &&
                            globalNavigator.canPop()) {
                          globalNavigator.maybePop();
                        } else {
                          final mainNavigator =
                              App.mainNavigatorKey?.currentState;
                          if (mainNavigator != null && mainNavigator.canPop()) {
                            mainNavigator.maybePop();
                          }
                        }
                      },
                    ),
                  },
                  child: WindowFrame(widget),
                );
              }
              return Theme(
                  data: _desktopTheme(
                    fluent.FluentTheme.of(context).brightness ==
                            fluent.Brightness.light
                        ? lightColor
                        : darkColor,
                  ),
                  child: _SystemUiProvider(widget));
            }
            throw ('widget is null');
          },
        );
        if (enableLiquidGlassUi) {
          app = LiquidGlassWidgets.wrap(
            child: _GlobalGlassShell(child: app),
          );
        }
        return app;
      }
      Widget app = MaterialApp(
        title: 'Yomihime',
        debugShowCheckedModeBanner: false,
        navigatorKey: App.navigatorKey,
        navigatorObservers: [KazumiDialog.observer, PadRouteTracker.instance.createObserver()],
        scrollBehavior: const _CustomScrollBehavior(),
        theme: _desktopTheme(lightColor),
        darkTheme: _desktopTheme(darkColor),
        themeMode: appdata.appSettings.darkMode == 2
            ? ThemeMode.dark
            : appdata.appSettings.darkMode == 1
                ? ThemeMode.light
                : ThemeMode.system,
        onGenerateInitialRoutes: _buildInitialRoutes,
        onGenerateRoute: (settings) => AppPageRoute(
          builder: (context) => _buildRootPage(),
        ),
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        locale: App.locale,
        supportedLocales: _buildSupportedLocales(),
        builder: (context, widget) {
          ErrorWidget.builder = (details) {
            LogManager.addLog(LogLevel.error, "Unhandled Exception",
                "${details.exception}\n${details.stack}");
            return Material(
              child: Center(
                child: Text(details.exception.toString()),
              ),
            );
          };
          if (widget != null) {
            widget = InputTracker(child: _wrapRootAppLock(OverlayWidget(widget)));
            if (AppTranslation.isRtl(App.locale)) {
              widget = Directionality(
                textDirection: TextDirection.rtl,
                child: widget,
              );
            }
            if (App.isDesktop) {
              widget = Shortcuts(
                shortcuts: {
                  LogicalKeySet(LogicalKeyboardKey.escape): VoidCallbackIntent(
                    () {
                      final service = SuwayomiService.instance;
                      if (service.appLockEnabled && !service.appUnlocked) {
                        return;
                      }
                      final globalNavigator = App.navigatorKey.currentState;
                      if (globalNavigator != null && globalNavigator.canPop()) {
                        globalNavigator.maybePop();
                      } else {
                        final mainNavigator =
                            App.mainNavigatorKey?.currentState;
                        if (mainNavigator != null && mainNavigator.canPop()) {
                          mainNavigator.maybePop();
                        }
                      }
                    },
                  ),
                },
                child: WindowFrame(widget),
              );
            }
            widget = _SystemUiProvider(widget);
            if (enableLiquidGlassUi) {
              widget = _GlobalGlassShell(child: widget);
            }
            return widget;
          }
          throw ('widget is null');
        },
      );
      if (enableLiquidGlassUi) {
        app = LiquidGlassWidgets.wrap(child: app);
      }
      return app;
    });
  }
}

class _SystemUiProvider extends StatelessWidget {
  const _SystemUiProvider(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    var brightness = Theme.of(context).brightness;
    SystemUiOverlayStyle systemUiStyle;
    if (brightness == Brightness.light) {
      systemUiStyle = SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      );
    } else {
      systemUiStyle = SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiStyle,
      child: child,
    );
  }
}

class _GlobalGlassShell extends StatelessWidget {
  const _GlobalGlassShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    Widget glow({
      required Alignment alignment,
      required double size,
      required Color color,
    }) {
      return Align(
        alignment: alignment,
        child: IgnorePointer(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  color,
                  color.withValues(alpha: color.a * 0.35),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            isDark ? scheme.surface : Colors.white,
            isDark
                ? scheme.surfaceContainerHighest.withValues(alpha: 0.98)
                : scheme.surfaceContainerLowest.withValues(alpha: 0.96),
            isDark
                ? scheme.surfaceContainer.withValues(alpha: 0.96)
                : scheme.surface.withValues(alpha: 0.98),
          ],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          glow(
            alignment: const Alignment(-1.1, -0.95),
            size: 320,
            color: scheme.primary.withValues(alpha: isDark ? 0.12 : 0.10),
          ),
          glow(
            alignment: const Alignment(1.05, -0.25),
            size: 280,
            color: scheme.secondary.withValues(alpha: isDark ? 0.10 : 0.08),
          ),
          glow(
            alignment: const Alignment(0.9, 1.0),
            size: 260,
            color: scheme.tertiary.withValues(alpha: isDark ? 0.08 : 0.06),
          ),
          if (!isDark)
            ColoredBox(
              color: Colors.white.withValues(alpha: 0.72),
            ),
          child,
        ],
      ),
    );
  }
}
