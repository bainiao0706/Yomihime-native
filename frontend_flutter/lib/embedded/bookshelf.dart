import '../components/input_mode.dart';
import '../components/interactive.dart';
import '../components/motion.dart';
import '../utils/translations.dart';
import 'package:pica_comic/hime/hime_hooks.dart' show HimeEventBus;
import 'package:pica_comic/pages/settings/settings_page.dart' show SettingsPage;
import 'dart:convert';
import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'dart:math' show Random;
import 'package:pica_comic/foundation/windows_webview.dart';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/image_loader/stream_image_provider.dart';
import 'package:pica_comic/foundation/image_manager.dart' show DownloadProgress;
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;
import 'package:pica_comic/suwayomi/suwayomi_win_notify.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'classic_browse_pages.dart';
import 'classic_detail_page.dart';
import 'classic_more_pages.dart';
import 'classic_ui.dart';
import 'console_quick_preview.dart';
import 'extension_host.dart';
import 'extension_repo_name.dart';
import 'labs_download_panel.dart';
import 'lang_flag.dart';
import 'library.dart';
import 'reader.dart';
import '../suwayomi/gamepad_console.dart';
import '../suwayomi/gamepad_cover_tint.dart';
import '../suwayomi/gamepad_file_browser.dart';
import '../suwayomi/gamepad_focus.dart';
import '../suwayomi/suwayomi_nav_order_dialog.dart';
part 'console_shelf.dart';
part 'panels.dart';
part 'shelf_filter_surface.dart';
part 'source_panels.dart';

Library? _libraryInstance;
Library get _library => _libraryInstance ??= _createLibrary();
Library _createLibrary() {
  final library = Library(
    Directory(p.join(App.dataPath, 'embedded-v1')),
    shouldSyncProgress: (manual) {
      final prefs = SuwayomiService.instance;
      return prefs.trackingSyncEnabled &&
          !prefs.incognitoMode &&
          (!prefs.appLockEnabled || prefs.appUnlocked) &&
          (manual ? prefs.trackSyncOnManualRead : prefs.trackAutoSyncAfterRead);
    },
    downloadTemplate: () {
      final prefs = SuwayomiService.instance;
      if (prefs.downloadPathTemplate.trim().isNotEmpty) {
        return prefs.downloadPathTemplate;
      }
      return [
        if (prefs.downloadCreateSourceFolder) '{source}',
        if (prefs.downloadCreateMangaFolder) '{manga}',
        if (prefs.downloadCreateMangaFolder)
          '{scanlatorPrefix}{chapter}'
        else
          '{manga} - {scanlatorPrefix}{chapter}',
      ].join('/');
    },
    onDownloaded: (title, chapter) {
      final prefs = SuwayomiService.instance;
      if (!Platform.isWindows || !prefs.downloadNotifyOnComplete) return;
      final hide = prefs.hideNotificationContent ||
          (prefs.appLockEnabled && !prefs.appUnlocked);
      unawaited(SuwayomiWinNotify.show(
          title: '下载完成', body: hide ? '离线章节已保存' : '$title · $chapter'));
    },
  )..schedule();
  if (SuwayomiService.instance.clearChapterCacheOnStart) {
    unawaited(library.clearChapterImageCache().catchError((_) => 0));
  }
  if (!Platform.environment.containsKey('FLUTTER_TEST')) {
    unawaited(library.warmUp());
  }
  return library;
}

bool hasActiveEmbeddedDownloads() {
  final instance = _libraryInstance;
  if (instance == null) return false;
  return instance.downloads.isNotEmpty ||
      instance.downloadQueue.any(
        (t) => t.status == 'downloading' || t.status == 'queued',
      );
}

Future<void> disposeEmbeddedLibrary({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final instance = _libraryInstance;
  _libraryInstance = null;
  if (instance == null) return;
  try {
    instance.clearDownloadQueue();
    for (final chapterId in instance.downloads.keys.toList()) {
      instance.cancelDownload(chapterId);
    }
  } catch (_) {}
  try {
    await instance.host.close().timeout(timeout);
  } catch (_) {}
  try {
    instance.dispose();
  } catch (_) {}
}

Future<void> _showActions(BuildContext context, Offset point,
    Map<String, VoidCallback> actions) async {
  if (actions.isEmpty) return;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final origin = overlay.globalToLocal(point);
  final choice = await showMenu<String>(
    context: context,
    position:
        RelativeRect.fromRect(origin & Size.zero, Offset.zero & overlay.size),
    items: [
      for (final label in actions.keys)
        PopupMenuItem(value: label, child: Text(label)),
    ],
  );
  if (!context.mounted || choice == null) return;
  final prefs = SuwayomiService.instance;
  if (prefs.appLockEnabled && !prefs.appUnlocked) return;
  actions[choice]?.call();
}

Widget _actions(Map<String, VoidCallback> actions, Widget child) => Builder(
    builder: (ctx) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (event) =>
            _showActions(ctx, event.globalPosition, actions),
        child: child));

class Bookshelf extends StatefulWidget {
  const Bookshelf(
      {super.key, required this.tab, this.library, this.onSelectTab});
  final int tab;
  final Library? library;
  final ValueChanged<int>? onSelectTab;
  @override
  State<Bookshelf> createState() => _Shelf();
}

class _Shelf extends State<Bookshelf> {
  final _coverTint=PadCoverTint();
  final _filterAnchor = GlobalKey();
  Library get lib => widget.library ?? _library;
  final query = TextEditingController();
  final prefs = SuwayomiService.instance;
  bool busy = false;

  String? source;
  String? category, origin;
  String order = '新增';
  final flags = <String>{};
  final includeCategories = <String>{};
  final excludeCategories = <String>{};
  String groupBy = 'none';
  bool sortAscending = false;
  int get gridColumns => lib.gridColumns;
  set gridColumns(int value) => lib.setGridColumns(value);
  bool panoramaCover = false;
  bool showUnreadBadge = true,
      showDownloadedBadge = true,
      showSourceBadge = false;
  JsonMap criteria = {};

  bool _selectMode = false;
  bool _quickSwitcherOpen = false;
  final _selectedBooks = <int>{};
  StreamSubscription<GamepadButton>? _gamepadSub;
  final ScrollController _shelfScroll = ScrollController();
  final ScrollController _consoleLibraryCtrl = ScrollController();
  final ScrollController _consoleUpdatesCtrl = ScrollController();
  final ScrollController _consoleHistoryCtrl = ScrollController();
  final ScrollController _consoleBrowseCtrl = ScrollController();
  final ScrollController _consoleMoreCtrl = ScrollController();
  static const int _recentPageSize = 200;
  int _updatesLimit = _recentPageSize;
  int _historyLimit = _recentPageSize;
  int _consoleBrowseTab = 0;
  String? _consoleExtRepoFilter;

  bool _updatesFilterOpen = false;
  final _updatesFilter = <String>{};
  bool _updatingLibrary = false;
  bool _cancelLibraryUpdate = false;
  int _updateDone = 0;
  int _updateTotal = 0;
  final _historyQuery = TextEditingController();
  final _browseSearchController = TextEditingController();
  final _repoUrlCtrl = TextEditingController();
  final _extSearchCtrl = TextEditingController();
  final Set<String> _sourceLangFilter = {};
  String _extFilter = 'all'; // all | installed | update | available
  String _importMode = 'apk'; // apk | jar
  List<JsonMap> _repoCatalogEntries = const [];
  bool _repoCatalogAutoLoaded = false;
  String? _extNotice;
  final _historyFilter = <String>{};
  bool _selectHistory = false;
  final _historyIds = <int>{};
  bool _shelfSearchOpen = false;
  bool _historySearchOpen = true;
  bool _hideContinueStrip = false;
  late final VoidCallback _bridgeDownloadSettings;
  late final VoidCallback _bridgeSyncAndBackup;
  late final VoidCallback _bridgeTrackers;
  late final VoidCallback _bridgeKoSync;
  late final VoidCallback _bridgeSearchSources;
  late final VoidCallback _bridgeRepositories;
  late final VoidCallback _bridgeCookieManager;
  late final VoidCallback _bridgeDataStorage;
  late final VoidCallback _bridgeClearImageCache;
  late final VoidCallback _bridgeClearChapterImageCache;
  late final VoidCallback _bridgeClearCoverCache;
  late final VoidCallback _bridgeExportLibraryCsv;
  late final VoidCallback _bridgeExportLibraryJson;
  late final VoidCallback _bridgeCleanupUnusedJars;
  late final VoidCallback _bridgeClearAllSessions;
  int get tab => widget.tab;
  void refreshView() {
    if (mounted) setState(() {});
  }

  bool get _isWidgetTest {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  bool get _hasActiveLibraryFilters =>
      origin != null ||
      flags.isNotEmpty ||
      includeCategories.isNotEmpty ||
      excludeCategories.isNotEmpty ||
      groupBy != 'none';
  @override
  void initState() {
    super.initState();
    HimeEventBus.emitAppEvent(HimeEventBus.shelfOpened);
    _initGamepad();
    XboxGamepadService.instance
      ..wheelAvailable = _canOpenWheel
      ..onConsoleMenu = _consoleMenu
      ..onViewAction = _handleViewAction
      ..onTabStep = _switchBy
      ..onWheel = _switchWheel;
    _registerSettingsBridge();
  }

  void _registerSettingsBridge() {
    _bridgeDownloadSettings = () => unawaited(services('下载与更新'));
    _bridgeSyncAndBackup = () => unawaited(_openSyncBackupPage());
    _bridgeTrackers = () => unawaited(services('追踪器'));
    _bridgeKoSync = () => unawaited(services('KOReader'));
    _bridgeSearchSources = () => unawaited(searchSourcesConfig());
    _bridgeRepositories = () => unawaited(repositories());
    _bridgeCookieManager = () => unawaited(cookieManagerPanel());
    _bridgeDataStorage = () => unawaited(_openDownloadedMangasPage());
    _bridgeClearImageCache = () => unawaited(_clearImageAndCoverCache());
    _bridgeClearChapterImageCache = () => unawaited(_clearChapterCacheOnly());
    _bridgeClearCoverCache = () => unawaited(_clearCoverCacheOnly());
    _bridgeExportLibraryCsv = () => unawaited(_exportLibraryList('csv'));
    _bridgeExportLibraryJson = () => unawaited(_exportLibraryList('json'));
    _bridgeCleanupUnusedJars = () => unawaited(run(() async {
          final count = await lib.cleanupUnusedPluginJars();
          notice(count > 0 ? '已清理 $count 个残留插件文件' : '没有残留插件文件');
        }));
    _bridgeClearAllSessions = () => unawaited(_clearAllSessionsAction());
    EmbeddedSettingsBridge.library = lib;
    registerLabsDownloadPanel();
    EmbeddedSettingsBridge.openDownloadSettings = _bridgeDownloadSettings;
    EmbeddedSettingsBridge.openSyncAndBackup = _bridgeSyncAndBackup;
    EmbeddedSettingsBridge.openTrackers = _bridgeTrackers;
    EmbeddedSettingsBridge.openKoSync = _bridgeKoSync;
    EmbeddedSettingsBridge.openSearchSources = _bridgeSearchSources;
    EmbeddedSettingsBridge.openRepositories = _bridgeRepositories;
    EmbeddedSettingsBridge.openCookieManager = _bridgeCookieManager;
    EmbeddedSettingsBridge.openDataStorage = _bridgeDataStorage;
    EmbeddedSettingsBridge.clearImageCache = _bridgeClearImageCache;
    EmbeddedSettingsBridge.clearChapterImageCache =
        _bridgeClearChapterImageCache;
    EmbeddedSettingsBridge.clearCoverCache = _bridgeClearCoverCache;
    EmbeddedSettingsBridge.exportLibraryCsv = _bridgeExportLibraryCsv;
    EmbeddedSettingsBridge.exportLibraryJson = _bridgeExportLibraryJson;
    EmbeddedSettingsBridge.cleanupUnusedJars = _bridgeCleanupUnusedJars;
    EmbeddedSettingsBridge.clearAllSessions = _bridgeClearAllSessions;
  }

  void _unregisterSettingsBridge() {
    if (identical(
        EmbeddedSettingsBridge.openDownloadSettings, _bridgeDownloadSettings)) {
      EmbeddedSettingsBridge.library = null;
    }
    if (identical(
        EmbeddedSettingsBridge.openDownloadSettings, _bridgeDownloadSettings)) {
      EmbeddedSettingsBridge.openDownloadSettings = null;
    }
    if (identical(
        EmbeddedSettingsBridge.openSyncAndBackup, _bridgeSyncAndBackup)) {
      EmbeddedSettingsBridge.openSyncAndBackup = null;
    }
    if (identical(EmbeddedSettingsBridge.openTrackers, _bridgeTrackers)) {
      EmbeddedSettingsBridge.openTrackers = null;
    }
    if (identical(EmbeddedSettingsBridge.openKoSync, _bridgeKoSync)) {
      EmbeddedSettingsBridge.openKoSync = null;
    }
    if (identical(
        EmbeddedSettingsBridge.openSearchSources, _bridgeSearchSources)) {
      EmbeddedSettingsBridge.openSearchSources = null;
    }
    if (identical(
        EmbeddedSettingsBridge.openRepositories, _bridgeRepositories)) {
      EmbeddedSettingsBridge.openRepositories = null;
    }
    if (identical(
        EmbeddedSettingsBridge.openCookieManager, _bridgeCookieManager)) {
      EmbeddedSettingsBridge.openCookieManager = null;
    }
    if (identical(EmbeddedSettingsBridge.openDataStorage, _bridgeDataStorage)) {
      EmbeddedSettingsBridge.openDataStorage = null;
    }
    if (identical(
        EmbeddedSettingsBridge.clearImageCache, _bridgeClearImageCache)) {
      EmbeddedSettingsBridge.clearImageCache = null;
    }
    if (identical(EmbeddedSettingsBridge.clearChapterImageCache,
        _bridgeClearChapterImageCache)) {
      EmbeddedSettingsBridge.clearChapterImageCache = null;
    }
    if (identical(
        EmbeddedSettingsBridge.clearCoverCache, _bridgeClearCoverCache)) {
      EmbeddedSettingsBridge.clearCoverCache = null;
    }
    if (identical(
        EmbeddedSettingsBridge.exportLibraryCsv, _bridgeExportLibraryCsv)) {
      EmbeddedSettingsBridge.exportLibraryCsv = null;
    }
    if (identical(
        EmbeddedSettingsBridge.exportLibraryJson, _bridgeExportLibraryJson)) {
      EmbeddedSettingsBridge.exportLibraryJson = null;
    }
    if (identical(
        EmbeddedSettingsBridge.cleanupUnusedJars, _bridgeCleanupUnusedJars)) {
      EmbeddedSettingsBridge.cleanupUnusedJars = null;
    }
    if (identical(
        EmbeddedSettingsBridge.clearAllSessions, _bridgeClearAllSessions)) {
      EmbeddedSettingsBridge.clearAllSessions = null;
    }
  }

  void _initGamepad() {
    try {
      _gamepadSub =
          XboxGamepadService.instance.onButton.listen(_onGamepadButton);
    } catch (_) {
      // Optional on non-Windows or constrained test environments.
    }
  }

  bool _canOpenWheel() => _globalInputActive && App.navigatorKey.currentState?.canPop()!=true;
  void _switchWheel(WheelAction action){
    if(!_canOpenWheel()) return;
    _consoleAction(action);
  }
  void _handleViewAction() {
    if (!_globalInputActive) return;
    _consoleAction(InputControlConfig.instance.viewButtonAction);
  }

  bool get _globalInputActive =>
      mounted &&
      !(prefs.appLockEnabled && !prefs.appUnlocked) &&
      !ComicReadingPageLogic.isReaderActive &&
      ModalRoute.of(context)?.isCurrent == true;
  void _switchBy(int delta) {
    final order = prefs.navTabOrder;
    final index = order.indexOf(tab);
    if (index >= 0) {
      widget.onSelectTab?.call(order[(index + delta) % order.length]);
    }
  }

  void _handleAction(InputAction action) {
    switch (action) {
      case InputAction.nextTab:
        _switchBy(1);
      case InputAction.prevTab:
        _switchBy(-1);
      case InputAction.quickSwitcher:
        unawaited(_quickSwitcher());
      case InputAction.refreshCurrent:
        refreshView();
      case InputAction.navigateBack:
        unawaited(Navigator.of(context).maybePop());
      default:
        break;
    }
  }

  void _onGamepadButton(GamepadButton button) {
    final config = InputControlConfig.instance;
    if (!_globalInputActive ||
        XboxGamepadService.instance.isCapturing ||
        !config.gamepadEnabled) {
      return;
    }
    final action = config.matchGamepadButton(button, inReader: false);
    if (action != null) {
      _handleAction(action);
      return;
    }
    switch (button) {
      case GamepadButton.dpadLeft:
        _switchBy(-1);
      case GamepadButton.dpadRight:
        _switchBy(1);
      case GamepadButton.dpadUp:
        if (_shelfScroll.hasClients) {
          final target = (_shelfScroll.offset - 180)
              .clamp(0.0, _shelfScroll.position.maxScrollExtent);
          _shelfScroll.animateTo(
            target,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
          );
        }
      case GamepadButton.dpadDown:
        if (_shelfScroll.hasClients) {
          final target = (_shelfScroll.offset + 180)
              .clamp(0.0, _shelfScroll.position.maxScrollExtent);
          _shelfScroll.animateTo(
            target,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
          );
        }
      default:
        break;
    }
  }

  @override
  void didUpdateWidget(Bookshelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != tab) {
      _selectHistory = false;
      _historyIds.clear();
      query.clear();
      if (_selectMode) {
        _selectMode = false;
        _selectedBooks.clear();
      }
      if (tab == 4) {
        if (_consoleMoreCtrl.hasClients) {
          _consoleMoreCtrl.jumpTo(0.0);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && tab == 4 && _consoleMoreCtrl.hasClients) {
            _consoleMoreCtrl.jumpTo(0.0);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _unregisterSettingsBridge();
    final pad=XboxGamepadService.instance;
    if(pad.onWheel==_switchWheel){
      pad.onWheel=null;
      pad.onTabStep=null;
      pad.onConsoleMenu=null;
      pad.wheelAvailable=null;
    }
    if (pad.onViewAction == _handleViewAction) {
      pad.onViewAction = null;
    }
    _gamepadSub?.cancel();
    _gamepadSub = null;
    _coverTint.dispose();
    _shelfScroll.dispose();
    _consoleLibraryCtrl.dispose();
    _consoleUpdatesCtrl.dispose();
    _consoleHistoryCtrl.dispose();
    _consoleBrowseCtrl.dispose();
    _consoleMoreCtrl.dispose();
    _historyQuery.dispose();
    _browseSearchController.dispose();
    _repoUrlCtrl.dispose();
    _extSearchCtrl.dispose();
    query.dispose();
    super.dispose();
  }

  void notice(Object text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text.toString())));
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      notice(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importBooks(bool folder) => run(() async {
        final List<String?> files = folder
            ? [
                await pickDirectoryAdaptive(
                  context,
                  title: '选择要导入的文件夹',
                ),
              ]
            : await pickFilesAdaptive(
                context,
                title: '选择要导入的漫画文件',
                allowedExtensions: const ['cbz', 'zip'],
                allowMultiple: true,
              );
        if (!mounted) return;
        final errors = <String>[];
        int count = 0;
        for (final path in files.whereType<String>()) {
          try {
            await lib.importLocal(path);
            count++;
          } catch (e) {
            errors.add('${p.basename(path)}：$e');
          }
        }
        if (count > 0 || errors.isNotEmpty) {
          notice(
              '已导入 $count 本${errors.isEmpty ? '' : '，失败 ${errors.length} 本。 ${errors.first}'}');
        }
      });
  Future<bool> confirm(String title, String body,
      {String action = '继续'}) async {
    final bool? result;
    if (XboxGamepadService.instance.console.value) {
      result = await showPadConfirmDialog(
        context: context,
        title: title,
        message: body,
        confirmLabel: action,
        destructive: true,
      );
    } else {
      result = await showDialog<bool>(
          context: context,
          builder: (ctx) =>
              AlertDialog(title: Text(title), content: Text(body), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(action))
              ]));
    }
    return mounted &&
        result == true &&
        (!prefs.appLockEnabled || prefs.appUnlocked);
  }

  Future<void> install({List<String> extensions = const ['jar', 'apk']}) =>
      run(() async {
        final path = await pickFileAdaptive(
          context,
          title: '选择图源插件文件',
          allowedExtensions: extensions,
        );
        if (path == null || !mounted) {
          return;
        }
        final report = await lib.install(File(path));
        notice(formatInstallResultNotice('图源插件已安装', report));
      });
  Future<void> read(JsonMap book, int chapter) async {
    final chapters = lib.chapters(book['id']);
    final index = chapters.indexWhere((c) => c['id'] == chapter);
    if (index < 0) {
      notice('章节已移除，请刷新目录');
      return;
    }

    var openDetailAfter = false;
    final data = EmbeddedReadingData(
      lib,
      book,
      chapters,
      private: prefs.incognitoMode,
      onRequestBookDetail: () {
        openDetailAfter = true;
        App.globalBack();
      },
    );
    await App.globalTo(
        () => ComicReadingPage(data, chapters[index]['page'], index + 1));
    if (mounted && openDetailAfter) {
      await detail(book);
    }
    if (mounted) setState(() {});
  }

  Future<void> _openSyncBackupPage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedSyncBackupPage(
          library: lib,
          onNotice: notice,
          onOpenServicesDialog: () => services(),
          onOpenDav: () => services('WebDAV'),
          onOpenLegacyDavMigration: () => services('旧版同步迁移'),
          onOpenBackupRestore: () => services('备份与还原'),
          onExportCsv: () async {
            await _exportLibraryList('csv');
          },
          onExportJson: () async {
            await _exportLibraryList('json');
          },
          onOpenKoSync: () => services('KOReader'),
          onOpenTrackers: () => services('追踪器'),
          onOpenScheduledTasks: () => services('定时任务'),
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openDownloadQueuePage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedDownloadQueuePage(
          library: lib,
          onNotice: notice,
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openDownloadedMangasPage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedDownloadedMangasPage(
          library: lib,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
          onNotice: notice,
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openStatsPage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedStatsPage(
          library: lib,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openUpdateErrorsPage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedUpdateErrorsPage(
          library: lib,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
          onNotice: notice,
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openUpdateCalendarPage() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedUpdateCalendarPage(
          onUpdate: _runLibraryUpdate,
          library: lib,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openRecommendationsPage(JsonMap seedBook) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedRecommendationsPage(
          library: lib,
          seedBook: seedBook,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
          onOpenGlobalSearch: (q) => _openGlobalSearchPage(q),
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openGlobalSearchPage([String initialQuery = '']) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedGlobalSearchPage(
          library: lib,
          initialQuery: initialQuery,
          onAdded: _afterAddingBook,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
          onOpenSourceBrowse: (srcId, q) =>
              _openSourceBrowsePage(srcId, initialQuery: q),
          onConfigureSources: searchSourcesConfig,
          onNotice: notice,
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openSourceBrowsePage(
    String sourceId, {
    String? sourceName,
    String? initialQuery,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedSourceBrowsePage(
          library: lib,
          sourceId: sourceId,
          sourceName: sourceName,
          initialQuery: initialQuery,
          onAdded: _afterAddingBook,
          onOpenBook: (bookId) => detail(lib.book(bookId)),
          onOpenSourcePrefs: _sourcePreferences,
          onOpenWebViewLogin: (sid) async {
            final prev = source;
            source = sid;
            try {
              await login();
            } finally {
              source = prev;
            }
          },
          onImportCookies: (sid) async {
            final prev = source;
            source = sid;
            try {
              await _importCookieHeader();
            } finally {
              source = prev;
            }
          },
          onManageCookies: (sid) => cookieManagerPanel(sourceId: sid),
          onClearSession: (sid) => _clearSourceSession(sid),
          onOpenFilters: (sid, currentCriteria, onApply) async {
            final prevSource = source;
            final prevCriteria = JsonMap.from(criteria);
            source = sid;
            criteria = JsonMap.from(currentCriteria);
            try {
              if (await filters()) onApply(JsonMap.from(criteria));
            } finally {
              source = prevSource;
              criteria = prevCriteria;
            }
          },
          onNotice: notice,
        ),
      ),
    );
    refreshView();
  }

  Future<void> _openMigrateMangaPage(JsonMap sourceBook) async {
    if (!mounted) return;
    final target = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (pageContext) => EmbeddedMigrateMangaPage(
          library: lib,
          sourceBook: sourceBook,
          onSelectCandidate: (oldBook, candidate) async {
            final newId = await migrateBookWithOptions(oldBook, candidate);
            if (newId != null &&
                pageContext.mounted &&
                ModalRoute.of(pageContext)?.isCurrent == true) {
              Navigator.of(pageContext).pop(newId);
            }
          },
          onNotice: notice,
        ),
      ),
    );
    if (!mounted) return;
    refreshView();
    if (target != null &&
        !lib.isBookHidden(target) &&
        (!prefs.appLockEnabled || prefs.appUnlocked)) {
      notice('迁移已完成');
      await detail(lib.book(target));
    }
  }

  Future<void> _clearSourceSession(String id) => run(() async {
        if (await confirm('清除会话？', '移除此图源的登录信息，下次验证会使用新的浏览器配置。')) {
          final oldProfile = lib.option('profile.$id', '0');
          await lib.setSession(id, null);
          lib.setOption(
              'profile.$id', DateTime.now().microsecondsSinceEpoch.toString());
          final oldDir =
              Directory(p.join(lib.home.path, 'webview', '$id-$oldProfile'));
          if (await oldDir.exists()) {
            try {
              await oldDir.delete(recursive: true);
            } catch (_) {}
          }
          notice('图源会话已清除');
        }
      });
  Future<void> _clearChapterCacheOnly() => run(() async {
        final count = await lib.clearChapterImageCache();
        notice(count > 0 ? '已清理 $count 个章节图片缓存文件（封面与下载已保留）' : '章节图片缓存已是空的');
      });
  Future<void> _clearCoverCacheOnly() => run(() async {
        final count = await lib.clearCoverCache();
        await clearClassicCoverThumbCache();
        notice(count > 0 ? '已清理 $count 个封面缓存文件（章节缓存与下载已保留）' : '封面缓存已是空的');
      });
  Future<void> _clearImageAndCoverCache() => run(() async {
        final count = await lib.clearImageCache();
        await clearClassicCoverThumbCache();
        notice(count > 0 ? '已清理 $count 个缓存文件' : '缓存已是空的');
      });
  Future<String?> _exportLibraryList(
    String format, {
    bool classicFormat = true,
    bool showNotice = true,
  }) async {
    try {
      final normalized = format.trim().toLowerCase();
      final wasUnlocked = lib.hiddenCategoriesUnlocked;
      if (wasUnlocked && _hasHiddenCategories) {
        final confirmed = await confirm(
          '导出包含隐藏作品的书架？',
          '隐藏分类已解锁，${normalized.toUpperCase()} 文件可能包含隐藏作品的标题和分类。请妥善保管导出文件。',
        );
        if (!mounted || !confirmed) return null;
      }
      if (lib.hiddenCategoriesUnlocked != wasUnlocked) {
        notice('导出已取消：隐藏分类状态已变化');
        return null;
      }
      final now = DateTime.now();
      String pad(int n) => n.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${pad(now.month)}${pad(now.day)}_${pad(now.hour)}${pad(now.minute)}${pad(now.second)}';
      final path = await saveFileAdaptive(
        context,
        title: '导出书架列表（${normalized.toUpperCase()}）',
        fileName: 'yomihime_library_$stamp.$normalized',
        allowedExtensions: [normalized],
      );
      if (!mounted || path == null || path.isEmpty) return null;
      bool stillAuthorized() => lib.hiddenCategoriesUnlocked == wasUnlocked;
      final file = normalized == 'json'
          ? await lib.exportLibraryJson(
              targetFile: path,
              stillAuthorized: stillAuthorized,
            )
          : await lib.exportLibraryCsv(
              targetFile: path,
              classicFormat: classicFormat,
              stillAuthorized: stillAuthorized,
            );
      if (showNotice) notice('已导出书架列表：${file.path}');
      return file.path;
    } catch (e) {
      if (mounted) notice('导出失败：$e');
      return null;
    }
  }

  Future<void> _clearAllSessionsAction() => run(() async {
        if (!await confirm(
          '清除全部图源会话？',
          '将清除所有已保存的图源 Cookie 与 WebView2 会话目录，需要重新登录。',
        )) {
          return;
        }
        final count = await lib.clearAllSessions();
        notice(count > 0 ? '已清除 $count 个图源会话' : '没有已保存的图源会话');
      });
  Future<void> _afterAddingBook(int id) async {
    if (mounted &&
        prefs.shouldAutoOpenTrackOnAdd &&
        !lib.isBookHidden(id) &&
        (!prefs.appLockEnabled || prefs.appUnlocked)) {
      await tracking(lib.book(id));
    }
  }

  Future<void> detail(JsonMap book) async {
    final id = book['id'] as int;
    if (!mounted ||
        (prefs.appLockEnabled && !prefs.appUnlocked) ||
        lib.isBookHidden(id)) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbeddedMangaDetailPage(
          library: lib,
          bookId: id,
          panoramaCover: panoramaCover || prefs.panoramaCover,
          onReadChapter: (b, chId) => read(b, chId),
          onOpenGlobalSearch: (q) => _openGlobalSearchPage(q),
          onOpenMigrate: (b) => _openMigrateMangaPage(b),
          onOpenRecommendations: prefs.browseShowRecommendations
              ? (b) => _openRecommendationsPage(b)
              : null,
          onOpenWebViewVerify: (b) async {
            final bookUrl = (b['url'] as String? ?? '').trim();
            final uri = Uri.tryParse(bookUrl);
            if (uri != null &&
                (uri.scheme == 'http' || uri.scheme == 'https') &&
                uri.host.isNotEmpty) {
              await openWebViewVerify(
                uri.toString(),
                sourceId: b['source']?.toString(),
              );
            } else {
              notice('该作品没有可验证的网页链接');
            }
          },
          onManageCategories: (b) => categories(b['id'] as int),
          onEditNote: _editNote,
          onOpenTrackers: (b) => tracking(b),
          onExportPdf: (b, ch) async {
            final file = await lib.exportChapterPdf(b, ch);
            notice('已导出 PDF 到 ${file.path}');
          },
          onExportCbz: (b, ch) async {
            final file = await lib.exportChapterCbz(b, ch);
            notice('已导出到 ${file.path}');
          },
          onRefreshBook: (b) async {
            await lib.fetchDetails(b);
            await lib.add(lib.book(b['id']), favorite: b['favorite'] == 1);
            notice('详情与目录已刷新');
          },
          onNotice: notice,
          onChanged: refreshView,
        ),
      ),
    );
    refreshView();
  }

  Widget empty(
    IconData icon,
    String title,
    String hint, {
    String? actionLabel,
    IconData? actionIcon,
    VoidCallback? onAction,
  }) =>
      classicEmptyState(
        context,
        icon: icon,
        title: title,
        subtitle: hint,
        actionLabel: actionLabel,
        actionIcon: actionIcon,
        onAction: onAction,
      );
  Future<void> _batchCategoryDialog() async {
    final ids = List<int>.of(_selectedBooks);
    if (ids.isEmpty) return;
    await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text('批量分类（${ids.length} 本）'),
                content: SizedBox(
                    width: 380,
                    child: ListenableBuilder(
                        listenable: lib,
                        builder: (ctx, _) {
                          final cats = lib.categories
                              .where((name) =>
                                  lib.hiddenCategoriesUnlocked ||
                                  lib.categoryMeta(name)['isHidden'] != true)
                              .toList();
                          final labelsMap = lib.bookLabelsMap();
                          return ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 380),
                              child: ListView(shrinkWrap: true, children: [
                                ListTile(
                                    leading: const Icon(Icons.add),
                                    title: const Text('新建分类并加入'),
                                    onTap: () async {
                                      final name = await prompt('分类名称');
                                      if (name != null && name.isNotEmpty) {
                                        try {
                                          lib.createCategory(name);
                                          lib.batchAssignCategory(
                                              ids, name, true);
                                        } catch (e) {
                                          notice(e);
                                        }
                                      }
                                    }),
                                if (cats.isEmpty)
                                  const Padding(
                                      padding: EdgeInsets.all(16),
                                      child: Text('暂无分类，点击上方新建')),
                                for (final name in cats)
                                  Builder(builder: (_) {
                                    final inCount = ids
                                        .where((id) =>
                                            (labelsMap[id] ?? const <String>[])
                                                .contains(name))
                                        .length;
                                    final bool? state = inCount == 0
                                        ? false
                                        : inCount == ids.length
                                            ? true
                                            : null;
                                    return CheckboxListTile(
                                        tristate: true,
                                        value: state,
                                        title: Text(name),
                                        subtitle: Text(
                                            '$inCount / ${ids.length} 本已加入'),
                                        onChanged: (_) =>
                                            lib.batchAssignCategory(ids, name,
                                                inCount < ids.length));
                                  }),
                              ]));
                        })),
                actions: [
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('完成'))
                ]));
  }

  bool get _hasHiddenCategories =>
      lib.categories.any((c) => lib.categoryMeta(c)['isHidden'] == true);
  bool _isBookHidden(JsonMap b) {
    return lib.isBookHidden(b['id'] as int);
  }

  ({String pin, bool corrupt, bool legacy}) _readCategoryPin() {
    final hasRawSecret = lib.option('secret.cat.pin').isNotEmpty;
    if (hasRawSecret) {
      try {
        final sec = lib.secret('cat.pin');
        if (sec.isNotEmpty) return (pin: sec, corrupt: false, legacy: false);
      } catch (_) {
        return (pin: '', corrupt: true, legacy: false);
      }
    }
    final legacyPin = lib.option('cat.pin');
    if (legacyPin.isNotEmpty) {
      return (pin: legacyPin, corrupt: false, legacy: true);
    }
    return (pin: '', corrupt: false, legacy: false);
  }

  void _clearHiddenCategoryFilters() {
    bool isHiddenCat(String name) =>
        name.isNotEmpty && lib.categoryMeta(name)['isHidden'] == true;
    if (category != null && isHiddenCat(category!)) {
      category = null;
    }
    includeCategories.removeWhere(isHiddenCat);
    excludeCategories.removeWhere(isHiddenCat);
  }

  String _sourceDisplayLabel(JsonMap b) {
    final src = (b['source'] as String?) ?? '';
    if (src == 'local') return '本地';
    for (final s in lib.sources) {
      if (s['id'] == src) {
        return (s['name'] as String?) ?? src;
      }
    }
    return src;
  }

  void _selectCategory(String? next) {
    setState(() {
      category = next;
      if (prefs.libraryPerCategorySort && next != null && next.isNotEmpty) {
        final saved = lib.categorySort(next);
        if (saved != null) {
          order = saved.order;
          sortAscending = saved.ascending;
        }
      }
    });
  }

  List<JsonMap> _computeVisibleBooks() {
    final effectiveCategory = (category != null &&
            category!.isNotEmpty &&
            !lib.hiddenCategoriesUnlocked &&
            lib.categoryMeta(category!)['isHidden'] == true)
        ? null
        : category;
    final base = lib.filtered(
        term: query.text,
        label: effectiveCategory,
        source: origin,
        visibleOnly: true);
    return lib.filterAndSortBooks(
      base,
      includeCategories: includeCategories,
      excludeCategories: excludeCategories,
      flags: flags,
      order: order,
      ascending: sortAscending,
    );
  }

  String _updateDateGroupLabel(int raw) {
    final dt = _parseTimestamp(raw);
    if (dt == null) return '未知日期';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }

  Future<void> _queueBooks(Iterable<int> selected,
      {required bool unread}) async {
    final ids = selected.toSet();
    if (ids.isEmpty) return;
    if (!await confirm(unread ? '批量下载未读章节' : '重建下载所有',
            '扫描 ${ids.length} 本作品，将${unread ? "未读" : "全部"}未下载章节加入队列。') ||
        !mounted) {
      return;
    }
    var count = 0;
    for (final id in ids) {
      if (!lib.isBookHidden(id)) {
        count += lib.enqueueBookDownloads(id, unreadOnly: unread);
      }
    }
    notice('已加入下载队列 $count 话');
  }

  Future<void> _runLibraryUpdate({bool categoryOnly = false}) async {
    if (busy || _updatingLibrary) return;
    final candidates =
        (categoryOnly ? lib.filtered(label: category) : lib.books)
            .where((b) => lib.shouldUpdateBook(b['id'] as int))
            .toList();
    setState(() {
      busy = true;
      _updatingLibrary = true;
      _cancelLibraryUpdate = false;
      _updateDone = 0;
      _updateTotal = candidates.length;
    });
    final errors = <String>[];
    final newTitles = <String>[];
    var newChapters = 0;
    var aborted = false;
    try {
      for (final b in candidates) {
        if (_cancelLibraryUpdate || !mounted) {
          if (!mounted) aborted = true;
          break;
        }
        final id = b['id'] as int;
        final title = b['title']?.toString() ?? '';
        try {
          final added = await lib.updateBook(b);
          if (added > 0) {
            newChapters += added;
            if (title.isNotEmpty) newTitles.add(title);
          }
        } catch (e) {
          errors.add('$title：$e');
          lib.recordUpdateError(title, e.toString(), bookId: id);
        }
        if (mounted) {
          setState(() => _updateDone++);
        }
      }
      final cancelled = _cancelLibraryUpdate;
      if (mounted) {
        if (cancelled) {
          notice('已停止更新（已检查 $_updateDone / $_updateTotal）');
        } else if (errors.isEmpty) {
          notice(
              newChapters > 0 ? '书架已更新，发现 $newChapters 话新章节' : '书架已更新，暂无新章节');
        } else {
          notice('${errors.length} 本更新失败。 ${errors.first}');
        }
      }
      if (!cancelled &&
          !aborted &&
          mounted &&
          lib.notifyEnabled &&
          SuwayomiService.instance.enableUpdateNotifications &&
          Platform.isWindows &&
          !_isWidgetTest) {
        final hide = prefs.hideNotificationContent ||
            (prefs.appLockEnabled && !prefs.appUnlocked);
        unawaited(SuwayomiWinNotify.showLibraryUpdateSummary(
          newChaptersCount: newChapters,
          newMangaTitles: hide ? const [] : newTitles,
          hideDetails: hide,
          errorCount: errors.length,
        ));
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _updatingLibrary = false;
          _cancelLibraryUpdate = false;
        });
      }
    }
  }

  Future<void> _toggleHidden() async {
    if (lib.hiddenCategoriesUnlocked) {
      lib.setHiddenCategoriesUnlocked(false);
      _clearHiddenCategoryFilters();
      if (mounted) {
        setState(() {});
      }
      return;
    }
    final pinInfo = _readCategoryPin();
    if (pinInfo.corrupt) {
      notice('分类 PIN 数据已损坏，请在「管理分类」中重置 PIN');
      return;
    }
    if (pinInfo.pin.isNotEmpty) {
      final input =
          await prompt('输入分类 PIN', obscure: true, help: '验证通过后将显示隐藏分类');
      if (!mounted || input == null) {
        return;
      }
      if (input != pinInfo.pin) {
        notice('PIN 不正确');
        return;
      }
      if (pinInfo.legacy) {
        try {
          lib.setSecret('cat.pin', pinInfo.pin);
          lib.setOption('cat.pin', '');
        } catch (_) {}
      }
    }
    lib.setHiddenCategoriesUnlocked(true);
    if (mounted) {
      setState(() {});
    }
  }

  bool _displayFlag(String key, [bool fallback = true]) =>
      lib.option('ui.$key', fallback ? '1' : '0') == '1';

  ({List<String> names, Map<String?, int> counts}) _categoryBarData() {
    final names = lib.orderedCategories
        .where((name) =>
            lib.hiddenCategoriesUnlocked ||
            lib.categoryMeta(name)['isHidden'] != true)
        .toList();
    final counts = <String?, int>{};
    final rows = lib.rows('''
      SELECT b.id, m.category FROM books b LEFT JOIN membership m ON m.book=b.id
      WHERE b.favorite=1
      AND (?=0 OR EXISTS (SELECT 1 FROM chapters c WHERE c.book=b.id AND c.offline IS NOT NULL))
      AND b.id IN (${lib.visibleBookIdsSql})
    ''', [lib.downloadedOnly ? 1 : 0]);
    counts[null] = rows.map((r) => r['id']).toSet().length;
    for (final row in rows) {
      counts.update(row['category'] ?? '', (n) => n + 1, ifAbsent: () => 1);
    }
    return (names: names, counts: counts);
  }

  Widget _categoryBar() {
    final (:names, :counts) = _categoryBarData();
    return Row(children: [
      Expanded(
          child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final name in <String?>[null, '', ...names])
                  Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                          avatar: name != null &&
                                  name.isNotEmpty &&
                                  lib.categoryMeta(name)['isHidden'] == true
                              ? const Icon(Icons.lock_outline, size: 16)
                              : null,
                          label: Text(_displayFlag('itemCount')
                              ? '${name == '' ? '未分类' : name ?? '全部'} (${counts[name] ?? 0})'
                              : name == ''
                                  ? '未分类'
                                  : name ?? '全部'),
                          selected: category == name,
                          onSelected: (v) => _selectCategory(v ? name : null))),
              ]))),
      if (_hasHiddenCategories)
        IconButton(
            tooltip: lib.hiddenCategoriesUnlocked ? '锁定隐藏分类' : '解锁隐藏分类',
            onPressed: _toggleHidden,
            icon: Icon(lib.hiddenCategoriesUnlocked
                ? Icons.lock_open_outlined
                : Icons.visibility_off_outlined)),
      IconButton(
          tooltip: '批量管理',
          onPressed: () => setState(() => _selectMode = true),
          icon: const Icon(Icons.check_box_outlined)),
      IconButton(
          tooltip: '重复漫画检测',
          onPressed: duplicatesPanel,
          icon: const Icon(Icons.copy_all_outlined)),
    ]);
  }

  Widget _batchBar(List<JsonMap> visibleBooks) {
    final visibleIds = visibleBooks.map((b) => b['id'] as int).toSet();
    final allSelected = visibleIds.isNotEmpty &&
        visibleIds.every((id) => _selectedBooks.contains(id));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      TextButton(
          onPressed: visibleIds.isEmpty
              ? null
              : () => setState(() {
                    if (allSelected) {
                      _selectedBooks.removeAll(visibleIds);
                    } else {
                      _selectedBooks.addAll(visibleIds);
                    }
                  }),
          child: Text(allSelected ? '取消全选' : '全选')),
      TextButton(
          onPressed: () => setState(() {
                for (final id in visibleIds) {
                  if (!_selectedBooks.add(id)) _selectedBooks.remove(id);
                }
              }),
          child: const Text('反选')),
      IconButton(
          tooltip: '批量下载未读章节',
          icon: const Icon(Icons.download_outlined),
          onPressed: _selectedBooks.isEmpty
              ? null
              : () => _queueBooks(_selectedBooks, unread: true)),
      TextButton.icon(
          icon: const Icon(Icons.label_outline, size: 18),
          onPressed: _selectedBooks.isEmpty ? null : _batchCategoryDialog,
          label: const Text('批量分类')),
      TextButton.icon(
          icon: const Icon(Icons.bookmark_remove_outlined, size: 18),
          onPressed: _selectedBooks.isEmpty
              ? null
              : () async {
                  final ids = List<int>.of(_selectedBooks);
                  if (!await confirm(
                      '批量移出书架？', '将移出已选的 ${ids.length} 本漫画，保留原文件和阅读进度。')) {
                    return;
                  }
                  lib.batchFavorite(ids, false);
                  if (!mounted) return;
                  setState(() {
                    _selectedBooks.clear();
                    _selectMode = false;
                  });
                  notice('已移出 ${ids.length} 本');
                },
          label: const Text('批量移出')),
    ]);
  }

  Widget _chapterMenu(JsonMap ch, Widget child) => Builder(
      builder: (ctx) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          child: child,
          onSecondaryTapUp: (event) async {
            final id = ch['id'] as int;
            final bookId = ch['book'] as int;
            final marked = ch['bookmark'] == 1;
            final finished = ch['finished'] == 1;
            final choice =
                await showClassicContextMenu(ctx, event.globalPosition, [
              const SuwayomiMenuItem(
                  value: 'read',
                  label: '阅读章节',
                  icon: Icons.play_arrow_outlined),
              const SuwayomiMenuItem(
                  value: 'detail', label: '作品详情', icon: Icons.info_outline),
              SuwayomiMenuItem(
                  value: 'bookmark',
                  label: marked ? '取消书签' : '添加书签',
                  icon: Icons.bookmark_outline,
                  dividerBefore: true),
              SuwayomiMenuItem(
                  value: 'mark',
                  label: finished ? '标为未读' : '标为已读',
                  icon: Icons.done_all),
              if (ch['favorite'] != 1)
                const SuwayomiMenuItem(
                    value: 'favorite',
                    label: '加入书架',
                    icon: Icons.bookmark_add_outlined),
              const SuwayomiMenuItem(
                  value: 'copy', label: '复制标题', icon: Icons.copy_outlined),
              if (ch['offline'] == null)
                const SuwayomiMenuItem(
                    value: 'download',
                    label: '下载章节',
                    icon: Icons.download_outlined)
              else
                const SuwayomiMenuItem(
                    value: 'delete',
                    label: '删除离线文件',
                    icon: Icons.delete_outline,
                    destructive: true,
                    dividerBefore: true),
              if ((ch['visited'] as int? ?? 0) > 0) ...[
                const SuwayomiMenuItem(
                    value: 'clearBook',
                    label: '清除该作历史',
                    icon: Icons.history_toggle_off,
                    destructive: true),
                const SuwayomiMenuItem(
                    value: 'history',
                    label: '清除此章历史',
                    icon: Icons.history,
                    destructive: true)
              ],
            ]);
            if (!mounted || choice == null || lib.isBookHidden(bookId)) return;
            final book = lib.book(bookId);
            switch (choice) {
              case 'read':
                await read(book, id);
              case 'detail':
                await detail(book);
              case 'favorite':
                lib.favorite(bookId, true);
              case 'copy':
                await copyMangaTitle(context, book['title']);
              case 'clearBook':
                lib.clearBookHistories([bookId]);
              case 'bookmark':
                lib.bookmark(id, !marked);
              case 'mark':
                lib.markChaptersRead([id], !finished);
              case 'download':
                if (book['source'] == 'local') {
                  notice('本地章节无需下载');
                } else {
                  lib.enqueueDownload(book, ch);
                }
              case 'delete':
                if (await confirm('删除离线文件？', '保留本章节的阅读进度和书签。') && mounted) {
                  await run(() => lib.deleteOffline(id));
                }
              case 'history':
                lib.clearHistory(chapterId: id);
            }
          }));

  Future<void> _quickRead(JsonMap book, List<JsonMap> chapters) async {
    final next = classicResumeChapter(chapters);
    if (next == null) return detail(book);
    await read(book, next['id'] as int);
  }

  Future<void> _editNote(JsonMap book) async {
    final id = book['id'] as int;
    final note = (lib.bookMeta(id)['note'] as String? ?? '').trim();
    final text = await prompt('作品备注', initial: note, help: '留空可清除备注');
    if (mounted && text != null) {
      lib.setBookNote(id, text);
      refreshView();
    }
  }

  Future<void> _showBookContextMenu(BuildContext ctx, Offset point,
      JsonMap book, List<JsonMap> chapters) async {
    final id = book['id'] as int;
    final online = book['source'] != 'local';
    final choice = await showClassicContextMenu(ctx, point, [
      const SuwayomiMenuItem(
          value: 'detail', label: '打开详情', icon: Icons.info_outline),
      SuwayomiMenuItem(
          value: 'read',
          label: '继续阅读',
          icon: Icons.play_arrow,
          enabled: chapters.isNotEmpty),
      const SuwayomiMenuItem(
          value: 'categories',
          label: '修改分类',
          icon: Icons.label_outline,
          dividerBefore: true),
      const SuwayomiMenuItem(
          value: 'note', label: '编辑备注', icon: Icons.edit_note),
      const SuwayomiMenuItem(
          value: 'mark', label: '全部标为已读', icon: Icons.done_all),
      if (online) ...[
        const SuwayomiMenuItem(
            value: 'update',
            label: '检查更新',
            icon: Icons.refresh,
            dividerBefore: true),
        const SuwayomiMenuItem(
            value: 'five', label: '下载未读 (5 话)', icon: Icons.download_outlined),
        const SuwayomiMenuItem(
            value: 'download', label: '下载全部未读', icon: Icons.download_outlined),
        const SuwayomiMenuItem(
            value: 'migrate', label: '迁移作品', icon: Icons.swap_horiz),
      ],
      const SuwayomiMenuItem(
          value: 'copy', label: '复制标题', icon: Icons.copy_outlined),
      const SuwayomiMenuItem(
          value: 'remove',
          label: '移出书架',
          icon: Icons.bookmark_remove_outlined,
          dividerBefore: true,
          destructive: true),
    ]);
    if (!mounted || choice == null || lib.isBookHidden(id)) return;
    switch (choice) {
      case 'detail':
        await detail(book);
      case 'read':
        await _quickRead(book, chapters);
      case 'categories':
        await categories(id);
      case 'note':
        await _editNote(book);
      case 'mark':
        lib.markChaptersRead(
            chapters.map((c) => c['id'] as int).toList(), true);
      case 'update':
        await run(() async {
          await lib.updateBook(book);
          notice('目录已刷新');
        });
      case 'five':
        notice('已加入下载队列 ${lib.enqueueUnreadDownloads(id, limit: 5)} 话');
      case 'download':
        notice('已加入下载队列 ${lib.enqueueUnreadDownloads(id)} 话');
      case 'migrate':
        await _openMigrateMangaPage(book);
      case 'copy':
        await copyMangaTitle(context, book['title'] as String);
      case 'remove':
        if (await confirm('移出书架？', '保留原文件和阅读进度。') && mounted) {
          lib.favorite(id, false);
          notice('已移出书架');
        }
    }
  }

  Future<void> _quickSwitcher() async {
    if (_quickSwitcherOpen || !mounted) return;
    _quickSwitcherOpen = true;
    try {
      final tabEntries = <(int, String, IconData)>[
        (0, '书架'.tl, Icons.auto_stories_outlined),
        (1, '更新'.tl, Icons.update_outlined),
        (2, '历史'.tl, Icons.history),
        (3, '浏览'.tl, Icons.explore_outlined),
        (4, '更多'.tl, Icons.more_horiz),
        (5, '下载队列'.tl, Icons.downloading_outlined),
        (6, '阅读统计'.tl, Icons.insights),
        (7, '更新日历'.tl, Icons.calendar_month_outlined),
        (8, '切换无痕模式'.tl, Icons.visibility_off_outlined),
        (9, '检查书架更新'.tl, Icons.refresh),
        (10, '备份与同步'.tl, Icons.cloud_sync_outlined),
        (11, '打开设置'.tl, Icons.settings_outlined),
        (12, '打开聚合搜索'.tl, Icons.travel_explore),
        (13, '随机打开一本漫画'.tl, Icons.shuffle),
        (14, '打开已下载漫画'.tl, Icons.offline_pin_outlined),
        (15, '打开库更新错误'.tl, Icons.error_outline),
        (16, '切换仅限已下载'.tl, Icons.filter_alt_outlined),
        (17, '切换显示/隐藏 18+'.tl, Icons.shield_outlined),
      ];
      final picked = await showDialog<_QuickPick>(
        context: context,
        builder: (_) => _QuickSwitcherDialog(
          tabs: tabEntries,
          library: lib,
          sources: lib.sources
              .where((s) =>
                  !lib.hiddenSources.contains(s['id']) &&
                  classicSourceEnabled(lib, s))
              .toList(),
          books: lib.rows('SELECT * FROM books WHERE favorite=1 AND id IN (${lib.visibleBookIdsSql}) ORDER BY id DESC'),
        ),
      );
      if (!mounted ||
          picked == null ||
          (prefs.appLockEnabled && !prefs.appUnlocked)) {
        return;
      }
      if (picked.kind == 'tab' && picked.tabIndex != null) {
        final idx = picked.tabIndex!;

        if (idx == 5) return await _openDownloadQueuePage();
        if (idx == 6) return await _openStatsPage();
        if (idx == 7) return await _openUpdateCalendarPage();
        if (idx == 8) return await prefs.setIncognitoMode(!prefs.incognitoMode);
        if (idx == 9) return await _runLibraryUpdate();
        if (idx == 10) return await _openSyncBackupPage();
        if (idx == 12) return await _openGlobalSearchPage();
        if (idx == 13) {
          final pick = lib.pickRandomBook();
          if (pick != null) await detail(pick);
          return;
        }
        if (idx == 14) return await _openDownloadedMangasPage();
        if (idx == 15) return await _openUpdateErrorsPage();
        if (idx == 16) {
          lib.setDownloadedOnly(!lib.downloadedOnly);
          return;
        }
        if (idx == 17) {
          lib.setShowNsfw(!lib.showNsfw);
          return;
        }
        if (idx == 11) {
          _openSettings();
          return;
        }

        final cb = widget.onSelectTab;
        if (cb != null) {
          cb(idx);
        } else {
          final label = tabEntries.firstWhere((t) => t.$1 == idx).$2;
          notice('请使用侧边栏切换至「$label」');
        }
      } else if (picked.kind == 'source' && picked.book != null && !busy) {
        final selectedId = picked.book!['id'] as String?;
        if (selectedId != null) await _openSourceBrowsePage(selectedId);
      } else if (picked.kind == 'book' && picked.book != null) {
        await detail(picked.book!);
      }
    } finally {
      _quickSwitcherOpen = false;
    }
  }

  Widget _continueReadingStrip(List<JsonMap> items) => Column(children: [
        Row(children: [
          Icon(Icons.history,
              size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 6),
          Text('继续阅读', style: Theme.of(context).textTheme.titleSmall),
          const Spacer(),
          IconButton(
              tooltip: '隐藏继续阅读',
              onPressed: () => setState(() => _hideContinueStrip = true),
              icon: const Icon(Icons.close, size: 17)),
        ]),
        SizedBox(
            height: 86,
            child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (ctx, i) {
                  final ch = items[i];
                  final book = _recentBook(ch);
                  return _chapterMenu(
                      ch,
                      ClassicContinueReadingCard(
                          library: lib,
                          book: book,
                          chapterName: ch['name'] as String,
                          page: ch['page'] as int? ?? 0,
                          totalPages: ch['total'] as int? ?? 0,
                          onTap: () => read(book, ch['id'] as int)));
                })),
      ]);

  Future<void> _importCookieHeader() => run(() async {
        final id = source;
        if (id == null) return;
        final raw = await prompt('粘贴站点 Cookie 头',
            help: '格式：name1=value1; name2=value2');
        if (raw == null || raw.isEmpty) return;
        final cookies = lib.parseCookieHeader(raw);
        if (cookies.isEmpty) {
          notice('未解析到有效的 Cookie');
          return;
        }
        final site = await lib.site(id);
        await lib.setSession(id, {'url': site['url'], 'cookies': cookies});
        notice('已导入 ${cookies.length} 个 Cookie');
      });
  Future<void> _manageSourcesDialog() {
    if (XboxGamepadService.instance.console.value) {
      return showDialog<void>(
        context: context,
        builder: (ctx) {
          final c = Theme.of(ctx).colorScheme;
          Widget pill(String label, {required Color bg, required Color fg}) =>
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 580, maxHeight: 620),
                child: Material(
                  color: c.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: c.outlineVariant),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.extension_rounded,
                                color: c.primary, size: 26),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '图源管理',
                                style: TextStyle(
                                  color: c.onSurface,
                                  fontSize: 21,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Text(
                              'A 操作 · B 返回',
                              style: TextStyle(
                                color: c.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Flexible(
                          child: ListenableBuilder(
                            listenable: lib,
                            builder: (ctx, _) {
                              final all = lib.sources;
                              if (all.isEmpty) {
                                return Center(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 32),
                                    child: Text(
                                      '尚未安装任何图源',
                                      style: TextStyle(
                                          color: c.onSurfaceVariant,
                                          fontSize: 15),
                                    ),
                                  ),
                                );
                              }
                              final pinned = lib.pinnedSources;
                              final hidden = lib.hiddenSources;
                              return ListView.separated(
                                shrinkWrap: true,
                                itemCount: all.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, i) {
                                  final s = all[i];
                                  final sid = s['id'] as String;
                                  final isPinned = pinned.contains(sid);
                                  final isHidden = hidden.contains(sid);
                                  return PadTile(
                                    preferred: i == 0,
                                    borderRadius: 14,
                                    onTap: () async {
                                      final actions = <PadMenuItem>[
                                        (
                                          label: isPinned ? '取消置顶' : '置顶',
                                          icon: isPinned
                                              ? Icons.push_pin_rounded
                                              : Icons.push_pin_outlined,
                                          run: () => lib.togglePinSource(sid),
                                        ),
                                        (
                                          label: isHidden ? '显示' : '隐藏',
                                          icon: isHidden
                                              ? Icons.visibility_rounded
                                              : Icons.visibility_off_outlined,
                                          run: () => lib.toggleHideSource(sid),
                                        ),
                                        (
                                          label: '图源设置',
                                          icon: Icons.tune_rounded,
                                          run: () {
                                            if (!busy) {
                                              unawaited(
                                                  _sourcePreferences(sid));
                                            }
                                          },
                                        ),
                                        (
                                          label: '复制 ID',
                                          icon: Icons.copy_rounded,
                                          run: () {
                                            unawaited(Clipboard.setData(
                                                ClipboardData(text: sid)));
                                            notice('已复制图源 ID');
                                          },
                                        ),
                                      ];
                                      final picked = await showPadMenu(
                                        ctx,
                                        actions,
                                        active: actions.first.label,
                                      );
                                      picked?.run();
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 12),
                                      decoration: BoxDecoration(
                                        color: c.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Row(
                                        children: [
                                          LanguageFlagIcon(
                                            lang: '${s['lang']}',
                                            width: 20,
                                            height: 14,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  '${s['name']}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: c.onSurface,
                                                    fontSize: 15.5,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${s['lang']} · $sid',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: c.onSurfaceVariant,
                                                    fontSize: 12.5,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (isPinned) ...[
                                            const SizedBox(width: 8),
                                            pill(
                                              '已置顶',
                                              bg: c.primaryContainer,
                                              fg: c.onPrimaryContainer,
                                            ),
                                          ],
                                          if (isHidden) ...[
                                            const SizedBox(width: 8),
                                            pill(
                                              '已隐藏',
                                              bg: c.surfaceContainerHighest,
                                              fg: c.onSurfaceVariant,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 16),
                        PadTile(
                          borderRadius: 12,
                          onTap: () => Navigator.of(ctx).pop(),
                          child: Container(
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '关闭',
                              style: TextStyle(
                                color: c.onSurface,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
              title: const Text('图源管理'),
              content: SizedBox(
                  width: 420,
                  child: ListenableBuilder(
                      listenable: lib,
                      builder: (ctx, _) {
                        final all = lib.sources;
                        if (all.isEmpty) {
                          return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: Center(child: Text('尚未安装任何图源')));
                        }
                        final pinned = lib.pinnedSources;
                        final hidden = lib.hiddenSources;
                        return ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 420),
                            child: ListView.builder(
                                shrinkWrap: true,
                                itemCount: all.length,
                                itemBuilder: (_, i) {
                                  final s = all[i];
                                  final sid = s['id'] as String;
                                  final isPinned = pinned.contains(sid);
                                  final isHidden = hidden.contains(sid);
                                  return _actions(
                                      {
                                        (isPinned ? '取消置顶' : '置顶图源'): () =>
                                            lib.togglePinSource(sid),
                                        '复制图源 ID': () => Clipboard.setData(
                                            ClipboardData(text: sid)),
                                      },
                                      ListTile(
                                          title: Text('${s['name']}'),
                                          subtitle: Row(
                                              children: [
                                                LanguageFlagIcon(
                                                  lang: '${s['lang']}',
                                                  width: 16,
                                                  height: 11,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    '${s['lang']} · $sid',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ]),
                                          trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                    tooltip: isPinned
                                                        ? '取消置顶'
                                                        : '置顶图源',
                                                    icon: Icon(isPinned
                                                        ? Icons.push_pin
                                                        : Icons
                                                            .push_pin_outlined),
                                                    onPressed: () => lib
                                                        .togglePinSource(sid)),
                                                IconButton(
                                                    tooltip: isHidden
                                                        ? '显示图源'
                                                        : '隐藏图源',
                                                    icon: Icon(isHidden
                                                        ? Icons
                                                            .visibility_off_outlined
                                                        : Icons
                                                            .visibility_outlined),
                                                    onPressed: () {
                                                      lib.toggleHideSource(sid);
                                                    }),
                                              ])));
                                }));
                      })),
              actions: [
                FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('完成'))
              ]));
  }

  Widget _groupHeader(BuildContext ctx, String label, int count) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(children: [
        Flexible(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                    color: Theme.of(ctx).colorScheme.primary,
                    fontWeight: FontWeight.w700))),
        const SizedBox(width: 8),
        classicMetaPill(ctx, '$count'),
        const SizedBox(width: 10),
        const Expanded(child: Divider()),
      ]));

  void _toggleBook(int id) => setState(() {
        _selectMode = true;
        if (!_selectedBooks.add(id)) _selectedBooks.remove(id);
      });

  _ShelfRenderSnapshot _makeShelfSnapshot() {
    final categoryTags = _displayFlag('categoryTags', false);
    final pluginsByJar = <String, JsonMap>{
      for (final plugin in lib.plugins)
        if (plugin['jar'] is String) plugin['jar'] as String: plugin,
    };
    final sourceIconsById = <String, ({String? path, String? url})>{};
    for (final s in lib.sources) {
      final sid = s['id']?.toString() ?? '';
      if (sid.isEmpty) continue;
      final plugin = pluginsByJar[s['jar']];
      if (plugin == null) continue;
      final rawPath = (plugin['iconPath'] ?? '').toString().trim();
      final rawUrl =
          (plugin['iconUrl'] ?? plugin['icon'] ?? '').toString().trim();
      if (rawPath.isNotEmpty || rawUrl.isNotEmpty) {
        sourceIconsById[sid] = (
          path: rawPath.isNotEmpty ? rawPath : null,
          url: rawUrl.isNotEmpty ? rawUrl : null,
        );
      }
    }
    return (
      countsByBook: lib.shelfCountsMap(),
      sourcesById: {
        for (final s in lib.sources) (s['id']?.toString() ?? ''): s,
      },
      sourceIconsById: sourceIconsById,
      labelsByBook:
          categoryTags ? lib.bookLabelsMap() : const <int, List<String>>{},
      showTitleOverlay: lib.option('ui.display') != 'cover',
      compact:
          prefs.compactCardDensity || lib.option('ui.density') == 'compact',
      unreadBadge: showUnreadBadge,
      downloadedBadge: showDownloadedBadge,
      sourceBadge: showSourceBadge,
      localBadge: _displayFlag('local'),
      langBadge: _displayFlag('lang', false),
      categoryTags: categoryTags,
      quickRead: _displayFlag('quickRead'),
    );
  }

  String _sourceLabelFromMap(JsonMap b, Map<String, JsonMap> sourcesById) {
    final src = (b['source'] as String?) ?? '';
    if (src == 'local') return '本地';
    return (sourcesById[src]?['name'] as String?) ?? src;
  }

  Widget _buildBookListCard(
    BuildContext ctx,
    JsonMap b,
    _ShelfRenderSnapshot snap,
  ) {
    final int bookId = b['id'] as int;
    final selected = _selectMode && _selectedBooks.contains(bookId);
    final counts =
        snap.countsByBook[bookId] ?? (total: 0, unread: 0, downloaded: 0);
    final unreadCount = counts.unread;
    final downloadedCount = counts.downloaded;
    final subtitleParts = <String>[
      '${counts.total} 章',
      if (snap.unreadBadge) unreadCount == 0 ? '已读完' : '$unreadCount 未读',
      if (snap.downloadedBadge && downloadedCount > 0) '$downloadedCount 离线',
      if (snap.sourceBadge) _sourceLabelFromMap(b, snap.sourcesById),
    ];

    return GestureDetector(
        onSecondaryTapUp: _selectMode
            ? null
            : (e) => _showBookContextMenu(
                ctx, e.globalPosition, b, lib.chapters(b['id'])),
        child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            hoverColor: Theme.of(ctx).colorScheme.primary.withValues(alpha: 0.05),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            leading: classicCoverThumb(ctx, lib, b, width: 44, height: 60),
            selected: selected,
            title:
                Text(b['title'], maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(subtitleParts.join(' · '),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: _selectMode
                ? Icon(selected ? Icons.check_circle : Icons.circle_outlined)
                : IconButton(
                    tooltip: '快捷阅读',
                    icon: const Icon(Icons.play_circle_outline),
                    onPressed: () => _quickRead(b, lib.chapters(b['id']))),
            onLongPress: () => _toggleBook(bookId),
            onTap: () => _selectMode ? _toggleBook(bookId) : detail(b)));
  }

  Widget bookList(List<JsonMap> items) {
    if (items.isEmpty) {
      return empty(
          Icons.auto_stories_outlined,
          query.text.isEmpty ? '书架还是空的' : '没有匹配的漫画',
          '导入图片目录、CBZ 或 ZIP，也可以到「浏览」安装图源。');
    }
    final snap = _makeShelfSnapshot();
    if (groupBy != 'none') {
      final groups = lib.groupBooks(items, groupBy);
      return classicCenteredBody(
        maxWidth: 1040,
        child: CustomScrollView(controller: _shelfScroll, slivers: [
          for (final g in groups) ...[
            if (g.key.isNotEmpty)
              SliverToBoxAdapter(
                  child: _groupHeader(context, g.key, g.value.length)),
            SliverList.separated(
                separatorBuilder: (_, __) =>
                    const Divider(indent: 68, height: 1),
                itemCount: g.value.length,
                itemBuilder: (ctx, i) =>
                    _buildBookListCard(ctx, g.value[i], snap)),
          ],
        ]),
      );
    }
    return classicCenteredBody(
      maxWidth: 1040,
      child: ListView.separated(
          separatorBuilder: (_, __) => const Divider(indent: 68, height: 1),
          controller: _shelfScroll,
          padding: const EdgeInsets.only(top: 8),
          itemCount: items.length,
          itemBuilder: (ctx, i) => _buildBookListCard(ctx, items[i], snap)),
    );
  }

  Widget _buildBookGridCard(
    BuildContext ctx,
    JsonMap b,
    _ShelfRenderSnapshot snap,
  ) {
    final id = b['id'] as int;
    final src = (b['source'] as String?) ?? '';
    final counts =
        snap.countsByBook[id] ?? (total: 0, unread: 0, downloaded: 0);
    final icon = snap.sourceIconsById[src];
    return ClassicMangaCard(
        key: ValueKey(id),
        library: lib,
        book: b,
        selected: _selectedBooks.contains(id),
        selectMode: _selectMode,
        showTitleOverlay: snap.showTitleOverlay,
        compact: snap.compact,
        unreadCount: snap.unreadBadge ? counts.unread : null,
        downloadedCount: snap.downloadedBadge ? counts.downloaded : null,
        showSourceBadge: snap.sourceBadge,
        sourceBadge:
            snap.sourceBadge ? _sourceLabelFromMap(b, snap.sourcesById) : null,
        sourceIconPath: icon?.path,
        sourceIconUrl: icon?.url,
        isLocal: snap.localBadge && src == 'local',
        langBadge: snap.langBadge
            ? (snap.sourcesById[src]?['lang'] as String?)
            : null,
        categoryTag: snap.categoryTags
            ? (snap.labelsByBook[id] ?? const <String>[]).join(' · ')
            : null,
        onTap: () => _selectMode ? _toggleBook(id) : detail(b),
        onLongPress: () => _toggleBook(id),
        onSecondaryTapUp: _selectMode
            ? null
            : (e) => _showBookContextMenu(
                ctx, e.globalPosition, b, lib.chapters(b['id'])),
        onQuickRead: !snap.quickRead || _selectMode || counts.total == 0
            ? null
            : () => _quickRead(b, lib.chapters(b['id'])));
  }

  Widget grid(List<JsonMap> items, double width) {
    if (items.isEmpty) return bookList(items);

    final snap = _makeShelfSnapshot();
    final double maxExtent = switch (lib.option('ui.density', 'standard')) {
      'compact' => 150,
      'comfortable' => 260,
      _ => 204,
    };
    final double aspectRatio = panoramaCover ? 1.18 : 0.63;
    // Constrain only the rendered count. Widening the pane restores the preference.
    final minimum = MediaQuery.textScalerOf(context).scale(panoramaCover ? 146 : 108);
    final fittingColumns = ((width + 14) / (minimum + 14)).floor().clamp(1, 10);
    final SliverGridDelegate delegate = gridColumns >= 1 && gridColumns <= 10
        ? SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridColumns.clamp(1, fittingColumns),
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: aspectRatio)
        : SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: maxExtent,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: aspectRatio);
    if (groupBy != 'none') {
      final groups = lib.groupBooks(items, groupBy);
      return CustomScrollView(controller: _shelfScroll, slivers: [
        for (final g in groups) ...[
          if (g.key.isNotEmpty)
            SliverToBoxAdapter(
                child: _groupHeader(context, g.key, g.value.length)),
          SliverGrid(
              delegate: SliverChildBuilderDelegate(
                  (ctx, i) => _buildBookGridCard(ctx, g.value[i], snap),
                  childCount: g.value.length),
              gridDelegate: delegate),
        ],
      ]);
    }
    return GridView.builder(
        controller: _shelfScroll,
        padding: const EdgeInsets.only(top: 12),
        gridDelegate: delegate,
        itemCount: items.length,
        itemBuilder: (ctx, i) => _buildBookGridCard(ctx, items[i], snap));
  }

  Widget _updatesView() {
    final unreadOnly = _updatesFilter.contains('未读');
    final bookmarkedOnly = _updatesFilter.contains('已加书签');
    final offlineOnly = _updatesFilter.contains('已下载');
    final excludedScanlators = _updatesFilter.contains('排除屏蔽组')
        ? lib.filteredScanlators
        : const <String>{};
    final totalCount = lib.recentCount(
      unreadOnly: unreadOnly,
      startedOnly: _updatesFilter.contains('已开始'),
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
    );
    final filtered = lib.recent(
      unreadOnly: unreadOnly,
      startedOnly: _updatesFilter.contains('已开始'),
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
      limit: _updatesLimit,
    );
    final hasMore = filtered.length < totalCount;
    final entries = <({String? header, JsonMap? item})>[];
    final counts = <String, int>{};
    final errors = lib.updateErrors;
    String? currentHeader;
    for (final ch in filtered) {
      final label = _updateDateGroupLabel(ch['added'] as int? ?? 0);
      counts.update(label, (n) => n + 1, ifAbsent: () => 1);
      if (label != currentHeader) {
        currentHeader = label;
        entries.add((header: label, item: null));
      }
      entries.add((header: null, item: ch));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_updatingLibrary)
        Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Expanded(
                  child: LinearProgressIndicator(
                      value: _updateTotal > 0
                          ? (_updateDone / _updateTotal).clamp(0.0, 1.0)
                          : null)),
              const SizedBox(width: 10),
              Text('$_updateDone / $_updateTotal',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(width: 4),
              TextButton(
                  onPressed: _cancelLibraryUpdate
                      ? null
                      : () => setState(() => _cancelLibraryUpdate = true),
                  child: const Text('停止')),
            ])),
      if (errors.isNotEmpty)
        Container(
            decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Icon(Icons.error_outline,
                  color: Theme.of(context).colorScheme.error),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      '${errors.length} 条更新错误 · ${errors.first['book']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis)),
              TextButton(
                  onPressed: _openUpdateErrorsPage, child: const Text('查看全部')),
              TextButton(
                  onPressed: lib.clearUpdateErrors, child: const Text('全部清除')),
            ])),
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.done_all, size: 16),
              label: Text(
                '全部标记已读 (${filtered.where((c) => c['finished'] != 1).length})',
              ),
              onPressed: filtered.isEmpty
                  ? null
                  : () {
                      final ids = filtered
                          .where((c) => c['finished'] != 1)
                          .map((c) => c['id'] as int)
                          .toList();
                      if (ids.isEmpty) {
                        notice('当前列表没有未读章节');
                        return;
                      }
                      lib.markChaptersRead(ids, true);
                      notice('已标记 ${ids.length} 话为已读');
                    },
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.download, size: 16),
              label: Text(
                '下载未下载 (${filtered.where((c) => c['finished'] != 1 && c['offline'] == null && c['source'] != 'local').length})',
              ),
              onPressed: filtered.isEmpty
                  ? null
                  : () {
                      var queued = 0;
                      for (final ch in filtered) {
                        if (ch['finished'] == 1 ||
                            ch['offline'] != null ||
                            ch['source'] == 'local') {
                          continue;
                        }
                        lib.enqueueDownload(_recentBook(ch), ch);
                        queued++;
                      }
                      notice(queued > 0
                          ? '已加入下载队列 $queued 话'
                          : '没有可下载的在线未读章节');
                    },
            ),
          ],
        ),
      ),
      if (_updatesFilterOpen || _updatesFilter.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final f in const ['全部', '未读', '已开始', '已下载', '已加书签', '排除屏蔽组'])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                      label: Text(f),
                      visualDensity: VisualDensity.compact,
                      selected: f == '全部'
                          ? _updatesFilter.isEmpty
                          : _updatesFilter.contains(f),
                      onSelected: (_) => setState(() {
                            if (f == '全部') {
                              _updatesFilter.clear();
                            } else if (!_updatesFilter.add(f)) {
                              _updatesFilter.remove(f);
                            }
                            _updatesLimit = _recentPageSize;
                          })),
                ),
            ]),
          ),
        ),
      Expanded(
          child: filtered.isEmpty
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    empty(
                        Icons.collections_bookmark_outlined,
                        '暂无更新记录',
                        _updatesFilter.isEmpty
                            ? '阅读或更新章节后会显示在这里。'
                            : '当前筛选条件下没有章节。'),
                    if (hasMore) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () =>
                            setState(() => _updatesLimit += _recentPageSize),
                        child:
                            Text('加载更多（已显示 ${filtered.length} / $totalCount）'),
                      ),
                    ],
                  ],
                )
              : classicCenteredBody(
                  maxWidth: 1040,
                  child: ListView.builder(
                      itemCount: entries.length + (hasMore ? 1 : 0),
                      itemBuilder: (ctx, i) {
                        if (i == entries.length) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: OutlinedButton(
                                onPressed: () => setState(
                                    () => _updatesLimit += _recentPageSize),
                                child: Text(
                                    '加载更多（已显示 ${filtered.length} / $totalCount）'),
                              ),
                            ),
                          );
                        }
                        final entry = entries[i];

                        if (entry.header != null) {
                          return _groupHeader(
                              ctx, entry.header!, counts[entry.header]!);
                        }
                        final ch = entry.item!;
                        final id = ch['id'] as int;
                        final b = _recentBook(ch);
                        final finished = ch['finished'] == 1;
                        final offline = ch['offline'] != null;
                        return _chapterMenu(
                            ch,
                            ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 5),
                                hoverColor: Theme.of(ctx)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.05),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                leading: classicCoverThumb(ctx, lib, b,
                                    width: 42, height: 58),
                                title: Text(b['title'],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(ch['name'],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if ((ch['visited'] as int? ?? 0) > 0)
                                        Text('${ch['page']} / ${ch['total']}'),
                                      IconButton(
                                          tooltip: finished ? '标为未读' : '标为已读',
                                          icon: Icon(
                                            finished
                                                ? Icons.check_circle
                                                : Icons.radio_button_unchecked,
                                            color: finished
                                                ? Theme.of(ctx)
                                                    .colorScheme
                                                    .primary
                                                : null,
                                          ),
                                          onPressed: () => lib
                                              .markChaptersRead(
                                                  [id], !finished)),
                                      if (offline)
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 10),
                                          child: Icon(
                                            Icons.check,
                                            color: Color(0xFF4CAF50),
                                            size: 20,
                                          ),
                                        )
                                      else if (b['source'] != 'local')
                                        IconButton(
                                            tooltip: '下载章节',
                                            icon: const Icon(
                                                Icons.download_outlined),
                                            onPressed: () =>
                                                lib.enqueueDownload(b, ch)),
                                    ]),
                                onTap: () => detail(b)));
                      }),
                )),
    ]);
  }

  JsonMap _recentBook(JsonMap ch) => {
        'id': ch['book'],
        'title': ch['title'],
        'favorite': ch['favorite'],
        'source': ch['source'],
        'url': ch['book_url'],
        'cover': ch['cover']
      };

  Widget _historyView() {
    final queryText = _historyQuery.text.trim();
    final unfinishedOnly = _historyFilter.contains('未读完');
    final unreadOnly = _historyFilter.contains('作品有未读');
    final notInLibraryOnly = _historyFilter.contains('不在书架');
    final totalCount = lib.recentCount(
      history: true,
      deduplicateBooks: true,
      query: queryText,
      unfinishedOnly: unfinishedOnly,
      unreadOnly: unreadOnly,
      notInLibraryOnly: notInLibraryOnly,
    );
    final filtered = lib.recent(
      history: true,
      deduplicateBooks: true,
      query: queryText,
      unfinishedOnly: unfinishedOnly,
      unreadOnly: unreadOnly,
      notInLibraryOnly: notInLibraryOnly,
      limit: _historyLimit,
    );
    final hasMore = filtered.length < totalCount;
    final hasActiveFilter = queryText.isNotEmpty || _historyFilter.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            if (_selectHistory) ...[
              TextButton(
                  onPressed: () => setState(() {
                        _historyIds
                            .addAll(filtered.map((c) => c['book'] as int));
                      }),
                  child: const Text('全选')),
              TextButton(
                  onPressed: () => setState(() {
                        for (final ch in filtered) {
                          final id = ch['book'] as int;
                          if (!_historyIds.add(id)) _historyIds.remove(id);
                        }
                      }),
                  child: const Text('反选')),
              TextButton(
                  onPressed: _historyIds.isEmpty
                      ? null
                      : () {
                          lib.batchFavorite(
                              _historyIds.where((id) => !lib.isBookHidden(id)),
                              true);
                          setState(() {
                            _historyIds.clear();
                            _selectHistory = false;
                          });
                        },
                  child: const Text('批量加入书架')),
              TextButton(
                  onPressed: _historyIds.isEmpty
                      ? null
                      : () async {
                          if (!await confirm(
                                  '清除所选历史？', '将清除所选作品的全部历史，保留收藏和离线文件。') ||
                              !mounted) {
                            return;
                          }
                          lib.clearBookHistories(_historyIds);
                          setState(() {
                            _historyIds.clear();
                            _selectHistory = false;
                          });
                        },
                  child: Text('清除所选（${_historyIds.length}）')),
            ],
            for (final f in const ['全部', '未读完', '作品有未读', '不在书架'])
              ChoiceChip(
                  label: Text(f),
                  visualDensity: VisualDensity.compact,
                  selected: f == '全部'
                      ? _historyFilter.isEmpty
                      : _historyFilter.contains(f),
                  onSelected: (_) => setState(() {
                        if (f == '全部') {
                          _historyFilter.clear();
                        } else if (!_historyFilter.add(f)) {
                          _historyFilter.remove(f);
                        }
                        _historyLimit = _recentPageSize;
                      })),
          ])),
      const SizedBox(height: 6),
      Expanded(
          child: filtered.isEmpty
              ? empty(Icons.history, hasActiveFilter ? '没有匹配的历史记录' : '暂无记录',
                  hasActiveFilter ? '尝试调整搜索词或筛选条件。' : '阅读章节后会显示在这里。')
              : classicCenteredBody(
                  maxWidth: 1040,
                  child: ListView.separated(
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, indent: 72),
                      itemCount: filtered.length + (hasMore ? 1 : 0),
                      itemBuilder: (ctx, i) {
                        if (i == filtered.length) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: OutlinedButton(
                                onPressed: () => setState(
                                    () => _historyLimit += _recentPageSize),
                                child: Text(
                                    '加载更多（已显示 ${filtered.length} / $totalCount）'),
                              ),
                            ),
                          );
                        }
                        final ch = filtered[i];
                        final bookId = ch['book'] as int;

                        final b = _recentBook(ch);
                        final visited = ch['visited'] as int;
                        final subtitle =
                            "${ch['name']} · ${_formatDateTime(visited)} · 第 ${ch['page']} 页";
                        void toggle() => setState(() {
                              _selectHistory = true;
                              if (!_historyIds.add(bookId)) {
                                _historyIds.remove(bookId);
                              }
                            });
                        final tile = ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 7),
                            hoverColor: Theme.of(ctx)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.05),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            leading: classicCoverThumb(ctx, lib, b,
                                width: 46, height: 64),
                            title: Text(b['title'],
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(subtitle,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            trailing: _selectHistory
                                ? Checkbox(
                                    value: _historyIds.contains(bookId),
                                    onChanged: (_) => toggle())
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (b['favorite'] != 1)
                                        TextButton(
                                            onPressed: () {
                                              lib.favorite(bookId, true);
                                              notice('已加入书架');
                                            },
                                            child: const Text('加入书架')),
                                      IconButton(
                                          tooltip: '清除历史',
                                          onPressed: () =>
                                              lib.clearBookHistories([bookId]),
                                          icon:
                                              const Icon(Icons.delete_outline)),
                                    ]),
                            onTap: _selectHistory ? toggle : () => detail(b),
                            onLongPress: toggle);
                        return _selectHistory ? tile : _chapterMenu(ch, tile);
                      }),
                )),
    ]);
  }

  Widget browse() {
    final pinned = lib.pinnedSources;
    final hidden = lib.hiddenSources;
    final sources = [
      for (final s in lib.sources)
        if (!hidden.contains(s['id']) && classicSourceEnabled(lib, s)) s
    ]..sort((a, b) {
        final ap = pinned.contains(a['id']) ? 0 : 1;
        final bp = pinned.contains(b['id']) ? 0 : 1;
        return ap.compareTo(bp);
      });

    final pluginsByJar = <String, JsonMap>{
      for (final plugin in lib.plugins)
        if (plugin['jar'] is String) plugin['jar'] as String: plugin,
    };
    final term = _browseSearchController.text.trim().toLowerCase();
    final sourceLangCounts = <String, int>{};
    for (final s in sources) {
      final norm = normalizeLangCode(s['lang']?.toString());
      sourceLangCounts[norm] = (sourceLangCounts[norm] ?? 0) + 1;
    }
    final availableSourceLangs = sortLangCodes(sourceLangCounts.keys);
    final chipSourceLangs = sortLangCodes({
      ...availableSourceLangs,
      ..._sourceLangFilter,
    });
    Widget buildSourceCard(BuildContext ctx, JsonMap s) {
      final cs = Theme.of(ctx).colorScheme;
      final id = s['id'] as String;
      final pin = pinned.contains(id);
      final ownerPlugin = pluginsByJar[s['jar']];
      final hasIcon = ownerPlugin != null &&
          (((ownerPlugin['iconPath'] ?? '').toString().trim().isNotEmpty) ||
              ((ownerPlugin['iconUrl'] ?? '').toString().trim().isNotEmpty));
      void open() => _openSourceBrowsePage(id, sourceName: s['name']);
      return _actions(
        {
          '打开图源': open,
          (pin ? '取消置顶' : '置顶图源'): () => lib.togglePinSource(id),
          '复制图源 ID': () => Clipboard.setData(ClipboardData(text: id)),
          '隐藏图源': () => lib.toggleHideSource(id),
        },
        Material(
          color: classicCardSurface(ctx),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: classicSubtleBorder(ctx)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            hoverColor: cs.primary.withValues(alpha: 0.05),
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  hasIcon
                      ? _entryAvatar(ownerPlugin)
                      : classicSourceIconFrame(ctx),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s['name'],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              classicLangMetaPill(ctx, '${s['lang']}'),
                              if (lib.option('site.latest.$id') == '1') ...[
                                const SizedBox(width: 6),
                                classicMetaPill(ctx, '支持最新'),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: pin ? '取消置顶' : '置顶图源',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          pin ? Icons.push_pin : Icons.push_pin_outlined,
                          size: 20,
                        ),
                        onPressed: () => lib.togglePinSource(id),
                      ),
                      IconButton(
                        tooltip: '图源设置',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.settings_outlined, size: 20),
                        onPressed: busy ? null : () => _sourcePreferences(id),
                      ),
                      IconButton(
                        tooltip: '打开图源',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.chevron_right, size: 20),
                        onPressed: open,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget sourceList(bool pinsOnly) {
      final list = sources
          .where((s) => pinsOnly
              ? pinned.contains(s['id'])
              : (_sourceLangFilter.isEmpty ||
                      _sourceLangFilter
                          .contains(normalizeLangCode(s['lang']?.toString()))) &&
                  "${s['name']} ${s['lang']} ${s['id']}"
                      .toLowerCase()
                      .contains(term))
          .toList();
      final showLangStrip = !pinsOnly &&
          (availableSourceLangs.length > 1 || _sourceLangFilter.isNotEmpty);
      return Column(children: [
        if (!pinsOnly)
          classicCenteredBody(
            maxWidth: 1440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _searchBar(_browseSearchController, '搜索图源'),
                if (showLangStrip)
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(bottom: 6),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            label: const Text('全部'),
                            visualDensity: VisualDensity.compact,
                            selected: _sourceLangFilter.isEmpty,
                            onSelected: (_) =>
                                setState(() => _sourceLangFilter.clear()),
                          ),
                        ),
                        for (final lang in chipSourceLangs)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: FilterChip(
                              avatar: LanguageFlagIcon(
                                lang: lang,
                                width: 16,
                                height: 11,
                              ),
                              label: Text(
                                '${langShortLabel(lang)} (${sourceLangCounts[lang] ?? 0})',
                              ),
                              visualDensity: VisualDensity.compact,
                              selected: _sourceLangFilter.contains(lang),
                              onSelected: (selected) => setState(() {
                                if (selected) {
                                  _sourceLangFilter.add(lang);
                                } else {
                                  _sourceLangFilter.remove(lang);
                                }
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
            child: list.isEmpty
                ? empty(Icons.public, pinsOnly ? '暂无置顶图源' : '没有可用图源',
                    pinsOnly ? '在图源列表点击图钉即可置顶。' : '查看插件或调整搜索条件。')
                : LayoutBuilder(builder: (ctx, constraints) {
                    final w = constraints.maxWidth;
                    if (w < 900) {
                      return ListView.separated(
                        padding: const EdgeInsets.only(top: 6, bottom: 12),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (itemCtx, i) =>
                            buildSourceCard(itemCtx, list[i]),
                      );
                    }
                    final cols = w >= 1500 ? 3 : 2;
                    return classicCenteredBody(
                      maxWidth: 1680,
                      child: GridView.builder(
                        padding: const EdgeInsets.only(top: 6, bottom: 12),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 10,
                          mainAxisExtent: 76,
                        ),
                        itemCount: list.length,
                        itemBuilder: (itemCtx, i) =>
                            buildSourceCard(itemCtx, list[i]),
                      ),
                    );
                  })),
      ]);
    }

    final hidePins = prefs.browseHideFeedTab;
    final pinsFirst = prefs.browseFeedTabFirst && !hidePins;
    return DefaultTabController(
        length: hidePins ? 3 : 4,
        child: Column(children: [
          classicCenteredBody(
            maxWidth: 1680,
            child: SizedBox(
              width: double.infinity,
              child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerHeight: 0,
                  tabs: [
                    if (pinsFirst) Tab(text: '已置顶'.tl),
                    Tab(text: '图源'.tl),
                    if (!hidePins && !pinsFirst) Tab(text: '已置顶'.tl),
                    Tab(text: '插件'.tl),
                    Tab(text: '迁移'.tl)
                  ]),
            ),
          ),
          const Divider(height: 1),
          Expanded(
              child: TabBarView(children: [
            if (pinsFirst) sourceList(true),
            sourceList(false),
            if (!hidePins && !pinsFirst) sourceList(true),
            _pluginsTabView(),
            _migrationList(),
          ])),
        ]));
  }

  Future<void> _sourcePreferences(String sid) async {
    final previous = source;
    source = sid;
    try {
      await preferences();
    } finally {
      source = previous;
    }
  }

  Widget _migrationList() {
    final groups = <String, List<JsonMap>>{};
    for (final b in lib.rows(
        'SELECT * FROM books WHERE favorite=1 AND id IN (${lib.visibleBookIdsSql}) ORDER BY title')) {
      if (b['source'] == 'local') continue;
      (groups[b['source']] ??= []).add(b);
    }
    return classicCenteredBody(
      maxWidth: 1040,
      child: ListView(children: [
        ListTile(
            hoverColor:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.05),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            leading: classicIconBadge(context, Icons.swap_horiz),
            title: const Text('迁移中心'),
            trailing: const Icon(Icons.chevron_right),
            onTap: busy ? null : migrationCenter),
        for (final g in groups.entries)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: classicGroupCard(context, children: [
                ExpansionTile(
                    key: PageStorageKey(g.key),
                    leading: classicSourceIconFrame(context),
                    title: Text(_sourceDisplayLabel(g.value.first)),
                    subtitle: Align(
                        alignment: Alignment.centerLeft,
                        child: classicMetaPill(context, '${g.value.length} 本')),
                    children: [
                      for (final b in g.value)
                        ListTile(
                            hoverColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.05),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            title: Text(b['title']),
                            onTap: () => detail(b),
                            trailing: TextButton(
                                onPressed: () => _openMigrateMangaPage(b),
                                child: const Text('迁移'))),
                    ]),
              ])),
      ]),
    );
  }

  void _openSettings() => Navigator.of(context).push(SettingsPage.route());

  Widget _buildImportSplitButton() {
    final cs = Theme.of(context).colorScheme;
    final isApk = _importMode == 'apk';
    final disabled = busy;
    return Material(
      color: disabled ? cs.surfaceContainerHighest : cs.primary,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: disabled
                ? null
                : () => install(extensions: isApk ? const ['apk'] : const ['jar']),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isApk ? Icons.android : Icons.file_open_outlined,
                    size: 17,
                    color: disabled ? cs.outline : cs.onPrimary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isApk ? '导入 APK' : '导入 .jar',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: disabled ? cs.outline : cs.onPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 22,
            color:
                (disabled ? cs.outline : cs.onPrimary).withValues(alpha: 0.3),
          ),
          PopupMenuButton<String>(
            tooltip: '切换导入格式',
            enabled: !disabled,
            padding: EdgeInsets.zero,
            onSelected: (mode) => setState(() => _importMode = mode),
            itemBuilder: (_) => [
              CheckedPopupMenuItem<String>(
                value: 'apk',
                checked: isApk,
                child: const Text('导入 APK'),
              ),
              CheckedPopupMenuItem<String>(
                value: 'jar',
                checked: !isApk,
                child: const Text('导入通用 .jar'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
              child: Icon(
                Icons.arrow_drop_down,
                size: 18,
                color: disabled ? cs.outline : cs.onPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadRepoCatalogsInternal({bool showFeedback = true}) async {
    final repos = lib.repos;
    if (repos.isEmpty) {
      if (!mounted) return;
      setState(() {
        _repoCatalogEntries = const [];
        _extNotice = null;
      });
      if (showFeedback) notice('尚未添加插件仓库');
      return;
    }
    final merged = <JsonMap>[];
    final errors = <String>[];
    for (final repo in repos) {
      final url = repo['url'] as String;
      try {
        merged.addAll(await lib.catalog(url));
      } catch (e) {
        errors.add('$e');
      }
    }
    if (!mounted) return;
    setState(() {
      _repoCatalogEntries = merged;
      final upgradable = merged.where(lib.upgrade).length;
      if (errors.isNotEmpty) {
        _extNotice = merged.isEmpty
            ? '获取仓库列表失败（${errors.length} 个仓库）：${errors.first}'
            : '已加载 ${merged.length} 个仓库插件，${errors.length} 个仓库失败：${errors.first}';
      } else if (upgradable > 0) {
        _extNotice = '已加载 ${merged.length} 个仓库插件，检测到 $upgradable 个可用更新';
      } else if (merged.isNotEmpty) {
        _extNotice = '已加载 ${merged.length} 个仓库插件，所有已安装插件均为最新版本';
      } else {
        _extNotice = '仓库索引为空';
      }
    });
    if (showFeedback && _extNotice != null) notice(_extNotice!);
  }

  Future<void> _refreshAllRepoCatalogs({bool showFeedback = true}) =>
      run(() => _loadRepoCatalogsInternal(showFeedback: showFeedback));

  Widget _pluginsTabView() {
    if (!_repoCatalogAutoLoaded &&
        lib.repos.isNotEmpty &&
        _repoCatalogEntries.isEmpty &&
        !busy) {
      _repoCatalogAutoLoaded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !busy &&
            lib.repos.isNotEmpty &&
            _repoCatalogEntries.isEmpty) {
          unawaited(_refreshAllRepoCatalogs(showFeedback: false));
        }
      });
    }
    final cs = Theme.of(context).colorScheme;
    final installedByPkg = <String, JsonMap>{};
    for (final plugin in lib.plugins) {
      final pkg = (plugin['pkg'] ?? plugin['jar'] ?? '').toString();
      if (pkg.isNotEmpty) installedByPkg[pkg] = plugin;
    }

    // Build unified extension list combining installed plugins and repo entries.
    final unified = <JsonMap>[];
    final seenPkgs = <String>{};
    String pickNonEmpty(dynamic primary, dynamic fallback) {
      final a = (primary ?? '').toString().trim();
      if (a.isNotEmpty) return a;
      return (fallback ?? '').toString().trim();
    }

    for (final plugin in lib.plugins) {
      final pkg = (plugin['pkg'] ?? plugin['jar'] ?? '').toString();
      seenPkgs.add(pkg);
      JsonMap? repoMatch;
      for (final entry in _repoCatalogEntries) {
        if ((entry['pkg'] ?? '').toString() == pkg) {
          repoMatch = entry;
          break;
        }
      }
      unified.add({
        ...?repoMatch,
        ...plugin,
        'name': pickNonEmpty(plugin['name'], repoMatch?['name']),
        'pkg': pickNonEmpty(plugin['pkg'], repoMatch?['pkg']),
        'lang': pickNonEmpty(plugin['lang'], repoMatch?['lang']),
        'version': pickNonEmpty(plugin['version'], repoMatch?['version']),
        'repo': pickNonEmpty(plugin['repo'], repoMatch?['repo']),
        'iconPath': pickNonEmpty(plugin['iconPath'], repoMatch?['iconPath']),
        'iconUrl': pickNonEmpty(plugin['iconUrl'], repoMatch?['iconUrl']),
        'nsfw': _SourceControls._isNsfwEntry(plugin) ||
            (repoMatch != null && _SourceControls._isNsfwEntry(repoMatch)),
        '_installed': true,
        '_upgrade': repoMatch != null && lib.upgrade(repoMatch),
        '_repoEntry': repoMatch,
        '_localPlugin': plugin,
      });
    }
    for (final entry in _repoCatalogEntries) {
      final pkg = (entry['pkg'] ?? '').toString();
      if (seenPkgs.contains(pkg)) continue;
      if (!lib.showNsfw && _SourceControls._isNsfwEntry(entry)) continue;
      seenPkgs.add(pkg);
      unified.add({
        ...entry,
        '_installed': lib.package(entry) != null,
        '_upgrade': lib.upgrade(entry),
        '_repoEntry': entry,
      });
    }

    final repoUrls = <String>{
      for (final r in lib.repos)
        if ((r['url'] ?? '').toString().trim().isNotEmpty)
          r['url'].toString(),
      for (final item in unified)
        if ((item['repo'] ?? '').toString().trim().isNotEmpty)
          item['repo'].toString(),
    };
    final repoNames = buildExtensionRepoDisplayNames(repoUrls);

    final extLangCounts = <String, int>{};
    for (final item in unified) {
      final itemLangs = _SourceControls._entryLanguages(item)
          .map(normalizeLangCode)
          .toSet();
      for (final code in itemLangs) {
        extLangCounts[code] = (extLangCounts[code] ?? 0) + 1;
      }
    }
    final extLanguages = sortLangCodes(extLangCounts.keys);
    final selectedExtLangs = prefs.selectedExtLangs;
    final selectedExtLangList = sortLangCodes(selectedExtLangs);

    final allCount = unified.length;
    final installedCount = unified.where((e) => e['_installed'] == true).length;
    final updatableItems = unified.where((e) => e['_upgrade'] == true).toList();
    final updatableCount = updatableItems.length;
    final availCount = allCount - installedCount;

    final lowerTerm = _extSearchCtrl.text.trim().toLowerCase();
    final filtered = unified.where((item) {
      if (selectedExtLangs.isNotEmpty &&
          !_SourceControls._entryLanguages(item)
              .map(normalizeLangCode)
              .any(selectedExtLangs.contains)) {
        return false;
      }
      final inst = item['_installed'] == true;
      final upg = item['_upgrade'] == true;
      final matchFilter = switch (_extFilter) {
        'installed' => inst,
        'update' => upg,
        'available' => !inst,
        _ => true,
      };
      if (!matchFilter) return false;
      if (lowerTerm.isEmpty) return true;
      final name = (item['name'] ?? item['label'] ?? '').toString();
      final pkg = (item['pkg'] ?? item['jar'] ?? '').toString();
      final lang = (item['lang'] ?? '').toString();
      final repoUrl = (item['repo'] ?? '').toString().trim();
      final repoName = repoUrl.isNotEmpty
          ? (repoNames[repoUrl] ?? extractExtensionRepoName(repoUrl))
          : '';
      return '$name $pkg $lang $repoName'.toLowerCase().contains(lowerTerm);
    }).toList();

    Widget buildPluginCard(BuildContext ctx, JsonMap item) {
      final installed = item['_installed'] == true;
      final hasUpgrade = item['_upgrade'] == true;
      final localPlugin = item['_localPlugin'] as JsonMap?;
      final repoEntry = item['_repoEntry'] as JsonMap?;
      final name = (item['name'] ?? item['label'] ?? '未知插件').toString();
      final lang = (item['lang'] ?? '').toString().trim();
      final ver = (item['version'] ?? '').toString();
      final repoUrl = (item['repo'] ?? '').toString().trim();
      final repoName = repoUrl.isNotEmpty
          ? (repoNames[repoUrl] ?? extractExtensionRepoName(repoUrl))
          : '';
      final isNsfw = _SourceControls._isNsfwEntry(item);
      final opKey = Library.pluginOpKey(
        pkg: item['pkg']?.toString(),
        jar: (localPlugin?['jar'] ?? repoEntry?['apk'])?.toString(),
      );
      final opState = lib.pluginOpState(opKey);

      final compactFilledStyle = FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      final compactOutlinedStyle = OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

      Widget actionArea;
      if (opState != null) {
        final isQueued = opState.phase == PluginOpPhase.queued;
        actionArea = Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: classicSubtleBorder(ctx)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isQueued)
                Icon(Icons.schedule_rounded,
                    size: 14, color: cs.onSurfaceVariant)
              else
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.primary,
                  ),
                ),
              const SizedBox(width: 6),
              Text(
                opState.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      } else if (hasUpgrade && repoEntry != null) {
        actionArea = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              style: compactFilledStyle,
              onPressed: () {
                unawaited(
                  lib.enqueueInstallEntry(repoEntry, isUpdate: true).then(
                    (report) {
                      if (mounted) {
                        notice(formatInstallResultNotice('已更新 $name', report));
                      }
                    },
                    onError: (Object e) {
                      if (mounted) notice('更新 $name 失败：$e');
                    },
                  ),
                );
              },
              child: const Text('更新'),
            ),
            if (installed && localPlugin != null) ...[
              const SizedBox(width: 6),
              OutlinedButton(
                style: compactOutlinedStyle,
                onPressed: () {
                  final jar = localPlugin['jar'] as String;
                  unawaited(() async {
                    if (!await confirm(
                        '卸载此插件？', '保留书架、文件和进度，卸载后在线章节不可用。')) {
                      return;
                    }
                    if (!mounted) return;
                    unawaited(
                      lib
                          .enqueueUninstall(
                            jar,
                            pkg: item['pkg']?.toString(),
                            name: name,
                          )
                          .then(
                        (_) {
                          if (mounted) notice('已卸载 $name');
                        },
                        onError: (Object e) {
                          if (mounted) notice('卸载 $name 失败：$e');
                        },
                      ),
                    );
                  }());
                },
                child: const Text('卸载'),
              ),
            ],
          ],
        );
      } else if (installed && localPlugin != null) {
        actionArea = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              style: compactOutlinedStyle,
              onPressed: busy
                  ? null
                  : () => run(() async {
                        final file = await lib.exportPluginJar(
                          localPlugin['jar'] as String,
                          p.join(lib.home.path, 'exports'),
                          label: localPlugin['label'] as String?,
                        );
                        notice('已导出到 ${file.path}');
                      }),
              child: const Text('导出 .jar'),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              style: compactOutlinedStyle,
              onPressed: () {
                final jar = localPlugin['jar'] as String;
                unawaited(() async {
                  if (!await confirm('卸载此插件？', '保留书架、文件和进度，卸载后在线章节不可用。')) {
                    return;
                  }
                  if (!mounted) return;
                  unawaited(
                    lib
                        .enqueueUninstall(
                          jar,
                          pkg: item['pkg']?.toString(),
                          name: name,
                        )
                        .then(
                      (_) {
                        if (mounted) notice('已卸载 $name');
                      },
                      onError: (Object e) {
                        if (mounted) notice('卸载 $name 失败：$e');
                      },
                    ),
                  );
                }());
              },
              child: const Text('卸载'),
            ),
          ],
        );
      } else if (repoEntry != null) {
        actionArea = FilledButton(
          style: compactFilledStyle,
          onPressed: () {
            unawaited(
              lib.enqueueInstallEntry(repoEntry).then(
                (report) {
                  if (mounted) {
                    notice(formatInstallResultNotice('已安装 $name', report));
                  }
                },
                onError: (Object e) {
                  if (mounted) notice('安装 $name 失败：$e');
                },
              ),
            );
          },
          child: const Text('安装'),
        );
      } else {
        actionArea = const SizedBox.shrink();
      }

      final pills = <Widget>[
        if (lang.isNotEmpty) classicLangMetaPill(ctx, lang),
        if (ver.isNotEmpty) classicMetaPill(ctx, 'v$ver'),
        if (repoName.isNotEmpty)
          classicMetaPill(
            ctx,
            repoName,
            bg: cs.secondaryContainer.withValues(alpha: 0.55),
            fg: cs.onSecondaryContainer,
          ),
        if (isNsfw)
          classicMetaPill(
            ctx,
            '18+',
            bg: cs.errorContainer.withValues(alpha: 0.65),
            fg: cs.onErrorContainer,
          ),
        if (installed)
          classicMetaPill(
            ctx,
            '已安装',
            bg: cs.primaryContainer.withValues(alpha: 0.65),
            fg: cs.onPrimaryContainer,
          ),
        if (hasUpgrade)
          classicMetaPill(
            ctx,
            '有更新',
            bg: cs.tertiaryContainer.withValues(alpha: 0.7),
            fg: cs.onTertiaryContainer,
          ),
      ];

      return Material(
        color: classicCardSurface(ctx),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: classicSubtleBorder(ctx)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          hoverColor: cs.primary.withValues(alpha: 0.04),
          onTap: null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 38,
                      height: 38,
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: _entryAvatar(item),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    actionArea,
                  ],
                ),
                if (pills.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var idx = 0; idx < pills.length; idx++) ...[
                          if (idx > 0) const SizedBox(width: 6),
                          pills[idx],
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        classicCenteredBody(
          maxWidth: 1440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                child: LayoutBuilder(builder: (ctx, c) {
                  final narrow = c.maxWidth < 820;
                  final urlField = TextField(
                    controller: _repoUrlCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: '插件仓库地址',
                      hintText: 'https://example.com/extensions/index.min.json',
                      border: OutlineInputBorder(),
                    ),
                  );
                  final actions = <Widget>[
                    FilledButton.icon(
                      icon: const Icon(Icons.add, size: 18),
                      label: Text('添加'.tl),
                      onPressed: busy
                          ? null
                          : () => run(() async {
                                final raw = _repoUrlCtrl.text.trim();
                                if (raw.isEmpty) {
                                  notice('请输入插件仓库地址');
                                  return;
                                }
                                final added = lib.addRepo(raw);
                                _repoUrlCtrl.clear();
                                await _loadRepoCatalogsInternal(
                                    showFeedback: false);
                                if (mounted) notice('已添加仓库：$added');
                              }),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.update, size: 18),
                      label: Text('检测插件更新'.tl),
                      onPressed: busy ? null : () => _refreshAllRepoCatalogs(),
                    ),
                    _buildImportSplitButton(),
                  ];
                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        urlField,
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, runSpacing: 8, children: actions),
                      ],
                    );
                  }
                  return Row(children: [
                    Expanded(child: urlField),
                    const SizedBox(width: 8),
                    actions[0],
                    const SizedBox(width: 8),
                    actions[1],
                    const SizedBox(width: 8),
                    actions[2],
                  ]);
                }),
              ),
              if (_extNotice != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          _extNotice!,
                          style: TextStyle(fontSize: 12, color: cs.primary),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _extNotice = null),
                      ),
                    ]),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _extSearchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '搜索扩展名 / 包名 / 语言 / 仓库...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        suffixIcon: _extSearchCtrl.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清除搜索',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    setState(() => _extSearchCtrl.clear()),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    onPressed: () async {
                      final result = await showMultiSelectLangDialog(
                        context: context,
                        title: '插件语言筛选',
                        availableLangs: sortLangCodes({
                          ...extLanguages,
                          ...selectedExtLangs,
                        }),
                        initialSelected: selectedExtLangs,
                        counts: extLangCounts,
                        emptyMeansAll: true,
                        emptyLabel: '全部语言',
                      );
                      if (result != null && mounted) {
                        await prefs.setSelectedExtLangs(result);
                      }
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (selectedExtLangList.isNotEmpty) ...[
                          for (final code in selectedExtLangList.take(3)) ...[
                            LanguageFlagIcon(
                              lang: code,
                              width: 15,
                              height: 10,
                            ),
                            const SizedBox(width: 3),
                          ],
                          const SizedBox(width: 2),
                          Text(
                            '语言 (${selectedExtLangList.length})',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ] else ...[
                          const Icon(Icons.translate, size: 16),
                          const SizedBox(width: 5),
                          const Text('全部语言', style: TextStyle(fontSize: 13)),
                        ],
                        const Icon(Icons.arrow_drop_down, size: 18),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.system_update_alt, size: 16),
                    label: Text('全部更新 ($updatableCount)'),
                    onPressed: updatableCount == 0
                        ? null
                        : () {
                            var count = 0;
                            for (final item in updatableItems) {
                              final repoEntry = item['_repoEntry'] as JsonMap?;
                              if (repoEntry == null) continue;
                              final name = (item['name'] ??
                                      item['label'] ??
                                      '未知插件')
                                  .toString();
                              count++;
                              unawaited(
                                lib
                                    .enqueueInstallEntry(repoEntry,
                                        isUpdate: true)
                                    .then(
                                  (report) {
                                    if (mounted) {
                                      notice(formatInstallResultNotice(
                                          '已更新 $name', report));
                                    }
                                  },
                                  onError: (Object e) {
                                    if (mounted) notice('更新 $name 失败：$e');
                                  },
                                ),
                              );
                            }
                            if (count > 0) notice('已将 $count 个插件加入更新队列');
                          },
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (key, label) in [
                      ('all', '全部 ($allCount)'),
                      ('installed', '已安装 ($installedCount)'),
                      ('update', '有更新 ($updatableCount)'),
                      ('available', '未安装 ($availCount)'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _extFilter == key,
                        onSelected: (_) => setState(() => _extFilter = key),
                      ),
                    for (final lang in selectedExtLangList)
                      InputChip(
                        avatar: LanguageFlagIcon(
                          lang: lang,
                          width: 16,
                          height: 11,
                        ),
                        label: Text(langShortLabel(lang)),
                        onDeleted: () {
                          final next = Set<String>.from(selectedExtLangs)
                            ..remove(lang);
                          unawaited(prefs.setSelectedExtLangs(next));
                        },
                      ),
                    if (selectedExtLangList.isNotEmpty)
                      ActionChip(
                        avatar: const Icon(Icons.clear_all, size: 15),
                        label: const Text('清除'),
                        onPressed: () =>
                            unawaited(prefs.setSelectedExtLangs(const {})),
                      ),
                    for (final r in lib.repos)
                      Builder(builder: (_) {
                        final repoUrl = r['url'].toString();
                        final repoLabel = repoNames[repoUrl] ??
                            extractExtensionRepoName(repoUrl);
                        return Tooltip(
                          message: repoUrl,
                          child: InputChip(
                            avatar: const Icon(Icons.cloud_outlined, size: 15),
                            label: Text(
                              repoLabel.isNotEmpty ? repoLabel : repoUrl,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onPressed: repositories,
                            onDeleted: () {
                              lib.removeRepo(repoUrl);
                              setState(() {
                                _repoCatalogEntries = _repoCatalogEntries
                                    .where((e) => e['repo'] != repoUrl)
                                    .toList();
                                if (lib.repos.isEmpty) {
                                  _extNotice = null;
                                }
                              });
                            },
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: filtered.isEmpty
              ? empty(
                  Icons.extension_outlined,
                  unified.isEmpty ? '还没有插件' : '没有匹配的插件',
                  unified.isEmpty
                      ? '可添加插件仓库或点击「导入 APK / .jar」安装受信任的本地插件。'
                      : '尝试调整搜索词、语言或筛选条件。',
                )
              : LayoutBuilder(
                  builder: (ctx, constraints) {
                    final w = constraints.maxWidth;
                    if (w < 900) {
                      return ListView.separated(
                        padding: const EdgeInsets.only(top: 8, bottom: 14),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (itemCtx, i) =>
                            buildPluginCard(itemCtx, filtered[i]),
                      );
                    }
                    final cols = w >= 1500 ? 3 : 2;
                    return classicCenteredBody(
                      maxWidth: 1680,
                      child: GridView.builder(
                        padding: const EdgeInsets.only(top: 8, bottom: 14),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 10,
                          mainAxisExtent: 104,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (itemCtx, i) =>
                            buildPluginCard(itemCtx, filtered[i]),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _morePage() {
    final downloadedStats = lib.rows(
        'SELECT count(DISTINCT book) books, count(*) chapters FROM chapters WHERE offline IS NOT NULL AND book IN (${lib.visibleBookIdsSql})').single;
    final downloadedBooksCount = downloadedStats['books'] as int;
    final downloadedChapters = downloadedStats['chapters'] as int;
    final catCount = lib.categories
        .where((name) =>
            lib.hiddenCategoriesUnlocked ||
            lib.categoryMeta(name)['isHidden'] != true)
        .length;
    final errCount = lib.updateErrors.length;
    Widget group(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 0, 8),
              child: Text(title.tl,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary))),
          classicGroupCard(context, children: children),
        ]));
    Widget link(IconData icon, String title, VoidCallback tap,
            {String? subtitle}) =>
        ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            leading: classicIconBadge(context, icon),
            title: Text(title.tl,
                style:
                    const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
            subtitle: subtitle == null ? null : Text(subtitle.tl),
            trailing: const Icon(Icons.chevron_right),
            onTap: tap);
    return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  group('隐私与离线', [
                    SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 4),
                        secondary: classicIconBadge(
                            context, Icons.offline_pin_outlined),
                        title: Text('仅限已下载内容'.tl,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14.5)),
                        subtitle: Text('开启后仅在书架显示已下载章节的作品'.tl),
                        value: lib.downloadedOnly,
                        onChanged: lib.setDownloadedOnly),
                    SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 4),
                        secondary: classicIconBadge(
                            context, Icons.visibility_off_outlined),
                        title: Text('无痕模式'.tl,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14.5)),
                        subtitle: Text('开启后暂停向后端记录阅读历史与进度'.tl),
                        value: prefs.incognitoMode,
                        onChanged: prefs.setIncognitoMode),
                  ]),
                  group('下载管理', [
                    link(Icons.downloading_outlined, '下载队列',
                        _openDownloadQueuePage,
                        subtitle: lib.downloadQueue.isEmpty
                            ? '当前队列为空'
                            : '${lib.downloadsPaused ? '已暂停' : '下载中'} · 共 ${lib.downloadQueue.length} 项任务'),
                    link(Icons.download_done, '已下载漫画',
                        _openDownloadedMangasPage,
                        subtitle:
                            '$downloadedBooksCount 部作品 · $downloadedChapters 话'),
                    link(Icons.tune, '下载与更新设置', _bridgeDownloadSettings),
                  ]),
                  group('书架工具', [
                    link(Icons.label_outline, '分类', () => categories(),
                        subtitle: '管理 $catCount 个书架分类'),
                    link(Icons.insights, '统计', _openStatsPage,
                        subtitle: '藏书概览、阅读进度、分类与出版状态分布'),
                    link(Icons.error_outline, '库更新错误', _openUpdateErrorsPage,
                        subtitle: errCount == 0
                            ? '暂无更新失败记录'
                            : '$errCount 条更新失败记录'),
                    link(Icons.calendar_month_outlined, '更新日历',
                        _openUpdateCalendarPage),
                    link(Icons.copy_all_outlined, '重复漫画检测', duplicatesPanel),
                  ]),
                  group('备份与同步', [
                    link(
                        Icons.cloud_sync_outlined, '备份与同步', _openSyncBackupPage,
                        subtitle: 'WebDAV、KOReader、追踪器与定时任务'),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      leading: classicIconBadge(context, Icons.restore),
                      title: Text('导入旧书架备份'.tl,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14.5)),
                      subtitle:
                          Text('从 Tachiyomi / Suwayomi 备份添加收藏、章节和进度'.tl),
                      onTap: busy ? null : _importLegacyBackup,
                    ),
                    link(Icons.cleaning_services_outlined, '清除章节图片缓存',
                        _clearChapterCacheOnly),
                    link(Icons.image_not_supported_outlined, '清除封面与缩略图缓存',
                        _clearCoverCacheOnly),
                    link(Icons.delete_sweep_outlined, '一键清理图片与封面缓存',
                        _clearImageAndCoverCache),
                  ]),
                ])));
  }

  Future<void> _importLegacyBackup() => run(() async {
        final path = await pickFileAdaptive(
          context,
          title: '选择旧书架备份文件',
        );
        if (path == null || !mounted) return;
        final plan = await lib.createBackupImportPlan(path);
        try {
          if (!mounted) return;
          final preview = plan.preview;
          final total = (preview['total'] as num?)?.toInt() ?? 0;
          final newBooks = (preview['newBooks'] as num?)?.toInt() ?? 0;
          final existingBooks =
              (preview['existingBooks'] as num?)?.toInt() ?? 0;
          final notesCount = (preview['notesCount'] as num?)?.toInt() ?? 0;
          final tracksCount = (preview['tracksCount'] as num?)?.toInt() ?? 0;
          final previewSkippedReasons =
              (preview['skippedReasons'] as List? ?? const [])
                  .map((e) => e.toString())
                  .toList();
          var mergeExisting = false;
          var importNotes = true;
          var importTracks = true;
          final opts = await showDialog<
              ({
                bool mergeExisting,
                bool importNotes,
                bool importTracks,
              })>(
            context: context,
            builder: (ctx) => StatefulBuilder(
              builder: (ctx, setDialogState) => AlertDialog(
                title: const Text('预览旧书架备份'),
                content: SizedBox(
                  width: 480,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Chip(label: Text('总计：$total')),
                            Chip(label: Text('将新增：$newBooks')),
                            Chip(label: Text('本地已存在：$existingBooks')),
                            Chip(label: Text('含备注：$notesCount')),
                            Chip(label: Text('含追踪：$tracksCount')),
                          ],
                        ),
                        const SizedBox(height: 8),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('合并已有作品（不覆盖现有备注/追踪）'),
                          value: mergeExisting,
                          onChanged: (v) =>
                              setDialogState(() => mergeExisting = v ?? false),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('导入备注'),
                          value: importNotes,
                          onChanged: (v) =>
                              setDialogState(() => importNotes = v ?? true),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('导入追踪绑定'),
                          value: importTracks,
                          onChanged: (v) =>
                              setDialogState(() => importTracks = v ?? true),
                        ),
                        if (previewSkippedReasons.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            '预计跳过项（${previewSkippedReasons.length}）',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 160),
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final reason in previewSkippedReasons)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: Text(
                                        '• $reason',
                                        style:
                                            Theme.of(ctx).textTheme.bodySmall,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          '插件、本地文件和账号需要另行配置。',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, (
                      mergeExisting: mergeExisting,
                      importNotes: importNotes,
                      importTracks: importTracks,
                    )),
                    child: const Text('确认导入'),
                  ),
                ],
              ),
            ),
          );
          if (opts == null) return;
          final result = await lib.commitBackupImportPlan(
            plan,
            mergeExisting: opts.mergeExisting,
            importNotes: opts.importNotes,
            importTracks: opts.importTracks,
          );
          final resultSkippedReasons =
              (result['skippedReasons'] as List? ?? const [])
                  .map((e) => e.toString())
                  .toList();
          if (mounted && resultSkippedReasons.isNotEmpty) {
            await showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('旧书架备份导入结果'),
                content: SizedBox(
                  width: 480,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Chip(label: Text('新增：${result['added']}')),
                            Chip(label: Text('合并：${result['merged']}')),
                            Chip(label: Text('跳过：${result['skipped']}')),
                            Chip(
                                label:
                                    Text('恢复备注：${result['notesRestored']}')),
                            Chip(
                                label:
                                    Text('恢复追踪：${result['tracksRestored']}')),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '跳过 / 保留说明（${resultSkippedReasons.length}）',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final reason in resultSkippedReasons)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '• $reason',
                                      style: Theme.of(ctx).textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('确定'),
                  ),
                ],
              ),
            );
          }
          notice(
            '新增 ${result['added']} 本，合并 ${result['merged']} 本，跳过 ${result['skipped']} 本（恢复备注 ${result['notesRestored']} 条，追踪 ${result['tracksRestored']} 条）',
          );
        } finally {
          await plan.dispose();
        }
      });

  Widget _searchBar(TextEditingController controller, String hint) {
    void changed() => setState(() {
          if (controller == _historyQuery) _historyLimit = _recentPageSize;
        });
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextField(
            controller: controller,
            onChanged: (_) => changed(),
            decoration: InputDecoration(
                hintText: hint,
                filled: true,
                isDense: true,
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none),
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          controller.clear();
                          changed();
                        }))));
  }

  PreferredSizeWidget _appBar(List<JsonMap> visibleBooks, double width) {
    final cs = Theme.of(context).colorScheme;
    final selecting = _selectMode || _selectHistory;
    final list = lib.option('ui.viewMode') == 'list';
    final titles = ['书架', '更新', '历史', '浏览', '更多'];
    final actions = <Widget>[
      if (_selectMode)
        _batchBar(visibleBooks)
      else if (!_selectHistory) ...[
        if (tab == 0 || tab == 2)
          IconButton(
              tooltip: tab == 0 ? '搜索书架'.tl : '搜索历史'.tl,
              icon: const Icon(Icons.search),
              onPressed: () => setState(() {
                    if (tab == 0) {
                      _shelfSearchOpen = !_shelfSearchOpen;
                      if (!_shelfSearchOpen) query.clear();
                    } else {
                      _historySearchOpen = !_historySearchOpen;
                      if (!_historySearchOpen) {
                        _historyQuery.clear();
                        _historyLimit = _recentPageSize;
                      }
                    }
                  })),
        if (tab == 0) ...[
          IconButton(
              key: _filterAnchor,
              tooltip: '分类与筛选',
              onPressed: libraryFilters,
              icon: Badge(
                  isLabelVisible: _hasActiveLibraryFilters,
                  child: const Icon(Icons.filter_list))),
          PopupMenuButton<String>(
              tooltip: '更多操作',
              onSelected: (action) {
                switch (action) {
                  case 'all':
                    _runLibraryUpdate();
                  case 'category':
                    _runLibraryUpdate(categoryOnly: true);
                  case 'rebuild':
                    _queueBooks(visibleBooks.map((b) => b['id'] as int),
                        unread: false);
                  case 'import_file':
                    importBooks(false);
                  case 'import_dir':
                    importBooks(true);
                  case 'migrate':
                    migrationCenter();
                  case 'sync':
                    _openSyncBackupPage();
                  case 'view_mode':
                    setState(() =>
                        lib.setOption('ui.viewMode', list ? 'grid' : 'list'));
                  case 'density':
                    setState(() {
                      lib.setOption(
                          'ui.density',
                          switch (lib.option('ui.density', 'standard')) {
                            'compact' => 'standard',
                            'standard' => 'comfortable',
                            _ => 'compact'
                          });
                    });
                  case 'quick':
                    _quickSwitcher();
                  case 'random':
                    if (visibleBooks.isEmpty) {
                      notice('当前书架没有可打开的漫画');
                      return;
                    }
                    detail(visibleBooks[Random().nextInt(visibleBooks.length)]);
                  case 'strip':
                    setState(() => _hideContinueStrip = false);
                }
              },
              itemBuilder: (_) => [
                    const PopupMenuItem(value: 'all', child: Text('更新书架')),
                    PopupMenuItem(
                        value: 'category',
                        enabled: category != null,
                        child: const Text('更新分类')),
                    const PopupMenuItem(
                        value: 'rebuild', child: Text('重建下载所有')),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                        value: 'import_file', child: Text('导入漫画文件 (CBZ/ZIP)')),
                    const PopupMenuItem(
                        value: 'import_dir', child: Text('导入漫画目录')),
                    const PopupMenuItem(
                        value: 'migrate', child: Text('迁移中心')),
                    const PopupMenuItem(value: 'sync', child: Text('同步书架')),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                        value: 'view_mode',
                        child: Text(list ? '切换为网格视图' : '切换为列表视图')),
                    const PopupMenuItem(
                        value: 'density', child: Text('切换书架密度')),
                    const PopupMenuItem(
                        value: 'quick', child: Text('快捷切换 (Ctrl+K)')),
                    const PopupMenuItem(
                        value: 'random', child: Text('随机打开')),
                    if (_hideContinueStrip)
                      const PopupMenuItem(
                          value: 'strip', child: Text('显示继续阅读')),
                  ]),
        ],
        if (tab == 1) ...[
          IconButton(
              tooltip: '筛选更新',
              onPressed: () =>
                  setState(() => _updatesFilterOpen = !_updatesFilterOpen),
              icon: Badge(
                isLabelVisible: _updatesFilter.isNotEmpty,
                child: const Icon(Icons.filter_list),
              )),
          if (lib.updateErrors.isNotEmpty)
            IconButton(
                tooltip: '更新错误',
                onPressed: _openUpdateErrorsPage,
                icon: Badge.count(
                  count: lib.updateErrors.length,
                  child: const Icon(Icons.error_outline),
                )),
          IconButton(
              tooltip: '更新日历',
              onPressed: _openUpdateCalendarPage,
              icon: const Icon(Icons.calendar_today_outlined)),
          IconButton(
              tooltip: '更新书架',
              onPressed: busy || _updatingLibrary ? null : _runLibraryUpdate,
              icon: const Icon(Icons.refresh)),
        ],
        if (tab == 2) ...[
          IconButton(
              tooltip: '历史多选',
              onPressed: () => setState(() => _selectHistory = true),
              icon: const Icon(Icons.checklist)),
          IconButton(
              tooltip: '清空历史',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                if (await confirm(
                        '清空阅读历史？', '将清除所有内置原生书籍的阅读记录，保留书架、书签和离线文件。') &&
                    mounted) {
                  lib.clearHistory();
                  notice('已清空阅读历史');
                }
              }),
        ],
        if (tab == 3) ...[
          IconButton(
              tooltip: '全局搜索',
              onPressed: () => _openGlobalSearchPage(),
              icon: const Icon(Icons.travel_explore)),
          Tooltip(
            message: lib.showNsfw ? '隐藏 18+ 插件' : '显示 18+ 插件',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => lib.setShowNsfw(!lib.showNsfw),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: lib.showNsfw
                        ? cs.primary
                        : cs.onSurfaceVariant.withValues(alpha: 0.55),
                  ),
                  color: lib.showNsfw
                      ? cs.primary.withValues(alpha: 0.16)
                      : Colors.transparent,
                ),
                child: Text(
                  '18',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: lib.showNsfw ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
              tooltip: '更多管理',
              icon: Badge(
                isLabelVisible: prefs.disabledSourceLangs.isNotEmpty,
                label: Text('${prefs.disabledSourceLangs.length}'),
                child: const Icon(Icons.filter_list),
              ),
              onSelected: (value) async {
                if (value == '__sources__') {
                  _manageSourcesDialog();
                } else if (value == '__repos__') {
                  repositories();
                } else if (value == '__search_order__') {
                  searchSourcesConfig();
                } else if (value == '__cookies__') {
                  cookieManagerPanel();
                } else if (value == '__cleanup__') {
                  run(() async {
                    final count = await lib.cleanupUnusedPluginJars();
                    notice(count > 0 ? '已清理 $count 个残留插件文件' : '没有残留插件文件');
                  });
                } else if (value == '__langs__') {
                  final counts = <String, int>{};
                  for (final s in lib.sources) {
                    final norm = normalizeLangCode(s['lang']?.toString());
                    counts[norm] = (counts[norm] ?? 0) + 1;
                  }
                  final availableLangs = sortLangCodes(counts.keys);
                  final initialSelected = availableLangs
                      .where((l) => !prefs.disabledSourceLangs.contains(l))
                      .toSet();
                  final result = await showMultiSelectLangDialog(
                    context: context,
                    title: '图源语言筛选（勾选启用）',
                    availableLangs: availableLangs,
                    initialSelected: initialSelected,
                    counts: counts,
                    emptyMeansAll: false,
                    emptyLabel: '无',
                  );
                  if (result != null && mounted) {
                    final newDisabled = availableLangs
                        .where((l) => !result.contains(l))
                        .toSet();
                    await prefs.setDisabledSourceLangs(newDisabled);
                  }
                }
              },
              itemBuilder: (_) {
                final availableLangs = sortLangCodes(
                  lib.sources.map((s) => (s['lang'] ?? '').toString()),
                );
                final enabledCount = availableLangs
                    .where((l) => !prefs.disabledSourceLangs.contains(l))
                    .length;
                return [
                  const PopupMenuItem(
                      value: '__sources__', child: Text('管理图源显示与置顶')),
                  const PopupMenuItem(
                      value: '__repos__', child: Text('图源仓库')),
                  const PopupMenuItem(
                      value: '__search_order__', child: Text('配置聚合搜索图源与优先级')),
                  const PopupMenuItem(
                      value: '__cookies__', child: Text('Cookie 管理')),
                  const PopupMenuItem(
                      value: '__cleanup__', child: Text('清理残留插件')),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: '__langs__',
                    child: Row(
                      children: [
                        const Expanded(child: Text('图源语言筛选')),
                        Text(
                          '$enabledCount/${availableLangs.length}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ];
              }),
        ],
        if (tab == 4) ...[
          IconButton(
              tooltip: '刷新',
              onPressed: refreshView,
              icon: const Icon(Icons.refresh)),
        ],
      ]
    ];
    return AppBar(
        automaticallyImplyLeading: false,
        centerTitle: false,
        backgroundColor: selecting ? cs.surfaceContainerHigh : null,
        leading: selecting
            ? IconButton(
                tooltip: '退出多选',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                      _selectMode = _selectHistory = false;
                      _selectedBooks.clear();
                      _historyIds.clear();
                    }))
            : null,
        title: Row(children: [
          Flexible(child: Text(selecting
              ? '已选 ${_selectMode ? _selectedBooks.length : _historyIds.length}'
              : titles[tab].tl, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (!selecting && (lib.downloadedOnly || prefs.incognitoMode))
            Flexible(
                child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      const SizedBox(width: 8),
                      if (lib.downloadedOnly)
                        InkWell(
                            onTap: () => lib.setDownloadedOnly(false),
                            child: Tooltip(
                                message: '关闭仅限已下载',
                                child: classicMetaPill(context, '仅已下载',
                                    icon: Icons.offline_pin_outlined))),
                      if (lib.downloadedOnly && prefs.incognitoMode)
                        const SizedBox(width: 6),
                      if (prefs.incognitoMode)
                        classicMetaPill(context, '无痕',
                            icon: Icons.visibility_off_outlined),
                    ]))),
        ]),
        actions: [
          ConstrainedBox(
              constraints: BoxConstraints(
                  maxWidth: (width - (selecting ? 260 : 210))
                      .clamp(64, 760)
                      .toDouble()),
              child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(right: 14),
                  child:
                      Row(mainAxisSize: MainAxisSize.min, children: actions)))
        ]);
  }

  @override
  Widget build(BuildContext context) => Focus(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent || !_globalInputActive) {
          return KeyEventResult.ignored;
        }
        final action =
            InputControlConfig.instance.matchKeyEvent(event, inReader: false);
        if (action == null) return KeyEventResult.ignored;
        _handleAction(action);
        return KeyEventResult.handled;
      },
      child: Focus(
          autofocus: true,
          child: ListenableBuilder(
              listenable: Listenable.merge([lib, prefs,XboxGamepadService.instance.console,InputControlConfig.instance]),
              builder: (ctx, _) {
                final books =
                    tab == 0 ? _computeVisibleBooks() : const <JsonMap>[];
                final showStrip = tab == 0 &&
                    !_selectMode &&
                    prefs.showContinueReadingStrip &&
                    !_hideContinueStrip &&
                    query.text.trim().isEmpty &&
                    category == null &&
                    !_hasActiveLibraryFilters;
                final items = showStrip
                    ? lib.recent(
                        history: true, deduplicateBooks: true, limit: 8)
                    : const <JsonMap>[];
                final console=XboxGamepadService.instance.console.value;
                Widget classic()=>LayoutBuilder(builder: (_, bounds) => Scaffold(
                    appBar: _appBar(books, bounds.maxWidth),
                    body: SafeArea(
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                            child: Column(children: [
                              if (busy && !_updatingLibrary)
                                const LinearProgressIndicator(),
                              if (tab == 0) ...[
                                if (_shelfSearchOpen && !_selectMode)
                                  _searchBar(query, '搜索书架'.tl),
                                if (!_selectMode) _categoryBar(),
                                if (items.isNotEmpty)
                                  _continueReadingStrip(items),
                              ],
                              if (tab == 2 &&
                                  _historySearchOpen &&
                                  !_selectHistory)
                                _searchBar(_historyQuery, '搜索历史'.tl),
                              Expanded(
                                  child: switch (tab) {
                                0 => lib.option('ui.viewMode') == 'list'
                                    ? bookList(books)
                                    : grid(books, bounds.maxWidth - 32),
                                1 => _updatesView(),
                                2 => _historyView(),
                                3 => browse(),
                                _ => _morePage(),
                              }),
                            ])))));
                if(!console) return classic();
                final tabOrder = prefs.navTabOrder.isEmpty
                    ? const [0, 1, 2, 3, 4]
                    : prefs.navTabOrder;
                final updateErrorCount = lib.updateErrors.length;
                final shellTabs = <({String label, IconData icon, int? badge})>[
                  for (final id in tabOrder)
                    switch (id) {
                      0 => (
                          label: '书架',
                          icon: Icons.collections_bookmark_rounded,
                          badge: null,
                        ),
                      1 => (
                          label: '更新',
                          icon: Icons.new_releases_rounded,
                          badge:
                              updateErrorCount > 0 ? updateErrorCount : null,
                        ),
                      2 => (
                          label: '历史',
                          icon: Icons.history_rounded,
                          badge: null,
                        ),
                      3 => (
                          label: '浏览',
                          icon: Icons.explore_rounded,
                          badge: null,
                        ),
                      _ => (
                          label: '更多',
                          icon: Icons.more_horiz_rounded,
                          badge: null,
                        ),
                    },
                ];
                final activeShellTab = tabOrder.indexOf(tab);
                final cs = Theme.of(context).colorScheme;
                Widget statusPill(
                  IconData icon,
                  String label, {
                  required Color bg,
                  required Color fg,
                }) =>
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 14, color: fg),
                          const SizedBox(width: 5),
                          Text(
                            label,
                            style: TextStyle(
                              color: fg,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    );
                final headerStatus = <Widget>[
                  if (lib.downloadedOnly)
                    statusPill(
                      Icons.download_done_rounded,
                      '仅已下载',
                      bg: cs.secondaryContainer,
                      fg: cs.onSecondaryContainer,
                    ),
                  if (prefs.incognitoMode)
                    statusPill(
                      Icons.visibility_off_rounded,
                      '无痕',
                      bg: cs.tertiaryContainer,
                      fg: cs.onTertiaryContainer,
                    ),
                  if (_updatingLibrary)
                    statusPill(
                      Icons.sync_rounded,
                      '更新中 $_updateDone/$_updateTotal',
                      bg: cs.primaryContainer,
                      fg: cs.onPrimaryContainer,
                    ),
                ];
                return PadShell(
                  onMenu: _consoleMenu,
                  tabs: shellTabs,
                  activeTab: activeShellTab >= 0 ? activeShellTab : 0,
                  onSelectTab: (idx) {
                    if (idx >= 0 && idx < tabOrder.length) {
                      widget.onSelectTab?.call(tabOrder[idx]);
                    }
                  },
                  resetFocusOnTab: (idx) =>
                      idx >= 0 && idx < tabOrder.length && tabOrder[idx] == 4,
                  headerStatus: headerStatus,
                  tint: (tab == 0 || tab == 1 || tab == 2) &&
                          InputControlConfig.instance.coverTint
                      ? _coverTint
                      : null,
                  confirmHint: tab == 0
                      ? '继续阅读'
                      : (tab == 1 || tab == 2 ? '阅读' : '确认'),
                  secondaryHint: tab == 0
                      ? '作品详情'
                      : (tab == 1 || tab == 2)
                          ? '章节操作'
                          : '更多操作',
                  child: AnimatedSwitcher(
                    duration: InteractionTheme.reduced(context)
                        ? Duration.zero
                        : AppMotion.quick(context),
                    switchInCurve: AppMotion.morphIn,
                    switchOutCurve: AppMotion.morphOut,
                    transitionBuilder: (child, anim) {
                      if (InteractionTheme.reduced(context)) {
                        return FadeTransition(opacity: anim, child: child);
                      }
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0.018, 0),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: KeyedSubtree(
                      key: ValueKey('console-tab-$tab'),
                      child: switch (tab) {
                        0 => _consoleLibrary(books),
                        1 => _consoleRecent(false),
                        2 => _consoleRecent(true),
                        3 => _consoleBrowse(),
                        _ => _consoleMore(),
                      },
                    ),
                  ),
                );
              })));
}

typedef _QuickPick = ({String kind, int? tabIndex, JsonMap? book});

class _QuickSwitcherDialog extends StatefulWidget {
  const _QuickSwitcherDialog(
      {required this.tabs,
      required this.books,
      required this.sources,
      required this.library});
  final List<(int, String, IconData)> tabs;
  final List<JsonMap> books, sources;
  final Library library;
  @override
  State<_QuickSwitcherDialog> createState() => _QuickSwitcherDialogState();
}

class _QuickSwitcherDialogState extends State<_QuickSwitcherDialog> {
  final _scroll = ScrollController();
  int _selected = 0;
  String _term = '';
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool matches(String name) => _term.split(RegExp(r'\s+')).every((part) {
          var index = -1;
          final lower = name.toLowerCase();
          for (final c in part.runes) {
            index = lower.indexOf(String.fromCharCode(c), index + 1);
            if (index < 0) return false;
          }
          return true;
        });
    final entries = <(String, String, IconData, _QuickPick)>[
      for (final e in widget.tabs)
        if (matches(e.$2))
          (
            e.$2,
            e.$1 < 8 ? '页面' : '操作',
            e.$3,
            (kind: 'tab', tabIndex: e.$1, book: null)
          ),
      for (final b in widget.books.where((b) => matches(b['title'])).take(50))
        (
          b['title'],
          '漫画',
          Icons.book_outlined,
          (kind: 'book', tabIndex: null, book: b)
        ),
      for (final s in widget.sources.where((s) => matches(s['name'])).take(50))
        (
          s['name'],
          '图源',
          Icons.public,
          (kind: 'source', tabIndex: null, book: s)
        ),
    ];
    void submit() {
      if (entries.isNotEmpty && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, entries[_selected].$4);
      }
    }

    void move(int delta) {
      if (entries.isEmpty) return;
      setState(() => _selected = (_selected + delta) % entries.length);
      final pos = _scroll.position;
      final top = _selected * 60.0;
      if (top < pos.pixels || top + 60 > pos.pixels + pos.viewportDimension) {
        _scroll.jumpTo(
            (top < pos.pixels ? top : top + 60 - pos.viewportDimension)
                .clamp(0.0, pos.maxScrollExtent));
      }
    }

    return Dialog(
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 540),
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.enter): submit,
                        const SingleActivator(LogicalKeyboardKey.numpadEnter):
                            submit,
                        const SingleActivator(LogicalKeyboardKey.arrowDown):
                            () => move(1),
                        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                            move(-1),
                      },
                      child: TextField(
                          autofocus: true,
                          onChanged: (value) {
                            setState(() {
                              _term = value.trim().toLowerCase();
                              _selected = 0;
                            });
                            if (_scroll.hasClients) _scroll.jumpTo(0);
                          },
                          onSubmitted: (_) => submit(),
                          decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search),
                              hintText: '搜索页面、操作、漫画或图源…',
                              suffixIcon: IconButton(
                                  tooltip: '关闭',
                                  onPressed: () => Navigator.pop(context),
                                  icon: const Icon(Icons.close))))),
                  const SizedBox(height: 8),
                  Flexible(
                      child: entries.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(18), child: Text('无匹配结果'))
                          : ListView.builder(
                              shrinkWrap: true,
                              controller: _scroll,
                              itemCount: entries.length,
                              itemExtent: 60,
                              itemBuilder: (ctx, i) {
                                final (name, label, icon, pick) = entries[i];
                                return GestureDetector(
                                    onSecondaryTapUp: pick.kind != 'book'
                                        ? null
                                        : (d) async {
                                            final choice =
                                                await showClassicContextMenu(
                                                    ctx,
                                                    d.globalPosition, const [
                                              SuwayomiMenuItem(
                                                  value: 'open',
                                                  label: '打开详情',
                                                  icon: Icons.open_in_new),
                                              SuwayomiMenuItem(
                                                  value: 'copy',
                                                  label: '复制标题',
                                                  icon: Icons.copy)
                                            ]);
                                            if (!ctx.mounted) return;
                                            if (choice == 'copy') {
                                              await copyMangaTitle(ctx, name);
                                            }
                                            if (choice == 'open' &&
                                                ctx.mounted) {
                                              Navigator.pop(ctx, pick);
                                            }
                                          },
                                    child: ListTile(
                                        selected: i == _selected,
                                        selectedTileColor: Theme.of(ctx)
                                            .colorScheme
                                            .secondaryContainer,
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10)),
                                        leading: pick.kind == 'book'
                                            ? classicCoverThumb(
                                                ctx, widget.library, pick.book!,
                                                width: 32, height: 44)
                                            : Icon(icon),
                                        title: Text(name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                        trailing: classicMetaPill(ctx, label),
                                        onTap: () => Navigator.pop(ctx, pick)));
                              })),
                ]))));
  }
}

DateTime? _parseTimestamp(int raw) {
  if (raw <= 0) return null;
  if (raw > 1000000000000000) {
    return DateTime.fromMicrosecondsSinceEpoch(raw);
  }
  if (raw > 1000000000000) {
    return DateTime.fromMillisecondsSinceEpoch(raw);
  }
  if (raw > 1000000000) {
    return DateTime.fromMillisecondsSinceEpoch(raw * 1000);
  }
  return null;
}

String _formatDateTime(int raw) {
  final dt = _parseTimestamp(raw);
  if (dt == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

class _DialogTextControllerHost extends StatefulWidget {
  const _DialogTextControllerHost({
    this.initialText = '',
    required this.builder,
  });

  final String initialText;
  final Widget Function(BuildContext context, TextEditingController controller)
      builder;

  @override
  State<_DialogTextControllerHost> createState() =>
      _DialogTextControllerHostState();
}

class _DialogTextControllerHostState extends State<_DialogTextControllerHost> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

typedef _ShelfRenderSnapshot = ({
  Map<int, ({int total, int unread, int downloaded})> countsByBook,
  Map<String, JsonMap> sourcesById,
  Map<String, ({String? path, String? url})> sourceIconsById,
  Map<int, List<String>> labelsByBook,
  bool showTitleOverlay,
  bool compact,
  bool unreadBadge,
  bool downloadedBadge,
  bool sourceBadge,
  bool localBadge,
  bool langBadge,
  bool categoryTags,
  bool quickRead,
});

class _Cover extends StatefulWidget {
  const _Cover({super.key, required this.library, required this.book});
  final Library library;
  final JsonMap book;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  Uint8List? _syncBytes;
  Future<Uint8List>? _bytes;

  void _refreshCover() {
    _syncBytes = widget.book['source'] != 'local'
        ? widget.library.cachedCoverBytes(widget.book)
        : null;
    _bytes = _syncBytes == null ? _read() : null;
  }

  @override
  void initState() {
    super.initState();
    _refreshCover();
  }

  @override
  void didUpdateWidget(_Cover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book['cover'] != widget.book['cover'] ||
        oldWidget.book['source'] != widget.book['source'] ||
        oldWidget.book['id'] != widget.book['id'] ||
        !identical(oldWidget.library, widget.library)) {
      _refreshCover();
    }
  }

  Future<Uint8List> _read() async {
    final b = widget.book;
    if (b['source'] != 'local') {
      return widget.library.coverBytes(b);
    }
    final ch = widget.library.chapters(b['id'] as int).first;
    final list = await widget.library.pages(b, ch);
    return widget.library.image(b, ch, list.first, 0);
  }

  Widget _buildImage(Uint8List data) {
    const fallback = Center(child: Icon(Icons.menu_book_outlined, size: 38));
    if (isAvifBytes(data)) {
      final key = 'cover:${widget.key}:${identityHashCode(data)}';
      return Image(
          image: StreamImageProvider(
              () => Stream.value(
                  DownloadProgress(data.length, data.length, key, '', data)),
              key),
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback);
    }
    return Image.memory(data,
        fit: BoxFit.cover,
        cacheWidth: 360,
        errorBuilder: (_, __, ___) => fallback);
  }

  @override
  Widget build(BuildContext context) {
    final sync = _syncBytes;
    if (sync != null) return _buildImage(sync);
    const fallback = Center(child: Icon(Icons.menu_book_outlined, size: 38));
    return FutureBuilder<Uint8List>(
        future: _bytes,
        builder: (_, s) {
          final data = s.data;
          if (data == null) return fallback;
          return _buildImage(data);
        });
  }
}
