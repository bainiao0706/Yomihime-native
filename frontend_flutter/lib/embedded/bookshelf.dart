import 'dart:convert';
import 'dart:async';
import 'dart:math' show Random;
import 'package:pica_comic/foundation/windows_webview.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/image_loader/stream_image_provider.dart';
import 'package:pica_comic/foundation/image_manager.dart' show DownloadProgress;
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_win_notify.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'extension_host.dart';
import 'library.dart';
import 'reader.dart';
part 'panels.dart';
part 'source_panels.dart';

Library? _libraryInstance;
Library get _library => _libraryInstance ??= Library(
  Directory(p.join(App.dataPath, 'embedded-v1')),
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
    position: RelativeRect.fromRect(origin & Size.zero, Offset.zero & overlay.size),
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
        onSecondaryTapUp: (event) => _showActions(ctx, event.globalPosition, actions),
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
  Library get lib => widget.library ?? _library;
  final query = TextEditingController();
  final prefs = SuwayomiService.instance;
  bool busy = false, more = false;
  int page = 0;
  String? source;
  String? category, origin;
  String order = '新增';
  final flags = <String>{};
  final includeCategories = <String>{};
  final excludeCategories = <String>{};
  String groupBy = 'none';
  bool sortAscending = false;
  int gridColumns = 0; // 0 = auto, 1..10 = fixed
  bool panoramaCover = false;
  bool showUnreadBadge = true,
      showDownloadedBadge = true,
      showSourceBadge = false;
  JsonMap criteria = {};
  bool latest = false;
  bool _sourceSupportsLatest = true;
  String term = '';
  List<JsonMap> results = [];
  bool _selectMode = false;
  bool _quickSwitcherOpen = false;
  final _selectedBooks = <int>{};
  StreamSubscription<GamepadButton>? _gamepadSub;
  final ScrollController _shelfScroll = ScrollController();
  static const int _recentPageSize = 200;
  int _updatesLimit = _recentPageSize;
  int _historyLimit = _recentPageSize;
  int _offlineLimit = _recentPageSize;
  String _updatesFilter = '全部';
  bool _updatingLibrary = false;
  bool _cancelLibraryUpdate = false;
  int _updateDone = 0;
  int _updateTotal = 0;
  final _historyQuery = TextEditingController();
  String _historyFilter = '全部';
  bool _selectHistory = false;
  final _historyIds = <int>{};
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

  @override
  void initState() {
    super.initState();
    _initGamepad();
  }

  void _initGamepad() {
    try {
      _gamepadSub =
          XboxGamepadService.instance.onButton.listen(_onGamepadButton);
    } catch (_) {
      // Optional on non-Windows or constrained test environments.
    }
  }

  bool get _globalInputActive =>
      mounted &&
      !(prefs.appLockEnabled && !prefs.appUnlocked) &&
      !ComicReadingPageLogic.isReaderActive &&
      ModalRoute.of(context)?.isCurrent == true;

  void _switchBy(int delta) {
    final order = prefs.navTabOrder;
    final index = order.indexOf(tab);
    if (index >= 0) widget.onSelectTab?.call(order[(index + delta) % order.length]);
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
        if (tab == 3 && source != null) {
          unawaited(search());
        } else {
          refreshView();
        }
      case InputAction.navigateBack:
        unawaited(Navigator.of(context).maybePop());
      default:
        break;
    }
  }

  void _onGamepadButton(GamepadButton button) {
    final config = InputControlConfig.instance;
    if (!_globalInputActive || XboxGamepadService.instance.isCapturing ||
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
    }
  }

  @override
  void dispose() {
    _gamepadSub?.cancel();
    _gamepadSub = null;
    _shelfScroll.dispose();
    _historyQuery.dispose();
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
            ? [await FilePicker.platform.getDirectoryPath()]
            : (await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: ['cbz', 'zip'],
                        allowMultiple: true))
                    ?.paths ??
                [];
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

  Future<bool> confirm(String title, String body) async =>
      await showDialog<bool>(
          context: context,
          builder: (ctx) =>
              AlertDialog(title: Text(title), content: Text(body), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('继续'))
              ])) ??
      false;

  Future<void> install() => run(() async {
        final path = (await FilePicker.platform.pickFiles(
                type: FileType.custom, allowedExtensions: ['jar', 'apk']))
            ?.files
            .firstOrNull
            ?.path;
        if (path == null ||
            !mounted ||
            !await confirm('安装 ${p.basename(path)}？',
                '图源插件会以当前 Windows 用户权限运行代码，仅安装你信任的文件。')) {
          return;
        }
        await lib.install(File(path));
        notice('图源插件已安装');
      });

  Future<void> search({bool next = false}) => run(() async {
        final id = source;
        if (id == null) return;
        final q = next ? term : query.text.trim();
        final n = next ? page + 1 : 1;
        final data =
            await lib.search(id, q, n, filters: criteria, latest: latest);
        if (!mounted || source != id) return;
        results = [
          if (next) ...results,
          for (final row in data['items'] as List)
            {...row as JsonMap, 'source': id}
        ];
        more = data['more'] == true;
        page = n;
        term = q;
      });

  Future<void> read(JsonMap book, int chapter) async {
    final chapters = lib.chapters(book['id']);
    final index = chapters.indexWhere((c) => c['id'] == chapter);
    if (index < 0) {
      notice('章节已移除，请刷新目录');
      return;
    }
    if (lib.readAheadCount > 0 && !prefs.incognitoMode) {
      lib.triggerReadAhead(book, chapter);
    }
    final data =
        EmbeddedReadingData(lib, book, chapters, private: prefs.incognitoMode);
    await App.globalTo(
        () => ComicReadingPage(data, chapters[index]['page'], index + 1));
    if (mounted) setState(() {});
  }

  Future<void> detail(JsonMap book) async {
    final id = book['id'] as int;
    bool ascending = true;
    String chapterFilter = '全部';
    bool descExpanded = false;
    bool refreshingDetails = false;
    bool refreshingCover = false;
    bool exportingPdf = false;
    int coverRevision = 0;
    bool chapterSelectMode = false;
    final selectedChapterIds = <int>{};

    double? parseChapterNum(JsonMap ch) {
      final raw = ch['number'];
      double? v;
      if (raw is num) {
        v = raw.toDouble();
      } else if (raw is String) {
        v = double.tryParse(raw.trim());
      }
      if (v == null || !v.isFinite || v <= 0) return null;
      return v;
    }

    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => FractionallySizedBox(
            heightFactor: .88,
            child: StatefulBuilder(
                builder: (ctx, update) => ListenableBuilder(
                    listenable: lib,
                    builder: (ctx, _) {
                      final currentBook = lib.book(id);
                      final isLocal = currentBook['source'] == 'local';
                      final isFav = currentBook['favorite'] == 1;
                      final bookUrl =
                          (currentBook['url'] as String? ?? '').trim();
                      final parsedBookUri = Uri.tryParse(bookUrl);
                      final canOpenInBrowser = parsedBookUri != null &&
                          (parsedBookUri.scheme == 'http' ||
                              parsedBookUri.scheme == 'https') &&
                          parsedBookUri.host.isNotEmpty;
                      final meta = lib.bookMeta(id);
                      final author = (meta['author'] as String? ?? '').trim();
                      final artist = (meta['artist'] as String? ?? '').trim();
                      final description =
                          (meta['description'] as String? ?? '').trim();
                      final genres = (meta['genres'] as List? ?? const [])
                          .map((e) => e.toString().trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      final status = meta['status'] is int
                          ? meta['status'] as int
                          : 0;
                      final note = (meta['note'] as String? ?? '').trim();
                      final statusText = _statusLabel(status);
                      final allChapters = lib.chapters(id);
                      final scanlatorMap = <String, String>{};
                      final numCounts = <double, int>{};
                      for (final ch in allChapters) {
                        final s = (ch['scanlator'] as String? ?? '').trim();
                        if (s.isNotEmpty) {
                          scanlatorMap.putIfAbsent(s.toLowerCase(), () => s);
                        }
                        final n = parseChapterNum(ch);
                        if (n != null) {
                          numCounts[n] = (numCounts[n] ?? 0) + 1;
                        }
                      }
                      final availableScanlators = scanlatorMap.values.toList()
                        ..sort((a, b) =>
                            a.toLowerCase().compareTo(b.toLowerCase()));
                      final hiddenScanlators = lib.filteredScanlators
                          .map((e) => e.trim().toLowerCase())
                          .toSet();
                      final availableScanlatorKeys =
                          availableScanlators.map((e) => e.toLowerCase()).toSet();
                      final activeHiddenScanlators =
                          hiddenScanlators.intersection(availableScanlatorKeys);
                      final duplicateChapterIds = <int>{
                        for (final ch in allChapters)
                          if (parseChapterNum(ch) != null &&
                              (numCounts[parseChapterNum(ch)!] ?? 0) >= 2)
                            ch['id'] as int,
                      };
                      final firstDownloaded = allChapters
                          .where((ch) => ch['offline'] != null)
                          .firstOrNull;
                      final newest = allChapters.fold<JsonMap?>(
                          null,
                          (a, c) =>
                              a == null || c['visited'] > a['visited'] ? c : a);
                      final filteredChapters = allChapters.where((ch) {
                        final s = (ch['scanlator'] as String? ?? '')
                            .trim()
                            .toLowerCase();
                        if (s.isNotEmpty && hiddenScanlators.contains(s)) {
                          return false;
                        }
                        return switch (chapterFilter) {
                          '未读' => ch['finished'] != 1,
                          '已下载' => ch['offline'] != null,
                          '有书签' => ch['bookmark'] == 1,
                          _ => true,
                        };
                      }).toList();
                      final chapters = ascending
                          ? filteredChapters
                          : filteredChapters.reversed.toList();
                      final visibleChapterIds =
                          chapters.map((c) => c['id'] as int).toSet();
                      final allVisibleSelected = visibleChapterIds.isNotEmpty &&
                          visibleChapterIds.every(selectedChapterIds.contains);
                      final selectedChapters = allChapters
                          .where((c) => selectedChapterIds.contains(c['id']))
                          .toList();
                      final selectedOfflineIds = selectedChapters
                          .where((c) => c['offline'] != null)
                          .map((c) => c['id'] as int)
                          .toList();
                      final metaLine = [
                        if (author.isNotEmpty) '作者：$author',
                        if (artist.isNotEmpty && artist != author)
                          '作画：$artist',
                        if (statusText.isNotEmpty) statusText,
                      ].join(' · ');
                      Future<void> openScanlatorFilter() async {
                        final currentExcluded = Set<String>.from(
                          lib.filteredScanlators.map((e) => e.trim()),
                        );
                        await showDialog<void>(
                          context: ctx,
                          builder: (dCtx) => StatefulBuilder(
                            builder: (dCtx, dUpdate) => AlertDialog(
                              title: const Text('汉化组筛选'),
                              content: SizedBox(
                                width: 340,
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxHeight: 360),
                                  child: ListView(
                                    shrinkWrap: true,
                                    children: [
                                      const Padding(
                                        padding: EdgeInsets.only(bottom: 8),
                                        child: Text('取消勾选可隐藏对应汉化组的章节'),
                                      ),
                                      for (final name in availableScanlators)
                                        Builder(builder: (_) {
                                          final lower = name.toLowerCase();
                                          final isHidden = currentExcluded.any(
                                              (e) => e.toLowerCase() == lower);
                                          return CheckboxListTile(
                                            dense: true,
                                            title: Text(name),
                                            value: !isHidden,
                                            onChanged: (checked) {
                                              dUpdate(() {
                                                currentExcluded.removeWhere(
                                                    (e) =>
                                                        e.toLowerCase() ==
                                                        lower);
                                                if (checked != true) {
                                                  currentExcluded.add(name);
                                                }
                                              });
                                            },
                                          );
                                        }),
                                    ],
                                  ),
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () {
                                    final kept = lib.filteredScanlators.where(
                                      (e) => !availableScanlatorKeys
                                          .contains(e.trim().toLowerCase()),
                                    );
                                    lib.setFilteredScanlators(kept);
                                    Navigator.pop(dCtx);
                                  },
                                  child: const Text('显示全部'),
                                ),
                                FilledButton(
                                  onPressed: () {
                                    lib.setFilteredScanlators(currentExcluded);
                                    Navigator.pop(dCtx);
                                  },
                                  child: const Text('应用'),
                                ),
                              ],
                            ),
                          ),
                        );
                        if (ctx.mounted) update(() {});
                      }

                      return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 8, 6),
                                child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SizedBox(
                                          width: 82,
                                          height: 114,
                                          child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: IgnorePointer(
                                                  child: _Cover(
                                                      key: ValueKey([
                                                        currentBook['source'],
                                                        currentBook['url'],
                                                        currentBook['cover'],
                                                        coverRevision,
                                                        allChapters.firstOrNull?[
                                                            'url']
                                                      ].join('|')),
                                                      library: lib,
                                                      book: currentBook,
                                                      chapter: allChapters
                                                          .firstOrNull)))),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                            Text(currentBook['title'],
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: Theme.of(ctx)
                                                    .textTheme
                                                    .titleMedium),
                                            const SizedBox(height: 4),
                                            Text(
                                                '${allChapters.length} 章 · ${isLocal ? '本地漫画' : '在线图源'}',
                                                style: Theme.of(ctx)
                                                    .textTheme
                                                    .bodySmall),
                                            if (metaLine.isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              Text(metaLine,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(ctx)
                                                      .textTheme
                                                      .bodySmall),
                                            ],
                                            if (note.isNotEmpty) ...[
                                              const SizedBox(height: 6),
                                              InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  onTap: () async {
                                                    final text = await prompt(
                                                        '作品备注',
                                                        initial: note,
                                                        help: '留空可清除备注');
                                                    if (text != null) {
                                                      lib.setBookNote(id, text);
                                                      if (ctx.mounted) {
                                                        update(() {});
                                                      }
                                                    }
                                                  },
                                                  child: Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 4),
                                                      decoration: BoxDecoration(
                                                          color: Theme.of(ctx)
                                                              .colorScheme
                                                              .secondaryContainer,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(6)),
                                                      child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            const Icon(
                                                                Icons
                                                                    .sticky_note_2_outlined,
                                                                size: 14),
                                                            const SizedBox(
                                                                width: 4),
                                                            Flexible(
                                                                child: Text(
                                                                    note,
                                                                    maxLines: 1,
                                                                    overflow:
                                                                        TextOverflow
                                                                            .ellipsis,
                                                                    style: Theme.of(
                                                                            ctx)
                                                                        .textTheme
                                                                        .labelSmall)),
                                                          ]))),
                                            ],
                                          ])),
                                      IconButton(
                                          tooltip: '关闭',
                                          onPressed: () => Navigator.pop(ctx),
                                          icon: const Icon(Icons.close)),
                                    ])),
                            if (genres.isNotEmpty)
                              Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 0, 16, 6),
                                  child: Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        for (final g in genres)
                                          Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: Theme.of(ctx)
                                                      .colorScheme
                                                      .surfaceContainerHighest,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          12)),
                                              child: Text(g,
                                                  style: Theme.of(ctx)
                                                      .textTheme
                                                      .labelSmall)),
                                      ])),
                            if (description.isNotEmpty)
                              Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 0, 16, 4),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(description,
                                            maxLines: descExpanded ? 12 : 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(ctx)
                                                .textTheme
                                                .bodySmall),
                                        if (description.length > 60 ||
                                            description.contains('\n'))
                                          Align(
                                              alignment: Alignment.centerRight,
                                              child: TextButton(
                                                  style: TextButton.styleFrom(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8),
                                                      minimumSize:
                                                          const Size(0, 26),
                                                      tapTargetSize:
                                                          MaterialTapTargetSize
                                                              .shrinkWrap),
                                                  onPressed: () => update(() =>
                                                      descExpanded =
                                                          !descExpanded),
                                                  child: Text(descExpanded
                                                      ? '收起简介'
                                                      : '展开简介'))),
                                      ])),
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    alignment: WrapAlignment.center,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (newest != null)
                                        FilledButton.icon(
                                            icon: const Icon(
                                                Icons.menu_book_outlined),
                                            label: Text(newest['visited'] == 0
                                                ? '开始阅读'
                                                : '继续阅读'),
                                            onPressed: () async {
                                              await read(
                                                  currentBook, newest['id']);
                                              if (ctx.mounted) update(() {});
                                            }),
                                      FilledButton.tonalIcon(
                                          icon: Icon(isFav
                                              ? Icons.bookmark_remove_outlined
                                              : Icons.bookmark_add_outlined),
                                          label: Text(isFav ? '移出书架' : '加入书架'),
                                          onPressed: () {
                                            lib.favorite(id, !isFav);
                                            if (ctx.mounted) update(() {});
                                          }),
                                      IconButton(
                                          tooltip: '管理分类',
                                          onPressed: () => categories(id),
                                          icon:
                                              const Icon(Icons.label_outline)),
                                      IconButton(
                                          tooltip: '作品备注',
                                          onPressed: () async {
                                            final text = await prompt('作品备注',
                                                initial: note, help: '留空可清除备注');
                                            if (text != null) {
                                              lib.setBookNote(id, text);
                                              if (ctx.mounted) update(() {});
                                            }
                                          },
                                          icon: const Icon(
                                              Icons.sticky_note_2_outlined)),
                                      IconButton(
                                          tooltip: '追踪与同步',
                                          onPressed: () =>
                                              tracking(currentBook),
                                          icon: const Icon(Icons.sync)),
                                      if (!isLocal)
                                        IconButton(
                                            tooltip: '跨图源迁移',
                                            onPressed: () async {
                                              await _migrationCandidatesDialog(
                                                  currentBook);
                                            },
                                            icon: const Icon(Icons.swap_horiz)),
                                      if (!isLocal)
                                        PopupMenuButton<String>(
                                            tooltip: '批量下载',
                                            icon: const Icon(Icons
                                                .download_for_offline_outlined),
                                            onSelected: (choice) {
                                              final int? limit = switch (choice) {
                                                '5' => 5,
                                                '10' => 10,
                                                _ => null,
                                              };
                                              final n =
                                                  lib.enqueueUnreadDownloads(id,
                                                      limit: limit);
                                              notice(n > 0
                                                  ? '已加入队列 $n 话'
                                                  : '没有待下载的未读章节');
                                              if (ctx.mounted) update(() {});
                                            },
                                            itemBuilder: (_) => const [
                                                  PopupMenuItem(
                                                      value: '5',
                                                      child: Text('下载未读前 5 话')),
                                                  PopupMenuItem(
                                                      value: '10',
                                                      child:
                                                          Text('下载未读前 10 话')),
                                                  PopupMenuItem(
                                                      value: 'all',
                                                      child: Text('下载全部未读')),
                                                ]),
                                      if (!isLocal)
                                        TextButton.icon(
                                            onPressed: refreshingDetails
                                                ? null
                                                : () async {
                                                    update(() =>
                                                        refreshingDetails =
                                                            true);
                                                    try {
                                                      await lib.fetchDetails(
                                                          currentBook);
                                                      notice('作品详情已刷新');
                                                    } catch (e) {
                                                      notice(e);
                                                    } finally {
                                                      if (ctx.mounted) {
                                                        update(() =>
                                                            refreshingDetails =
                                                                false);
                                                      }
                                                    }
                                                  },
                                            icon: refreshingDetails
                                                ? const SizedBox(
                                                    width: 14,
                                                    height: 14,
                                                    child:
                                                        CircularProgressIndicator(
                                                            strokeWidth: 2))
                                                : const Icon(
                                                    Icons.info_outline,
                                                    size: 18),
                                            label: const Text('刷新详情')),
                                      if (!isLocal)
                                        IconButton(
                                            tooltip: '刷新封面',
                                            onPressed: refreshingCover
                                                ? null
                                                : () async {
                                                    update(() =>
                                                        refreshingCover = true);
                                                    try {
                                                      await lib.refreshCover(
                                                          currentBook);
                                                      if (ctx.mounted) {
                                                        coverRevision++;
                                                      }
                                                      notice('封面已刷新');
                                                    } catch (e) {
                                                      notice(e);
                                                    } finally {
                                                      if (ctx.mounted) {
                                                        update(() =>
                                                            refreshingCover =
                                                                false);
                                                      }
                                                    }
                                                  },
                                            icon: refreshingCover
                                                ? const SizedBox(
                                                    width: 16,
                                                    height: 16,
                                                    child:
                                                        CircularProgressIndicator(
                                                            strokeWidth: 2))
                                                : const Icon(
                                                    Icons.image_outlined)),
                                      IconButton(
                                          tooltip: '导出为 PDF',
                                          onPressed: exportingPdf ||
                                                  firstDownloaded == null
                                              ? null
                                              : () async {
                                                  update(() =>
                                                      exportingPdf = true);
                                                  try {
                                                    final file = await lib
                                                        .exportChapterPdf(
                                                            currentBook,
                                                            firstDownloaded);
                                                    notice(
                                                        '已导出 PDF 到 ${file.path}');
                                                  } catch (e) {
                                                    notice(e);
                                                  } finally {
                                                    if (ctx.mounted) {
                                                      update(() =>
                                                          exportingPdf = false);
                                                    }
                                                  }
                                                },
                                          icon: exportingPdf
                                              ? const SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child:
                                                      CircularProgressIndicator(
                                                          strokeWidth: 2))
                                              : const Icon(
                                                  Icons.picture_as_pdf_outlined)),
                                      IconButton(
                                          tooltip: '相关推荐',
                                          onPressed: () =>
                                              recommendationsPanel(currentBook),
                                          icon: const Icon(
                                              Icons.auto_awesome_outlined)),
                                      if (canOpenInBrowser) ...[
                                        IconButton(
                                            tooltip: '在浏览器打开原网页',
                                            onPressed: () async {
                                              try {
                                                await launchUrl(parsedBookUri,
                                                    mode: LaunchMode
                                                        .externalApplication);
                                              } catch (e) {
                                                notice(e);
                                              }
                                            },
                                            icon: const Icon(
                                                Icons.open_in_browser)),
                                        IconButton(
                                            tooltip: '内置 WebView2 验证',
                                            onPressed: () => openWebViewVerify(
                                                parsedBookUri.toString(),
                                                sourceId: currentBook['source']
                                                    ?.toString()),
                                            icon: const Icon(
                                                Icons.verified_user_outlined)),
                                      ],
                                      IconButton(
                                          tooltip: '复制标题',
                                          onPressed: () async {
                                            await Clipboard.setData(
                                                ClipboardData(
                                                    text: currentBook['title']
                                                            ?.toString() ??
                                                        ''));
                                            notice('已复制标题');
                                          },
                                          icon: const Icon(Icons.copy_outlined)),
                                      IconButton(
                                          tooltip: '刷新目录',
                                          onPressed: () {
                                            Navigator.pop(ctx);
                                            run(() async {
                                              await lib.add(currentBook,
                                                  favorite: isFav);
                                              notice('目录已更新');
                                            });
                                          },
                                          icon: const Icon(Icons.refresh)),
                                    ])),
                            const Divider(height: 12),
                            Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 0, 12, 4),
                                child: Row(children: [
                                  IconButton(
                                      tooltip: ascending
                                          ? '正序（点击切换倒序）'
                                          : '倒序（点击切换正序）',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () =>
                                          update(() => ascending = !ascending),
                                      icon: Icon(ascending
                                          ? Icons.arrow_upward
                                          : Icons.arrow_downward)),
                                  Expanded(
                                      child: SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Row(children: [
                                            for (final f in const [
                                              '全部',
                                              '未读',
                                              '已下载',
                                              '有书签'
                                            ])
                                              Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          right: 6),
                                                  child: ChoiceChip(
                                                      label: Text(f),
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      selected:
                                                          chapterFilter == f,
                                                      onSelected: (_) => update(
                                                          () => chapterFilter =
                                                              f))),
                                            if (availableScanlators.isNotEmpty)
                                              Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          right: 6),
                                                  child: ActionChip(
                                                      avatar: Icon(
                                                          Icons.groups_outlined,
                                                          size: 16,
                                                          color: activeHiddenScanlators
                                                                  .isNotEmpty
                                                              ? Theme.of(ctx)
                                                                  .colorScheme
                                                                  .primary
                                                              : null),
                                                      label: Text(
                                                          activeHiddenScanlators
                                                                  .isEmpty
                                                              ? '汉化组'
                                                              : '汉化组 (已过滤 ${activeHiddenScanlators.length})'),
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                      onPressed:
                                                          openScanlatorFilter)),
                                          ]))),
                                  IconButton(
                                      tooltip: '章节多选',
                                      visualDensity: VisualDensity.compact,
                                      isSelected: chapterSelectMode,
                                      onPressed: () => update(() {
                                            chapterSelectMode =
                                                !chapterSelectMode;
                                            if (!chapterSelectMode) {
                                              selectedChapterIds.clear();
                                            }
                                          }),
                                      icon: const Icon(Icons.checklist,
                                          size: 20)),
                                  Text('${chapters.length} 话',
                                      style: Theme.of(ctx).textTheme.bodySmall),
                                ])),
                            if (chapterSelectMode)
                              Card(
                                  margin:
                                      const EdgeInsets.fromLTRB(12, 0, 12, 6),
                                  child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 6),
                                      child: Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                                '已选 ${selectedChapterIds.length} 话',
                                                style: Theme.of(ctx)
                                                    .textTheme
                                                    .titleSmall),
                                            TextButton(
                                                onPressed: visibleChapterIds
                                                        .isEmpty
                                                    ? null
                                                    : () => update(() {
                                                          if (allVisibleSelected) {
                                                            selectedChapterIds
                                                                .removeAll(
                                                                    visibleChapterIds);
                                                          } else {
                                                            selectedChapterIds
                                                                .addAll(
                                                                    visibleChapterIds);
                                                          }
                                                        }),
                                                child: Text(allVisibleSelected
                                                    ? '取消全选'
                                                    : '全选')),
                                            TextButton(
                                                onPressed:
                                                    selectedChapterIds.isEmpty
                                                        ? null
                                                        : () {
                                                            lib.markChaptersRead(
                                                                selectedChapterIds,
                                                                true);
                                                            if (ctx.mounted) {
                                                              update(() {});
                                                            }
                                                          },
                                                child: const Text('标为已读')),
                                            TextButton(
                                                onPressed:
                                                    selectedChapterIds.isEmpty
                                                        ? null
                                                        : () {
                                                            lib.markChaptersRead(
                                                                selectedChapterIds,
                                                                false);
                                                            if (ctx.mounted) {
                                                              update(() {});
                                                            }
                                                          },
                                                child: const Text('标为未读')),
                                            if (!isLocal)
                                              TextButton(
                                                  onPressed:
                                                      selectedChapters.isEmpty
                                                          ? null
                                                          : () {
                                                              var n = 0;
                                                              for (final c
                                                                  in selectedChapters) {
                                                                if (c['offline'] ==
                                                                    null) {
                                                                  lib.enqueueDownload(
                                                                      currentBook,
                                                                      c);
                                                                  n++;
                                                                }
                                                              }
                                                              notice(n > 0
                                                                  ? '已加入下载队列 $n 话'
                                                                  : '所选章节均已下载');
                                                            },
                                                  child: const Text('下载')),
                                            if (!isLocal &&
                                                selectedOfflineIds.isNotEmpty)
                                              TextButton(
                                                  onPressed: () async {
                                                    if (!await confirm(
                                                        '批量删除离线章节？',
                                                        '将移除已选 ${selectedOfflineIds.length} 话的离线文件，保留阅读进度和书签。')) {
                                                      return;
                                                    }
                                                    try {
                                                      await lib
                                                          .batchDeleteOffline(
                                                              selectedOfflineIds);
                                                      notice(
                                                          '已删除 ${selectedOfflineIds.length} 话离线文件');
                                                    } catch (e) {
                                                      notice(e);
                                                    }
                                                    if (ctx.mounted) {
                                                      update(() {});
                                                    }
                                                  },
                                                  child: const Text('删除离线')),
                                            FilledButton.tonal(
                                                onPressed: () => update(() {
                                                      chapterSelectMode = false;
                                                      selectedChapterIds
                                                          .clear();
                                                    }),
                                                child: const Text('完成')),
                                          ]))),
                            Expanded(
                                child: chapters.isEmpty
                                    ? const Center(child: Text('没有符合筛选条件的章节'))
                                    : ListView.builder(
                                        itemCount: chapters.length,
                                        itemBuilder: (context, i) {
                                          final ch = chapters[i];
                                          final int cid = ch['id'];
                                          final bool finished =
                                              ch['finished'] == 1;
                                          final bool downloaded =
                                              ch['offline'] != null;
                                          final bool isDuplicate =
                                              duplicateChapterIds.contains(cid);
                                          final bool isSelected =
                                              chapterSelectMode &&
                                                  selectedChapterIds
                                                      .contains(cid);
                                          final progress = lib.downloads[cid];
                                          final subParts = <String>[
                                            ch['visited'] == 0
                                                ? (finished ? '已读' : '未读')
                                                : '${finished ? '已读 · ' : ''}第 ${ch['page']} / ${ch['total']} 页',
                                            if ((ch['scanlator'] as String? ??
                                                    '')
                                                .isNotEmpty)
                                              ch['scanlator'] as String,
                                            if (ch['uploaded'] is int &&
                                                (ch['uploaded'] as int) > 0)
                                              _formatDate(
                                                  ch['uploaded'] as int),
                                          ];
                                          return _chapterMenu(ch, ListTile(
                                              selected: isSelected,
                                              leading: chapterSelectMode
                                                  ? Checkbox(
                                                      value: isSelected,
                                                      onChanged: (_) =>
                                                          update(() {
                                                            if (!selectedChapterIds
                                                                .add(cid)) {
                                                              selectedChapterIds
                                                                  .remove(cid);
                                                            }
                                                          }))
                                                  : IconButton(
                                                      icon: Icon(
                                                          ch['bookmark'] == 1
                                                              ? Icons.bookmark
                                                              : Icons
                                                                  .bookmark_border),
                                                      onPressed: () =>
                                                          lib.bookmark(
                                                              cid,
                                                              ch['bookmark'] ==
                                                                  0)),
                                              title: Row(children: [
                                                Flexible(
                                                    child: Text(ch['name'],
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis)),
                                                if (isDuplicate) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 5,
                                                          vertical: 1),
                                                      decoration: BoxDecoration(
                                                          color: Theme.of(ctx)
                                                              .colorScheme
                                                              .tertiaryContainer,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(4)),
                                                      child: Text('重复',
                                                          style: Theme.of(ctx)
                                                              .textTheme
                                                              .labelSmall
                                                              ?.copyWith(
                                                                  color: Theme.of(
                                                                          ctx)
                                                                      .colorScheme
                                                                      .onTertiaryContainer,
                                                                  fontSize:
                                                                      10))),
                                                ],
                                              ]),
                                              subtitle: Text(subParts
                                                  .where((s) => s.isNotEmpty)
                                                  .join(' · ')),
                                              onLongPress: () => update(() {
                                                    chapterSelectMode = true;
                                                    selectedChapterIds.add(cid);
                                                  }),
                                              onTap: () async {
                                                if (chapterSelectMode) {
                                                  update(() {
                                                    if (!selectedChapterIds
                                                        .add(cid)) {
                                                      selectedChapterIds
                                                          .remove(cid);
                                                    }
                                                  });
                                                  return;
                                                }
                                                await read(currentBook, cid);
                                                if (ctx.mounted) update(() {});
                                              },
                                              trailing: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (!isLocal)
                                                      if (downloaded) ...[
                                                        const Icon(
                                                            Icons.offline_pin),
                                                        IconButton(
                                                            tooltip: '删除离线章节',
                                                            visualDensity:
                                                                VisualDensity
                                                                    .compact,
                                                            onPressed:
                                                                () async {
                                                              if (!await confirm(
                                                                  '删除离线章节？',
                                                                  '将移除「${ch['name']}」的本地离线文件，保留阅读进度和书签。')) {
                                                                return;
                                                              }
                                                              try {
                                                                await lib
                                                                    .deleteOffline(
                                                                        cid);
                                                                if (ctx
                                                                    .mounted) {
                                                                  update(() {});
                                                                }
                                                                notice(
                                                                    '已删除离线章节');
                                                              } catch (e) {
                                                                notice(e);
                                                              }
                                                            },
                                                            icon: const Icon(
                                                                Icons
                                                                    .delete_outline,
                                                                size: 20)),
                                                      ] else if (progress !=
                                                          null)
                                                        Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                                    horizontal:
                                                                        8),
                                                            child: SizedBox(
                                                                width: 22,
                                                                height: 22,
                                                                child: CircularProgressIndicator(
                                                                    value:
                                                                        progress,
                                                                    strokeWidth:
                                                                        2.5)))
                                                      else
                                                        IconButton(
                                                            tooltip: '下载本章',
                                                            onPressed: () {
                                                              lib.enqueueDownload(
                                                                  currentBook,
                                                                  ch);
                                                              notice(lib
                                                                      .downloadsPaused
                                                                  ? '已加入下载队列（当前已暂停）'
                                                                  : '已加入下载队列');
                                                            },
                                                            icon: const Icon(Icons
                                                                .download_outlined)),
                                                    PopupMenuButton<String>(
                                                        tooltip: '章节操作',
                                                        onSelected: (action) async {
                                                          switch (action) {
                                                            case 'toggle_read':
                                                              lib.markChaptersRead(
                                                                  [cid],
                                                                  !finished);
                                                            case 'mark_below':
                                                              lib.markChaptersBelow(
                                                                  id,
                                                                  cid,
                                                                  true);
                                                            case 'download':
                                                              lib.enqueueDownload(
                                                                  currentBook,
                                                                  ch);
                                                              notice(lib
                                                                      .downloadsPaused
                                                                  ? '已加入下载队列（当前已暂停）'
                                                                  : '已加入下载队列');
                                                            case 'delete_offline':
                                                              if (!await confirm(
                                                                  '删除离线章节？',
                                                                  '将移除「${ch['name']}」的本地离线文件，保留阅读进度和书签。')) {
                                                                return;
                                                              }
                                                              try {
                                                                await lib
                                                                    .deleteOffline(
                                                                        cid);
                                                                notice(
                                                                    '已删除离线章节');
                                                              } catch (e) {
                                                                notice(e);
                                                              }
                                                            case 'export_cbz':
                                                              try {
                                                                final file =
                                                                    await lib
                                                                        .exportChapterCbz(
                                                                            currentBook,
                                                                            ch);
                                                                notice(
                                                                    '已导出到 ${file.path}');
                                                              } catch (e) {
                                                                notice(e);
                                                              }
                                                            case 'export_pdf':
                                                              try {
                                                                final file =
                                                                    await lib
                                                                        .exportChapterPdf(
                                                                            currentBook,
                                                                            ch);
                                                                notice(
                                                                    '已导出 PDF 到 ${file.path}');
                                                              } catch (e) {
                                                                notice(e);
                                                              }
                                                          }
                                                          if (ctx.mounted) {
                                                            update(() {});
                                                          }
                                                        },
                                                        itemBuilder: (_) => [
                                                              PopupMenuItem(
                                                                  value:
                                                                      'toggle_read',
                                                                  child: Text(finished
                                                                      ? '标记未读'
                                                                      : '标记已读')),
                                                              const PopupMenuItem(
                                                                  value:
                                                                      'mark_below',
                                                                  child: Text(
                                                                      '标记此话及之前已读')),
                                                              if (!isLocal &&
                                                                  !downloaded &&
                                                                  progress ==
                                                                      null)
                                                                const PopupMenuItem(
                                                                    value:
                                                                        'download',
                                                                    child: Text(
                                                                        '下载离线')),
                                                              if (downloaded)
                                                                const PopupMenuItem(
                                                                    value:
                                                                        'export_cbz',
                                                                    child: Text(
                                                                        '导出为 CBZ')),
                                                              if (downloaded)
                                                                const PopupMenuItem(
                                                                    value:
                                                                        'export_pdf',
                                                                    child: Text(
                                                                        '导出为 PDF')),
                                                              if (!isLocal &&
                                                                  downloaded)
                                                                const PopupMenuItem(
                                                                    value:
                                                                        'delete_offline',
                                                                    child: Text(
                                                                        '删除离线')),
                                                            ]),
                                                  ])));
                                        }))
                          ]);
                    }))));
  }

  Widget empty(IconData icon, String title, String hint) => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 52, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(hint, textAlign: TextAlign.center))
      ]));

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
                                            lib.labels(id).contains(name))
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
      if (next != null && next.isNotEmpty) {
        final saved = lib.categorySort(next);
        if (saved != null) {
          order = saved.order;
          sortAscending = saved.ascending;
        }
      }
    });
  }

  List<JsonMap> _computeVisibleBooks() {
    final base = lib
        .filtered(
          term: query.text,
          label: category,
          source: origin,
          order: order,
        )
        .where((b) => !_isBookHidden(b))
        .toList();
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

  Future<void> _runLibraryUpdate() async {
    if (busy || _updatingLibrary) return;
    final candidates = lib.books
        .where(
            (b) => !_isBookHidden(b) && lib.includedInUpdates(b['id'] as int))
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
        final beforeCount = lib.chapters(id).length;
        try {
          await lib.add(b);
          final added = lib.chapters(id).length - beforeCount;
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
          notice(newChapters > 0
              ? '书架已更新，发现 $newChapters 话新章节'
              : '书架已更新，暂无新章节');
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

  Widget _categoryBar() {
    final visibleCats = lib.orderedCategories.where((name) {
      if (lib.hiddenCategoriesUnlocked) return true;
      return lib.categoryMeta(name)['isHidden'] != true;
    });
    final items = <String?>[null, '', ...visibleCats];
    return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Row(children: [
          for (final name in items)
            Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                    label: Text(name == '' ? '未分类' : name ?? '全部'),
                    selected: category == name,
                    onSelected: (v) => _selectCategory(v ? name : null))),
        ]));
  }

  Widget _batchBar(List<JsonMap> visibleBooks) {
    final visibleIds = visibleBooks.map((b) => b['id'] as int).toSet();
    final allSelected = visibleIds.isNotEmpty &&
        visibleIds.every((id) => _selectedBooks.contains(id));
    return Card(
        margin: const EdgeInsets.only(top: 8),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('已选 ${_selectedBooks.length} 本',
                      style: Theme.of(context).textTheme.titleSmall),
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
                  TextButton.icon(
                      icon: const Icon(Icons.label_outline, size: 18),
                      onPressed:
                          _selectedBooks.isEmpty ? null : _batchCategoryDialog,
                      label: const Text('批量分类')),
                  TextButton.icon(
                      icon:
                          const Icon(Icons.bookmark_remove_outlined, size: 18),
                      onPressed: _selectedBooks.isEmpty
                          ? null
                          : () async {
                              final ids = List<int>.of(_selectedBooks);
                              if (!await confirm('批量移出书架？',
                                  '将移出已选的 ${ids.length} 本漫画，保留原文件和阅读进度。')) {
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
                  FilledButton.tonal(
                      onPressed: () => setState(() {
                            _selectMode = false;
                            _selectedBooks.clear();
                          }),
                      child: const Text('完成')),
                ])));
  }

  Widget _chapterMenu(JsonMap ch, Widget child) {
    final id = ch['id'] as int;
    final bookId = ch['book'] as int;
    final readAlready = ch['finished'] == 1;
    final marked = ch['bookmark'] == 1;
    return _actions({
      '阅读章节': () => read(lib.book(bookId), id),
      '作品详情': () => detail(lib.book(bookId)),
      (marked ? '取消书签' : '添加书签'): () => lib.bookmark(id, !marked),
      (readAlready ? '标为未读' : '标为已读'): () => lib.markChaptersRead([id], !readAlready),
      if (ch['offline'] == null)
        '下载章节': () {
          final b = lib.book(bookId);
          if (b['source'] == 'local') {
            notice('本地章节无需下载');
          } else {
            lib.enqueueDownload(b, ch);
          }
        }
      else
        '删除离线文件': () async {
          if (await confirm('删除离线文件？', '保留本章节的阅读进度和书签。') && mounted) {
            await lib.deleteOffline(id);
          }
        },
      if ((ch['visited'] as int? ?? 0) > 0)
        '清除此章历史': () => lib.clearHistory(chapterId: id),
    }, child);
  }

  Future<void> _showBookContextMenu(
    BuildContext ctx,
    Offset position,
    JsonMap book,
    List<JsonMap> chapters,
  ) async {
    final int bookId = book['id'] as int;
    final allIds = chapters.map((c) => c['id'] as int).toList();
    final newest = chapters.fold<JsonMap?>(
      null,
      (a, c) =>
          a == null || (c['visited'] as int? ?? 0) > (a['visited'] as int? ?? 0)
              ? c
              : a,
    );
    final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox;
    final origin = overlay.globalToLocal(position);
    final choice = await showMenu<String>(
      context: ctx,
      position: RelativeRect.fromRect(
        origin & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'continue',
          enabled: newest != null,
          child: const Text('继续阅读'),
        ),
        const PopupMenuItem(
          value: 'categories',
          child: Text('管理分类'),
        ),
        const PopupMenuItem(
          value: 'note',
          child: Text('编辑备注'),
        ),
        PopupMenuItem(
          value: 'mark_read',
          enabled: allIds.isNotEmpty,
          child: const Text('标记全部已读'),
        ),
        const PopupMenuItem(
          value: 'remove',
          child: Text('移出书架'),
        ),
      ],
    );
    if (!mounted || choice == null) return;
    if (prefs.appLockEnabled && !prefs.appUnlocked) return;
    switch (choice) {
      case 'continue':
        if (newest != null) await read(book, newest['id'] as int);
      case 'categories':
        await categories(bookId);
      case 'note':
        final currentNote =
            (lib.bookMeta(bookId)['note'] as String? ?? '').trim();
        final text =
            await prompt('作品备注', initial: currentNote, help: '留空可清除备注');
        if (text != null) {
          lib.setBookNote(bookId, text);
          refreshView();
        }
      case 'mark_read':
        lib.markChaptersRead(allIds, true);
        notice('已标记全部章节为已读');
      case 'remove':
        if (await confirm('移出书架？', '将「${book['title']}」移出书架，保留原文件和阅读进度。')) {
          lib.favorite(bookId, false);
          notice('已移出书架');
        }
    }
  }

  Future<void> _quickSwitcher() async {
    if (_quickSwitcherOpen || !mounted) return;
    _quickSwitcherOpen = true;
    try {
      const tabEntries = <(int, String, IconData)>[
        (0, '书架', Icons.auto_stories_outlined),
        (1, '更新', Icons.update_outlined),
        (2, '历史', Icons.history),
        (3, '浏览', Icons.explore_outlined),
        (4, '离线与同步', Icons.cloud_sync_outlined),
        (5, '下载队列', Icons.downloading_outlined),
        (6, '阅读统计', Icons.insights),
        (7, '更新日历', Icons.calendar_month_outlined),
      ];
      final picked = await showDialog<({String kind, int? tabIndex, JsonMap? book})>(
        context: context,
        builder: (_) => _QuickSwitcherDialog(
          tabs: tabEntries,
          sources: lib.sources.where((s) => !lib.hiddenSources.contains(s['id'])).toList(),
          books: lib.books.where((b) => !_isBookHidden(b)).toList(),
        ),
      );
      if (!mounted || picked == null) return;
      if (picked.kind == 'tab' && picked.tabIndex != null) {
        final idx = picked.tabIndex!;
        if (idx == 5) return await downloadQueuePanel();
        if (idx == 6) return await statsPanel();
        if (idx == 7) return await updateCalendarPanel();
        final cb = widget.onSelectTab;
        if (cb != null) {
          cb(idx);
        } else {
          final label = tabEntries.firstWhere((t) => t.$1 == idx).$2;
          notice('请使用侧边栏切换至「$label」');
        }
      } else if (picked.kind == 'source' && picked.book != null && !busy) {
        final selectedId = picked.book!['id'] as String?;
        widget.onSelectTab?.call(3);
        setState(() {
          source = selectedId;
          query.clear();
          criteria = {};
          latest = false;
          _sourceSupportsLatest = true;
          page = 0;
          more = false;
          results = [];
        });
        if (selectedId != null) {
          lib.site(selectedId).then((info) {
            if (!mounted || source != selectedId) return;
            final supportsLatest = info['latest'] != false;
            if (supportsLatest != _sourceSupportsLatest ||
                (!supportsLatest && latest)) {
              setState(() {
                _sourceSupportsLatest = supportsLatest;
                if (!supportsLatest) latest = false;
              });
            }
          }).catchError((_) {});
        }
        await search();
      } else if (picked.kind == 'book' && picked.book != null) {
        await detail(picked.book!);
      }
    } finally {
      _quickSwitcherOpen = false;
    }
  }

  Widget _continueReadingStrip(List<JsonMap> items) {
    final recentItems = items.take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 6),
          child: Text('继续阅读', style: Theme.of(context).textTheme.titleSmall),
        ),
        SizedBox(
          height: 112,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: recentItems.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (ctx, i) {
              final ch = recentItems[i];
              final book = lib.book(ch['book'] as int);
              final total = ch['total'] as int? ?? 0;
              final pageLabel = total > 0
                  ? '第 ${ch['page']} / $total 页'
                  : '继续阅读';
              return _chapterMenu(ch, SizedBox(
                width: 240,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  margin: EdgeInsets.zero,
                  child: InkWell(
                    onTap: busy ? null : () => read(book, ch['id'] as int),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 72,
                          child: IgnorePointer(
                            child: _Cover(
                              key: ValueKey([
                                'continue',
                                book['source'],
                                book['url'],
                                book['cover'],
                                ch['url'],
                              ].join('|')),
                              library: lib,
                              book: book,
                              chapter: ch,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  book['title']?.toString() ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx).textTheme.titleSmall,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  ch['name']?.toString() ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  pageLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(ctx).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ));
            },
          ),
        ),
      ],
    );
  }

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

  Future<void> _globalSearchSheet() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FractionallySizedBox(
          heightFactor: .88,
          child: _GlobalSearchSheet(
              library: lib,
              onOpenDetail: (book) async {
                if (mounted) await detail(book);
              })));

  Future<void> _manageSourcesDialog() => showDialog<void>(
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
                                  return _actions({
                                    (isPinned ? '取消置顶' : '置顶图源'): () => lib.togglePinSource(sid),
                                    '复制图源 ID': () => Clipboard.setData(ClipboardData(text: sid)),
                                  }, ListTile(
                                      title: Text('${s['name']}'),
                                      subtitle: Text('${s['lang']} · $sid',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                                tooltip: isPinned
                                                    ? '取消置顶'
                                                    : '置顶图源',
                                                icon: Icon(isPinned
                                                    ? Icons.push_pin
                                                    : Icons.push_pin_outlined),
                                                onPressed: () =>
                                                    lib.togglePinSource(sid)),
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
                                                  if (!isHidden &&
                                                      source == sid &&
                                                      mounted) {
                                                    setState(() {
                                                      source = null;
                                                      results = [];
                                                    });
                                                  }
                                                }),
                                          ])));
                                }));
                      })),
              actions: [
                FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('完成'))
              ]));

  Widget _badgePill(BuildContext ctx, String text,
          {Color? bg, Color? fg, IconData? icon}) =>
      Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(
              color: bg ?? Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(5)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              Icon(icon, size: 11, color: fg ?? Colors.white),
              const SizedBox(width: 2),
            ],
            Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                    color: fg ?? Colors.white,
                    fontSize: 10,
                    height: 1.1,
                    fontWeight: FontWeight.w600)),
          ]));

  Widget _groupHeader(BuildContext ctx, String label, int count) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
      child: Row(children: [
        Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.primary,
                    fontWeight: FontWeight.w600))),
        const SizedBox(width: 6),
        Text('$count', style: Theme.of(ctx).textTheme.labelSmall),
      ]));

  Widget _buildBookListCard(BuildContext ctx, JsonMap b) {
    final int bookId = b['id'] as int;
    final selected = _selectMode && _selectedBooks.contains(bookId);
    final chapters = lib.chapters(bookId);
    final unreadCount = chapters.where((e) => e['finished'] == 0).length;
    final downloadedCount = chapters.where((e) => e['offline'] != null).length;
    final subtitleParts = <String>[
      '${chapters.length} 章',
      if (showUnreadBadge) unreadCount == 0 ? '已读完' : '$unreadCount 未读',
      if (showDownloadedBadge && downloadedCount > 0) '$downloadedCount 离线',
      if (showSourceBadge) _sourceDisplayLabel(b),
    ];
    return Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(bottom: 8),
        shape: selected
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                    color: Theme.of(ctx).colorScheme.primary, width: 2))
            : null,
        child: GestureDetector(
            onSecondaryTapUp: busy
                ? null
                : (details) =>
                    _showBookContextMenu(ctx, details.globalPosition, b, chapters),
            child: ListTile(
                selected: selected,
                leading: SizedBox(
                    width: 44,
                    height: 62,
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: IgnorePointer(
                            child: _Cover(
                                key: ValueKey([
                                  'list',
                                  b['source'],
                                  b['url'],
                                  b['cover'],
                                  chapters.firstOrNull?['url']
                                ].join('|')),
                                library: lib,
                                book: b,
                                chapter: chapters.firstOrNull)))),
                title: Text(b['title']?.toString() ?? '',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(subtitleParts.join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: _selectMode
                    ? Icon(
                        selected ? Icons.check_circle : Icons.circle_outlined,
                        color: selected
                            ? Theme.of(ctx).colorScheme.primary
                            : null)
                    : const Icon(Icons.chevron_right),
                onLongPress: busy
                    ? null
                    : () => setState(() {
                          _selectMode = true;
                          _selectedBooks.add(bookId);
                        }),
                onTap: busy
                    ? null
                    : () async {
                        if (_selectMode) {
                          setState(() {
                            if (!_selectedBooks.add(bookId)) {
                              _selectedBooks.remove(bookId);
                            }
                          });
                          return;
                        }
                        await detail(b);
                      })));
  }

  Widget bookList(List<JsonMap> items) {
    if (items.isEmpty) {
      return empty(
          Icons.auto_stories_outlined,
          query.text.isEmpty ? '书架还是空的' : '没有匹配的漫画',
          '导入图片目录、CBZ 或 ZIP，也可以到「浏览」安装图源。');
    }
    if (groupBy != 'none') {
      final groups = lib.groupBooks(items, groupBy);
      return CustomScrollView(
          controller: _shelfScroll,
          slivers: [
            for (final g in groups) ...[
              if (g.key.isNotEmpty)
                SliverToBoxAdapter(
                    child: _groupHeader(context, g.key, g.value.length)),
              SliverList.builder(
                  itemCount: g.value.length,
                  itemBuilder: (ctx, i) => _buildBookListCard(ctx, g.value[i])),
            ],
          ]);
    }
    return ListView.builder(
        controller: _shelfScroll,
        padding: const EdgeInsets.only(top: 8),
        itemCount: items.length,
        itemBuilder: (ctx, i) => _buildBookListCard(ctx, items[i]));
  }

  Widget _buildBookGridCard(BuildContext ctx, JsonMap b, {bool online = false}) {
    final int? bookId = online ? null : b['id'] as int;
    final selected = !online && _selectMode && _selectedBooks.contains(bookId);
    final chapters = online ? <JsonMap>[] : lib.chapters(bookId!);
    final count = chapters.where((e) => e['finished'] == 0).length;
    final downloadedCount = chapters.where((e) => e['offline'] != null).length;
    final scheme = Theme.of(ctx).colorScheme;
    final hasLeftBadges = !online &&
        ((showUnreadBadge && count > 0) ||
            (showDownloadedBadge && downloadedCount > 0) ||
            showSourceBadge);
    return Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        shape: selected
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: scheme.primary, width: 2.5))
            : null,
        child: GestureDetector(
            onSecondaryTapUp: busy ? null : (details) {
              if (!online) {
                _showBookContextMenu(ctx, details.globalPosition, b, chapters);
                return;
              }
              _showActions(ctx, details.globalPosition, {
                '加入书架': () => run(() async {
                  await lib.add(b);
                  notice('已加入书架');
                }),
                '复制标题': () => Clipboard.setData(ClipboardData(text: b['title'])),
              });
            },
            child: InkWell(
                onLongPress: online || busy
                    ? null
                    : () => setState(() {
                          _selectMode = true;
                          _selectedBooks.add(bookId!);
                        }),
                onTap: busy
                    ? null
                    : () async {
                        if (!online) {
                          if (_selectMode) {
                            setState(() {
                              if (!_selectedBooks.add(bookId!)) {
                                _selectedBooks.remove(bookId);
                              }
                            });
                            return;
                          }
                          await detail(b);
                          return;
                        }
                        int? added;
                        await run(() async {
                          added = await lib.add(b, favorite: false);
                        });
                        if (mounted && added != null) {
                          await detail(lib.book(added!));
                        }
                      },
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                          child: Stack(fit: StackFit.expand, children: [
                        IgnorePointer(
                            child: _Cover(
                                key: ValueKey([
                                  b['source'],
                                  b['url'],
                                  b['cover'],
                                  chapters.firstOrNull?['url']
                                ].join('|')),
                                library: lib,
                                book: b,
                                chapter: chapters.firstOrNull)),
                        if (hasLeftBadges)
                          Positioned(
                              top: 6,
                              left: 6,
                              right: _selectMode ? 32 : 6,
                              child: Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [
                                if (showUnreadBadge && count > 0)
                                  _badgePill(ctx, '$count',
                                          bg: scheme.primary,
                                          fg: scheme.onPrimary),
                                    if (showDownloadedBadge &&
                                        downloadedCount > 0)
                                      _badgePill(ctx, '$downloadedCount',
                                          bg: scheme.secondaryContainer,
                                          fg: scheme.onSecondaryContainer,
                                          icon: Icons.offline_pin),
                                    if (showSourceBadge)
                                      _badgePill(ctx, _sourceDisplayLabel(b)),
                                  ])),
                        if (!online && _selectMode)
                          Positioned(
                              top: 6,
                              right: 6,
                              child: DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: selected
                                          ? scheme.primary
                                          : Colors.black54,
                                      shape: BoxShape.circle),
                                  child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                          selected
                                              ? Icons.check
                                              : Icons.circle_outlined,
                                          size: 18,
                                          color: Colors.white)))),
                      ])),
                      Padding(
                          padding: const EdgeInsets.fromLTRB(10, 9, 10, 2),
                          child: Text(b['title'],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(ctx).textTheme.titleSmall)),
                      Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                          child: Text(
                              online
                                  ? '查看详情与目录'
                                  : '${chapters.length} 章 · ${count == 0 ? '已读完' : '$count 未读'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(ctx).textTheme.bodySmall))
                    ]))));
  }

  Widget grid(List<JsonMap> items, {bool online = false}) {
    if (items.isEmpty) {
      return online
          ? empty(Icons.travel_explore, '没有搜索结果', '换个关键词或留空查看热门漫画')
          : empty(
              Icons.auto_stories_outlined,
              query.text.isEmpty ? '书架还是空的' : '没有匹配的漫画',
              '导入图片目录、CBZ 或 ZIP，也可以到「浏览」安装图源。');
    }
    final double maxExtent = switch (lib.option('ui.density', 'standard')) {
      'compact' => 150,
      'comfortable' => 260,
      _ => 204,
    };
    final double aspectRatio = !online && panoramaCover ? 1.18 : 0.63;
    final SliverGridDelegate delegate = !online &&
            gridColumns >= 1 &&
            gridColumns <= 10
        ? SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridColumns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: aspectRatio)
        : SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: maxExtent,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: aspectRatio);
    if (!online && groupBy != 'none') {
      final groups = lib.groupBooks(items, groupBy);
      return CustomScrollView(
          controller: _shelfScroll,
          slivers: [
            for (final g in groups) ...[
              if (g.key.isNotEmpty)
                SliverToBoxAdapter(
                    child: _groupHeader(context, g.key, g.value.length)),
              SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                      (ctx, i) => _buildBookGridCard(ctx, g.value[i]),
                      childCount: g.value.length),
                  gridDelegate: delegate),
            ],
          ]);
    }
    return GridView.builder(
        controller: online ? null : _shelfScroll,
        padding: const EdgeInsets.only(top: 12),
        gridDelegate: delegate,
        itemCount: items.length,
        itemBuilder: (ctx, i) =>
            _buildBookGridCard(ctx, items[i], online: online));
  }

  Widget _updatesView() {
    final unreadOnly = _updatesFilter == '未读';
    final bookmarkedOnly = _updatesFilter == '已加书签';
    final offlineOnly = _updatesFilter == '已下载';
    final excludedScanlators = _updatesFilter == '排除屏蔽组'
        ? lib.filteredScanlators
        : const <String>{};
    final totalCount = lib.recentCount(
      unreadOnly: unreadOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
    );
    final filtered = lib.recent(
      unreadOnly: unreadOnly,
      bookmarkedOnly: bookmarkedOnly,
      offlineOnly: offlineOnly,
      excludedScanlators: excludedScanlators,
      limit: _updatesLimit,
    );
    final hasMore = filtered.length < totalCount;
    final entries = <({String? header, JsonMap? item})>[];
    String? currentHeader;
    for (final ch in filtered) {
      final label = _updateDateGroupLabel(ch['added'] as int? ?? 0);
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
      Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in const ['全部', '未读', '已下载', '已加书签', '排除屏蔽组'])
              ChoiceChip(
                  label: Text(f),
                  visualDensity: VisualDensity.compact,
                  selected: _updatesFilter == f,
                  onSelected: (_) => setState(() {
                        _updatesFilter = f;
                        _updatesLimit = _recentPageSize;
                      })),
            TextButton.icon(
                icon: const Icon(Icons.done_all, size: 18),
                label: const Text('批量标为已读'),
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
                      }),
            TextButton.icon(
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('下载未读'),
                onPressed: filtered.isEmpty
                    ? null
                    : () {
                        var queued = 0;
                        for (final ch in filtered) {
                          if (ch['finished'] == 1 || ch['offline'] != null) {
                            continue;
                          }
                          final b = lib.book(ch['book'] as int);
                          if (b['source'] == 'local') continue;
                          lib.enqueueDownload(b, ch);
                          queued++;
                        }
                        notice(queued > 0
                            ? '已加入下载队列 $queued 话'
                            : '没有可下载的在线未读章节');
                      }),
          ]),
      const SizedBox(height: 6),
      Expanded(
          child: filtered.isEmpty
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    empty(
                        Icons.collections_bookmark_outlined,
                        '暂无更新记录',
                        _updatesFilter == '全部'
                            ? '阅读或更新章节后会显示在这里。'
                            : '当前筛选条件下没有章节。'),
                    if (hasMore) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: () =>
                            setState(() => _updatesLimit += _recentPageSize),
                        child: Text('加载更多（已显示 ${filtered.length} / $totalCount）'),
                      ),
                    ],
                  ],
                )
              : ListView.builder(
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
                      return Padding(
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                          child: Text(entry.header!,
                              style: Theme.of(ctx)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(
                                      color: Theme.of(ctx).colorScheme.primary,
                                      fontWeight: FontWeight.w600)));
                    }
                    final ch = entry.item!;
                    final visited = ch['visited'] as int? ?? 0;
                    final finished = ch['finished'] == 1;
                    final downloaded = ch['offline'] != null;
                    final pageLabel = visited == 0
                        ? (finished ? '已读' : '未读')
                        : '${ch['page']} / ${ch['total']}';
                    return _chapterMenu(ch, ListTile(
                        leading: Icon(downloaded
                            ? Icons.offline_pin_outlined
                            : Icons.auto_stories),
                        title: Text(ch['title']?.toString() ?? '',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(ch['name']?.toString() ?? '',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: Text(pageLabel),
                        onTap: () => read(lib.book(ch['book']), ch['id'])));
                  })),
    ]);
  }

  Widget _historyView() {
    final queryText = _historyQuery.text.trim();
    final unfinishedOnly = _historyFilter == '未读完';
    final unreadOnly = _historyFilter == '作品有未读';
    final notInLibraryOnly = _historyFilter == '不在书架';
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
    final hasActiveFilter = queryText.isNotEmpty || _historyFilter != '全部';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
          controller: _historyQuery,
          onChanged: (_) => setState(() => _historyLimit = _recentPageSize),
          decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: '搜索历史书名或章节名',
              isDense: true,
              border: const OutlineInputBorder(),
              suffixIcon: _historyQuery.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _historyQuery.clear();
                        setState(() => _historyLimit = _recentPageSize);
                      }))),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        TextButton.icon(
          icon: const Icon(Icons.checklist),
          label: Text(_selectHistory ? '取消多选' : '历史多选'),
          onPressed: () => setState(() {
            _selectHistory = !_selectHistory;
            _historyIds.clear();
          }),
        ),
        if (_selectHistory) ...[
          TextButton(
              onPressed: () => setState(() {
                    _historyIds.addAll(filtered.map((c) => c['book'] as int));
                  }),
              child: const Text('全选')),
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
              selected: _historyFilter == f,
              onSelected: (_) => setState(() {
                    _historyFilter = f;
                    _historyLimit = _recentPageSize;
                  })),
      ]),
      const SizedBox(height: 6),
      Expanded(
          child: filtered.isEmpty
              ? empty(Icons.history, hasActiveFilter ? '没有匹配的历史记录' : '暂无记录',
                  hasActiveFilter ? '尝试调整搜索词或筛选条件。' : '阅读章节后会显示在这里。')
              : ListView.builder(
                  itemCount: filtered.length + (hasMore ? 1 : 0),
                  itemBuilder: (_, i) {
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
                    final hasBookCols = ch.containsKey('favorite') &&
                        ch.containsKey('source') &&
                        ch.containsKey('book_url') &&
                        ch.containsKey('cover');
                    final b = hasBookCols
                        ? <String, dynamic>{
                            'id': bookId,
                            'title': ch['title'],
                            'favorite': ch['favorite'],
                            'source': ch['source'],
                            'url': ch['book_url'],
                            'cover': ch['cover'],
                          }
                        : lib.book(bookId);
                    final isFav = b['favorite'] == 1;
                    final visited = ch['visited'] as int? ?? 0;
                    final subtitle = visited > 0
                        ? '${ch['name']} · ${_formatDateTime(visited)}'
                        : ch['name'] as String;
                    final pageLabel =
                        visited == 0 ? '未读' : '${ch['page']} / ${ch['total']}';
                    if (_selectHistory) {
                      return CheckboxListTile(
                        title: Text(ch['title'],
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(subtitle,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        value: _historyIds.contains(bookId),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _historyIds.add(bookId);
                          } else {
                            _historyIds.remove(bookId);
                          }
                        }),
                      );
                    }
                    return _chapterMenu(ch, ListTile(
                        leading: const Icon(Icons.history),
                        title: Text(ch['title']?.toString() ?? '',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(subtitle,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing:
                            Row(mainAxisSize: MainAxisSize.min, children: [
                          if (!isFav)
                            TextButton.icon(
                                style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8)),
                                icon: const Icon(Icons.bookmark_add_outlined,
                                    size: 16),
                                label: const Text('加入书架'),
                                onPressed: () {
                                  lib.favorite(bookId, true);
                                  notice('已加入书架');
                                }),
                          Text(pageLabel),
                          const SizedBox(width: 4),
                          IconButton(
                              tooltip: '清除此书历史',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.delete_outline, size: 20),
                              onPressed: () =>
                                  lib.clearHistory(bookId: bookId)),
                        ]),
                        onTap: () => read(b, ch['id'])));
                  })),
    ]);
  }

  Widget recent({bool offline = false}) {
    if (!offline && tab == 1) return _updatesView();
    if (!offline && tab == 2) return _historyView();
    final totalCount = lib.recentCount(history: false, offline: offline);
    final items =
        lib.recent(history: false, offline: offline, limit: _offlineLimit);
    final hasMore = items.length < totalCount;
    if (items.isEmpty) {
      return empty(Icons.collections_bookmark_outlined, '暂无记录',
          offline ? '打开在线漫画目录，点击章节右侧的下载按钮。' : '阅读或更新章节后会显示在这里。');
    }
    return ListView.builder(
        itemCount: items.length + (hasMore ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == items.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: OutlinedButton(
                  onPressed: () =>
                      setState(() => _offlineLimit += _recentPageSize),
                  child: Text('加载更多（已显示 ${items.length} / $totalCount）'),
                ),
              ),
            );
          }
          final ch = items[i];
          final visited = ch['visited'] as int? ?? 0;
          final pageLabel =
              visited == 0 ? '未读' : '${ch['page']} / ${ch['total']}';
          return _chapterMenu(ch, ListTile(
              leading: Icon(offline
                  ? Icons.offline_pin_outlined
                  : Icons.auto_stories),
              title: Text(ch['title']),
              subtitle: Text(ch['name'] as String),
              trailing: Text(pageLabel),
              onTap: () => read(lib.book(ch['book']), ch['id'])));
        });
  }

  Widget browse() {
    final pinned = lib.pinnedSources;
    final hidden = lib.hiddenSources;
    final sources = [
      for (final s in lib.sources)
        if (!hidden.contains(s['id'])) s
    ]..sort((a, b) {
        final ap = pinned.contains(a['id']) ? 0 : 1;
        final bp = pinned.contains(b['id']) ? 0 : 1;
        return ap.compareTo(bp);
      });
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 142),
          child: SingleChildScrollView(
              child: Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(
                onPressed: busy ? null : install,
                icon: const Icon(Icons.extension_outlined),
                label: const Text('安装 APK / JAR')),
            OutlinedButton.icon(
                onPressed: busy ? null : repositories,
                icon: const Icon(Icons.storefront_outlined),
                label: const Text('图源仓库')),
            OutlinedButton.icon(
                onPressed: busy ? null : _globalSearchSheet,
                icon: const Icon(Icons.travel_explore),
                label: const Text('聚合搜索')),
            OutlinedButton.icon(
                onPressed: busy ? null : migrationCenter,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('迁移中心')),
            IconButton(
                tooltip: '配置聚合搜索图源与优先级',
                onPressed: busy ? null : searchSourcesConfig,
                icon: const Icon(Icons.checklist_rtl)),
            IconButton(
                tooltip: 'Cookie 管理',
                onPressed: busy ? null : () => cookieManagerPanel(),
                icon: const Icon(Icons.cookie_outlined)),
            IconButton(
                tooltip: '管理图源显示与置顶',
                onPressed: busy ? null : _manageSourcesDialog,
                icon: const Icon(Icons.tune)),
            for (final s in sources)
              ChoiceChip(
                  avatar: pinned.contains(s['id'])
                      ? const Icon(Icons.push_pin, size: 14)
                      : null,
                  label: Text('${s['name']} · ${s['lang']}'),
                  selected: s['id'] == source,
                  onSelected: busy
                      ? null
                      : (selected) {
                          if (!selected) {
                            setState(() {
                              source = null;
                              results = [];
                            });
                            return;
                          }
                          setState(() {
                            source = s['id'];
                            query.clear();
                            criteria = {};
                            latest = false;
                            _sourceSupportsLatest = true;
                            page = 0;
                            more = false;
                            results = [];
                          });
                          final selectedId = s['id'] as String;
                          lib.site(selectedId).then((info) {
                            if (!mounted || source != selectedId) return;
                            final supportsLatest = info['latest'] != false;
                            if (supportsLatest != _sourceSupportsLatest ||
                                (!supportsLatest && latest)) {
                              setState(() {
                                _sourceSupportsLatest = supportsLatest;
                                if (!supportsLatest) latest = false;
                              });
                            }
                          }).catchError((_) {});
                          search();
                        })
          ]))),
      if (source != null) ...[
        Row(children: [
          TextButton.icon(
              icon: const Icon(Icons.tune),
              onPressed: busy ? null : filters,
              label: Text(criteria.isEmpty ? '筛选' : '已筛选')),
          IconButton(
              tooltip: '图源设置',
              onPressed: busy ? null : preferences,
              icon: const Icon(Icons.settings_outlined)),
          IconButton(
              tooltip: '网站登录与验证',
              onPressed: busy ? null : login,
              icon: const Icon(Icons.login)),
          IconButton(
              tooltip: '手动导入 Cookie',
              onPressed: busy ? null : _importCookieHeader,
              icon: const Icon(Icons.cookie_outlined)),
          IconButton(
              tooltip: '管理此图源 Cookie',
              onPressed: busy
                  ? null
                  : () => cookieManagerPanel(sourceId: source),
              icon: const Icon(Icons.manage_accounts_outlined)),
          IconButton(
              tooltip: '清除图源会话',
              onPressed: busy
                  ? null
                  : () => run(() async {
                        final id = source!;
                        if (await confirm(
                            '清除会话？', '移除此图源的登录信息，下次验证会使用新的浏览器配置。')) {
                          final oldProfile = lib.option('profile.$id', '0');
                          await lib.setSession(id, null);
                          lib.setOption('profile.$id',
                              DateTime.now().microsecondsSinceEpoch.toString());
                          final oldDir = Directory(
                              p.join(lib.home.path, 'webview', '$id-$oldProfile'));
                          if (await oldDir.exists()) {
                            try {
                              await oldDir.delete(recursive: true);
                            } catch (_) {/* File lock if still closing; profile rotation isolates next login. */}
                          }
                          notice('图源会话已清除');
                        }
                      }),
              icon: const Icon(Icons.logout)),
          Tooltip(
              message: _sourceSupportsLatest ? '' : '当前图源不支持最新列表',
              child: FilterChip(
                  label: const Text('最新'),
                  selected: _sourceSupportsLatest && latest,
                  onSelected: busy || !_sourceSupportsLatest
                      ? null
                      : (v) {
                          latest = v;
                          criteria = {};
                          query.clear();
                          search();
                        })),
        ]),
        TextField(
            controller: query,
            onChanged: (_) {
              if (latest) setState(() => latest = false);
            },
            onSubmitted: busy ? null : (_) => search(),
            decoration: InputDecoration(
                hintText: '搜索当前图源',
                suffixIcon: IconButton(
                    onPressed: busy ? null : () => search(),
                    icon: const Icon(Icons.search)))),
        Expanded(child: grid(results, online: true)),
        if (more)
          Center(
              child: TextButton(
                  onPressed: busy ? null : () => search(next: true),
                  child: const Text('下一页'))),
      ] else
        Expanded(
            child: ListView(children: [
          const SizedBox(height: 16),
          Row(children: [
            const Expanded(child: Text('已安装插件')),
            TextButton.icon(
                onPressed: busy
                    ? null
                    : () => run(() async {
                          final count = await lib.cleanupUnusedPluginJars();
                          notice(count > 0
                              ? '已清理 $count 个残留插件文件'
                              : '没有残留插件文件');
                        }),
                icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                label: const Text('清理残留插件')),
          ]),
          for (final plugin in lib.plugins)
            ListTile(
                title: Text(plugin['label']),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: '导出插件 JAR',
                      icon: const Icon(Icons.file_upload_outlined),
                      onPressed: busy
                          ? null
                          : () => run(() async {
                                final file = await lib.exportPluginJar(
                                  plugin['jar'] as String,
                                  p.join(lib.home.path, 'exports'),
                                  label: plugin['label'] as String?,
                                );
                                notice('已导出到 ${file.path}');
                              })),
                  IconButton(
                      tooltip: '停用插件',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => run(() async {
                            if (await confirm(
                                '停用此插件？', '保留书架、文件和进度，停用后在线章节不可用。')) {
                              await lib.uninstall(plugin['jar']);
                            }
                          })),
                ])),
          if (lib.plugins.isEmpty)
            const ListTile(title: Text('还没有图源。选择受信任的本地图源文件进行安装。')),
        ]))
    ]);
  }

  @override
  Widget build(BuildContext context) => Focus(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent || !_globalInputActive) {
          return KeyEventResult.ignored;
        }
        final action = InputControlConfig.instance.matchKeyEvent(event, inReader: false);
        if (action == null) return KeyEventResult.ignored;
        _handleAction(action);
        return KeyEventResult.handled;
      },
      child: Focus(
          autofocus: true,
          child: Scaffold(
              body: SafeArea(
                  child: ListenableBuilder(
                      listenable: lib,
                      builder: (context, _) {
                        final visibleBooks =
                            tab == 0 ? _computeVisibleBooks() : const <JsonMap>[];
                        final errorCount =
                            tab == 1 ? lib.updateErrors.length : 0;
                        final showContinue = tab == 0 &&
                            !_selectMode &&
                            query.text.trim().isEmpty &&
                            category == null &&
                            origin == null &&
                            flags.isEmpty &&
                            includeCategories.isEmpty &&
                            excludeCategories.isEmpty;
                        final continueItems = showContinue
                            ? lib.recent(
                                history: true,
                                deduplicateBooks: true,
                                limit: 8,
                              )
                            : const <JsonMap>[];
                            return Padding(
                            padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
                                child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Expanded(
                                        child: Text(
                                            const [
                                              '书架',
                                              '章节更新',
                                              '阅读历史',
                                              '浏览图源',
                                              '离线与同步'
                                            ][tab],
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .headlineSmall)),
                                    if (tab == 0)
                                      Flexible(
                                          flex: 3,
                                          child: SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    if (_hasHiddenCategories)
                                                      IconButton(
                                                          tooltip: lib
                                                                  .hiddenCategoriesUnlocked
                                                                      ? '锁定隐藏分类'
                                                                      : '解锁隐藏分类',
                                                          onPressed: () async {
                                                            if (lib
                                                                .hiddenCategoriesUnlocked) {
                                                              lib.setHiddenCategoriesUnlocked(
                                                                  false);
                                                              _clearHiddenCategoryFilters();
                                                              if (mounted) {
                                                                setState(() {});
                                                              }
                                                              return;
                                                            }
                                                            final pinInfo =
                                                                _readCategoryPin();
                                                            if (pinInfo
                                                                .corrupt) {
                                                              notice(
                                                                  '分类 PIN 数据已损坏，请在「管理分类」中重置 PIN');
                                                              return;
                                                            }
                                                            if (pinInfo.pin
                                                                .isNotEmpty) {
                                                              final input = await prompt(
                                                                  '输入分类 PIN',
                                                                  obscure: true,
                                                                  help:
                                                                      '验证通过后将显示隐藏分类');
                                                              if (!mounted ||
                                                                  input ==
                                                                      null) {
                                                                return;
                                                              }
                                                              if (input !=
                                                                  pinInfo.pin) {
                                                                notice(
                                                                    'PIN 不正确');
                                                                return;
                                                              }
                                                              if (pinInfo
                                                                  .legacy) {
                                                                try {
                                                                  lib.setSecret(
                                                                      'cat.pin',
                                                                      pinInfo
                                                                          .pin);
                                                                  lib.setOption(
                                                                      'cat.pin',
                                                                      '');
                                                                } catch (_) {}
                                                              }
                                                            }
                                                            lib.setHiddenCategoriesUnlocked(
                                                                true);
                                                            if (mounted) {
                                                              setState(() {});
                                                            }
                                                          },
                                                          icon: Icon(lib
                                                                  .hiddenCategoriesUnlocked
                                                              ? Icons
                                                                  .lock_open_outlined
                                                              : Icons
                                                                  .lock_outline)),
                                                    IconButton(
                                                        tooltip: '随机打开',
                                                        onPressed: busy
                                                            ? null
                                                            : () {
                                                                final pool = (lib
                                                                        .downloadedOnly
                                                                            ? lib
                                                                                .filtered()
                                                                    : lib.books)
                                                                        .where((b) =>
                                                                        !_isBookHidden(
                                                                            b))
                                                                    .toList();
                                                                final book = pool
                                                                        .isEmpty
                                                                    ? null
                                                                    : pool[Random()
                                                                        .nextInt(
                                                                            pool.length)];
                                                                if (book ==
                                                                    null) {
                                                                  notice(
                                                                      '书架中暂无可随机打开的漫画');
                                                                  return;
                                                                }
                                                                detail(book);
                                                              },
                                                        icon: const Icon(
                                                            Icons.shuffle)),
                                                    IconButton(
                                                        tooltip:
                                                            '快捷切换 (Ctrl+K)',
                                                        onPressed:
                                                            _quickSwitcher,
                                                        icon: const Icon(Icons
                                                            .bolt_outlined)),
                                                    IconButton(
                                                        tooltip: '切换视图模式',
                                                        onPressed: () {
                                                          final next = lib.option(
                                                                      'ui.viewMode',
                                                                      'grid') ==
                                                                  'list'
                                                              ? 'grid'
                                                              : 'list';
                                                          lib.setOption(
                                                              'ui.viewMode',
                                                              next);
                                                          setState(() {});
                                                        },
                                                        icon: Icon(lib.option(
                                                                    'ui.viewMode',
                                                                    'grid') ==
                                                                'list'
                                                            ? Icons.grid_view
                                                            : Icons
                                                                .view_list_outlined)),
                                                    IconButton(
                                                        tooltip: '切换书架密度',
                                                        onPressed: () {
                                                          final next = switch (
                                                              lib.option(
                                                                  'ui.density',
                                                                  'standard')) {
                                                            'compact' =>
                                                              'standard',
                                                            'standard' =>
                                                              'comfortable',
                                                            _ => 'compact',
                                                          };
                                                          lib.setOption(
                                                              'ui.density',
                                                              next);
                                                          setState(() {});
                                                        },
                                                        icon: const Icon(Icons
                                                            .grid_view_outlined)),
                                                    IconButton(
                                                        tooltip: '批量管理',
                                                        isSelected: _selectMode,
                                                            selectedIcon:
                                                            const Icon(
                                                                Icons.checklist),
                                                        onPressed: () =>
                                                            setState(() {
                                                              _selectMode =
                                                                  !_selectMode;
                                                              if (!_selectMode) {
                                                                _selectedBooks
                                                                    .clear();
                                                              }
                                                            }),
                                                        icon: const Icon(
                                                            Icons.checklist)),
                                                        IconButton(
                                                            tooltip: '分类与筛选',
                                                            onPressed:
                                                                libraryFilters,
                                                        icon: const Icon(
                                                            Icons.filter_list)),
                                                    IconButton(
                                                        tooltip: '迁移中心',
                                                        onPressed: busy
                                                            ? null
                                                            : migrationCenter,
                                                        icon: const Icon(
                                                            Icons.swap_horiz)),
                                                    IconButton(
                                                        tooltip: '导入漫画目录',
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                importBooks(
                                                                    true),
                                                        icon: const Icon(Icons
                                                            .create_new_folder_outlined)),
                                                    const SizedBox(width: 4),
                                                    FilledButton.icon(
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                importBooks(
                                                                    false),
                                                        icon: const Icon(
                                                            Icons.add),
                                                        label:
                                                            const Text('导入漫画')),
                                                  ]))),
                                    if (tab == 2)
                                      IconButton(
                                          tooltip: '清空历史',
                                          onPressed: () async {
                                            if (await confirm('清空阅读历史？',
                                                '将清除所有内置原生书籍的阅读记录，保留书架、书签和离线文件；非原生图源历史不受影响。')) {
                                              lib.clearHistory();
                                              notice('已清空阅读历史');
                                            }
                                          },
                                          icon: const Icon(
                                              Icons.delete_sweep_outlined)),
                                    if (tab == 4)
                                      IconButton(
                                          tooltip: '同步、备份与定时任务',
                                          onPressed: services,
                                          icon: const Icon(
                                              Icons.cloud_sync_outlined)),
                                    if (tab == 1)
                                      Flexible(
                                          flex: 3,
                                          child: SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    TextButton.icon(
                                                        icon: const Icon(
                                                            Icons
                                                                .calendar_month_outlined,
                                                            size: 18),
                                                        label:
                                                            const Text('更新日历'),
                                                        onPressed:
                                                            updateCalendarPanel),
                                                    Badge.count(
                                                        count: errorCount,
                                                        isLabelVisible:
                                                            errorCount > 0,
                                                        child: TextButton.icon(
                                                            icon: const Icon(
                                                                Icons
                                                                    .error_outline,
                                                                size: 18),
                                                            label: const Text(
                                                                '更新错误'),
                                                            onPressed:
                                                                updateErrorsPanel)),
                                                    TextButton.icon(
                                                        icon: const Icon(
                                                            Icons.refresh),
                                                        label:
                                                            const Text('更新书架'),
                                                        onPressed: busy ||
                                                                _updatingLibrary
                                                            ? null
                                                            : _runLibraryUpdate),
                                                  ]))),
                                  ]),
                                  const SizedBox(height: 12),
                                  if (busy && !_updatingLibrary)
                                    const LinearProgressIndicator(),
                          if (tab == 0) ...[
                            TextField(
                                controller: query,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                    prefixIcon: Icon(Icons.search),
                                    hintText: '搜索书架',
                                    border: OutlineInputBorder())),
                            _categoryBar(),
                            if (lib.downloadedOnly)
                              Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                              child: Align(
                                      alignment: Alignment.centerLeft,
                                                  child: InputChip(
                                                      avatar: const Icon(
                                              Icons.offline_pin_outlined,
                                                          size: 16),
                                          label: const Text('仅限已下载内容'),
                                                      deleteButtonTooltipMessage:
                                                          '关闭仅限已下载',
                                                      onDeleted: () {
                                            lib.setDownloadedOnly(false);
                                                        setState(() {});
                                                      }))),
                                        if (continueItems.isNotEmpty)
                                          _continueReadingStrip(continueItems),
                            if (_selectMode) _batchBar(visibleBooks),
                          ],
                          if (tab == 4)
                            Expanded(
                                child: ListView(children: [
                            ListTile(
                              leading: const Icon(Icons.restore),
                              title: const Text('导入旧书架备份'),
                              subtitle: const Text(
                                  '从 Tachiyomi / Suwayomi 备份添加收藏、章节和进度'),
                              onTap: busy
                                  ? null
                                  : () => run(() async {
                                        final path = (await FilePicker.platform
                                                .pickFiles())
                                            ?.files
                                            .firstOrNull
                                            ?.path;
                                        if (path == null ||
                                            !mounted ||
                                            !await confirm('导入旧书架？',
                                                              '仅添加缺失的在线收藏。同图源、同 URL 的已有漫画保持不变。插件、文件和账号需要另行配置。')) {
                                                        return;
                                                      }
                                        final result =
                                            await lib.importBackup(path);
                                        notice(
                                            '新增 ${result.added} 本，跳过 ${result.skipped} 本');
                                      }),
                            ),
                            SwitchListTile(
                                title: const Text('仅限已下载内容'),
                                subtitle:
                                    const Text('仅在书架等视图显示已下载离线章节的漫画'),
                                value: lib.downloadedOnly,
                                onChanged: (v) {
                                  lib.setDownloadedOnly(v);
                                  setState(() {});
                                }),
                            SwitchListTile(
                                title: const Text('无痕阅读'),
                                subtitle: const Text('新打开的漫画不写入阅读进度或历史'),
                                value: prefs.incognitoMode,
                                onChanged: (v) async {
                                  await prefs.setIncognitoMode(v);
                                  if (mounted) setState(() {});
                                }),
                            ListTile(
                              leading:
                                  const Icon(Icons.cleaning_services_outlined),
                                            title: const Text('清理图片与封面缓存'),
                              subtitle: const Text('清理在线页面与封面磁盘缓存，不影响已下载章节'),
                                            onTap: busy
                                                ? null
                                                : () => run(() async {
                                        final count =
                                            await lib.clearImageCache();
                                        notice(count > 0
                                            ? '已清理 $count 个缓存文件'
                                            : '缓存已是空的');
                                      }),
                            ),
                            ListTile(
                              leading: const Icon(Icons.bar_chart_outlined),
                                            title: const Text('阅读统计'),
                              subtitle: const Text('查看藏书概况与近 14 天阅读趋势'),
                              trailing: const Icon(Icons.chevron_right),
                                            onTap: statsPanel,
                                          ),
                                          ListTile(
                              leading: const Icon(Icons.copy_all_outlined),
                                            title: const Text('重复漫画检测'),
                              subtitle: const Text('查找书架中可能重复的条目'),
                              trailing: const Icon(Icons.chevron_right),
                                            onTap: duplicatesPanel,
                                          ),
                                          ListTile(
                              leading: const Icon(Icons.downloading_outlined),
                                            title: const Text('下载队列'),
                                            subtitle: Text(
                                                '${lib.downloadQueue.length} 项任务${lib.downloadsPaused ? ' · 已暂停' : ''}'),
                              trailing: const Icon(Icons.chevron_right),
                                            onTap: downloadQueuePanel,
                                          ),
                                          const ListTile(
                                              title: Text('已下载章节'),
                                subtitle: Text('本机 SQLite 漫画库 · 在线图源按需加载')),
                            SizedBox(height: 320, child: recent(offline: true)),
                                        ]))
                                      else
                                        Expanded(
                                            child: switch (tab) {
                            0 => lib.option('ui.viewMode', 'grid') == 'list'
                                ? bookList(visibleBooks)
                                : grid(visibleBooks),
                            3 => browse(),
                            _ => recent()
                          })
                        ]));
              })))));
}

class _QuickSwitcherDialog extends StatefulWidget {
  const _QuickSwitcherDialog({required this.tabs, required this.books, required this.sources});
  final List<JsonMap> sources;
  final List<(int, String, IconData)> tabs;
  final List<JsonMap> books;

  @override
  State<_QuickSwitcherDialog> createState() => _QuickSwitcherDialogState();
}

class _QuickSwitcherDialogState extends State<_QuickSwitcherDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _controller.text.trim().toLowerCase();
    final matchedTabs = widget.tabs
        .where((t) => q.isEmpty || t.$2.toLowerCase().contains(q))
        .toList();
    final matchedBooks = widget.books
        .where((b) =>
            q.isEmpty ||
            (b['title']?.toString() ?? '').toLowerCase().contains(q))
        .toList();
    final matchedSources = widget.sources.where((s) =>
        (s['name'] as String).toLowerCase().contains(q)).toList();
    final total = matchedTabs.length + matchedBooks.length + matchedSources.length;

    void submitFirst() {
      if (matchedTabs.isNotEmpty) {
        Navigator.pop(
          context,
          (kind: 'tab', tabIndex: matchedTabs.first.$1, book: null),
        );
      } else if (matchedBooks.isNotEmpty) {
        Navigator.pop(
          context,
          (kind: 'book', tabIndex: null, book: matchedBooks.first),
        );
      } else if (matchedSources.isNotEmpty) {
        Navigator.pop(context, (kind: 'source', tabIndex: null, book: matchedSources.first));
      }
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => submitFirst(),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.bolt_outlined),
                        hintText: '搜索页面、操作、漫画或图源…',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: total == 0
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: Text('没有匹配的页面或漫画')),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: total,
                        itemBuilder: (ctx, i) {
                          if (i < matchedTabs.length) {
                            final t = matchedTabs[i];
                            return ListTile(
                              dense: true,
                              leading: Icon(t.$3),
                              title: Text(t.$2),
                              subtitle: Text(t.$1 < 5 ? '页面' : '操作'),
                              onTap: () => Navigator.pop(
                                ctx,
                                (kind: 'tab', tabIndex: t.$1, book: null),
                              ),
                            );
                          }
                          if (i >= matchedTabs.length + matchedBooks.length) {
                            final item = matchedSources[i - matchedTabs.length - matchedBooks.length];
                            return ListTile(
                              dense: true,
                              leading: const Icon(Icons.public),
                              title: Text(item['name']),
                              subtitle: const Text('图源'),
                              onTap: () => Navigator.pop(ctx, (kind: 'source', tabIndex: null, book: item)),
                            );
                          }
                          final b = matchedBooks[i - matchedTabs.length];
                          return _actions({
                            '打开详情': () => Navigator.pop(ctx, (kind: 'book', tabIndex: null, book: b)),
                            '复制标题': () => Clipboard.setData(ClipboardData(text: b['title'])),
                          }, ListTile(
                            dense: true,
                            leading: const Icon(Icons.menu_book_outlined),
                            title: Text(
                              b['title']?.toString() ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: const Text('书架漫画'),
                            onTap: () => Navigator.pop(
                              ctx,
                              (kind: 'book', tabIndex: null, book: b),
                            ),
                          ));
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _statusLabel(int status) => switch (status) {
      1 => '连载中',
      2 => '已完结',
      3 => '已授权',
      4 => '出版已完结',
      5 => '已取消',
      6 => '休刊中',
      _ => '',
    };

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

String _formatDate(int raw) {
  final dt = _parseTimestamp(raw);
  if (dt == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

class _GlobalSearchSheet extends StatefulWidget {
  const _GlobalSearchSheet(
      {required this.library, required this.onOpenDetail});
  final Library library;
  final Future<void> Function(JsonMap book) onOpenDetail;
  @override
  State<_GlobalSearchSheet> createState() => _GlobalSearchSheetState();
}

class _GlobalSearchSheetState extends State<_GlobalSearchSheet> {
  final _controller = TextEditingController();
  bool _searching = false;
  bool _opening = false;
  bool _searched = false;
  String? _error;
  String _filter = '全部可见';
  int _searchGen = 0;
  List<({JsonMap source, List<JsonMap> items, String? error})> _groups =
      const [];

  @override
  void dispose() {
    _searchGen++;
    _controller.dispose();
    super.dispose();
  }

  void _stopSearch() {
    _searchGen++;
    if (mounted) {
      setState(() => _searching = false);
    }
  }

  Future<void> _submit() async {
    final term = _controller.text.trim();
    if (term.isEmpty) return;
    final token = ++_searchGen;
    setState(() {
      _searching = true;
      _searched = true;
      _error = null;
      _groups = const [];
    });
    try {
      await for (final entry in widget.library.globalSearchStream(
        term,
        isCancelled: () => !mounted || token != _searchGen,
      )) {
        if (!mounted || token != _searchGen) return;
        setState(() {
          _groups = [
            ..._groups,
            (source: entry.source, items: entry.items, error: entry.error),
          ];
        });
      }
    } catch (e) {
      if (!mounted || token != _searchGen) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted && token == _searchGen) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _openItem(JsonMap source, JsonMap item) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final id = await widget.library
          .add({'source': source['id'], ...item}, favorite: false);
      if (!mounted) return;
      await widget.onOpenDetail(widget.library.book(id));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSources = widget.library.sources.isNotEmpty;
    final pinned = widget.library.pinnedSources;
    final displayedGroups = switch (_filter) {
      '已置顶' => _groups
          .where((g) => pinned.contains(g.source['id']))
          .toList(),
      '仅有结果' => _groups.where((g) => g.items.isNotEmpty).toList(),
      _ => _groups,
    };
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(children: [
          Row(children: [
            Expanded(
                child: Text('聚合搜索',
                    style: Theme.of(context).textTheme.titleLarge)),
            IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _controller,
                    autofocus: true,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.travel_explore),
                        hintText: '输入关键词搜索全部已安装图源',
                        border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            if (_searching)
              OutlinedButton.icon(
                  onPressed: _stopSearch,
                  icon: const Icon(Icons.stop),
                  label: const Text('停止搜索'))
            else
              FilledButton.icon(
                  onPressed: !hasSources ? null : _submit,
                  icon: const Icon(Icons.search),
                  label: const Text('搜索')),
          ]),
          const SizedBox(height: 8),
          Align(
              alignment: Alignment.centerLeft,
              child: Wrap(spacing: 8, runSpacing: 6, children: [
                for (final f in const ['全部可见', '已置顶', '仅有结果'])
                  ChoiceChip(
                      label: Text(f),
                      visualDensity: VisualDensity.compact,
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f)),
              ])),
          if (_searching || _opening) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 8),
          Expanded(
              child: !hasSources
                  ? const Center(child: Text('尚未安装任何在线图源，请先在「浏览」中安装插件'))
                  : _error != null
                      ? Center(
                          child: Text(_error!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)))
                      : !_searched
                          ? const Center(child: Text('输入关键词后点击搜索'))
                          : _groups.isEmpty
                              ? Center(
                                  child: Text(
                                      _searching ? '正在跨图源搜索…' : '没有返回结果'))
                              : displayedGroups.isEmpty
                                  ? Center(
                                      child: Text(_searching
                                          ? '正在跨图源搜索，当前筛选条件下暂无结果…'
                                          : '当前筛选条件下没有结果'))
                                  : ListView.builder(
                                      itemCount: displayedGroups.length,
                                      itemBuilder: (ctx, i) {
                                        final entry = displayedGroups[i];
                                        final src = entry.source;
                                        return Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 14),
                                            child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(children: [
                                                    Expanded(
                                                        child: Text(
                                                            '${src['name']} · ${src['lang']}',
                                                            style: Theme.of(ctx)
                                                                .textTheme
                                                                .titleSmall)),
                                                    Text(
                                                        entry.error != null
                                                            ? '失败'
                                                            : '${entry.items.length} 条',
                                                        style: Theme.of(ctx)
                                                            .textTheme
                                                            .bodySmall),
                                                  ]),
                                                  const SizedBox(height: 6),
                                                  if (entry.error != null)
                                                    Text(entry.error!,
                                                        style: TextStyle(
                                                            color: Theme.of(ctx)
                                                                .colorScheme
                                                                .error,
                                                            fontSize: 12))
                                                  else if (entry.items.isEmpty)
                                                    Text('无匹配结果',
                                                        style: Theme.of(ctx)
                                                            .textTheme
                                                            .bodySmall)
                                                  else
                                                    SizedBox(
                                                        height: 210,
                                                        child: ListView.separated(
                                                                scrollDirection:
                                                                Axis.horizontal,
                                                                itemCount: entry
                                                                .items.length,
                                                            separatorBuilder:
                                                                (_, __) =>
                                                                    const SizedBox(
                                                                        width:
                                                                            10),
                                                            itemBuilder:
                                                                (ctx, j) {
                                                              final item = entry
                                                                  .items[j];
                                                              final cardBook = <String,
                                                                  dynamic>{
                                                                ...item,
                                                                'source':
                                                                    src['id'],
                                                              };
                                                              return _actions({
                                                                if (!_opening) '预览详情': () => _openItem(src, item),
                                                                '复制标题': () => Clipboard.setData(ClipboardData(text: item['title'])),
                                                              }, SizedBox(
                                                                  width: 126,
                                                                      child: Card(
                                                                      clipBehavior:
                                                                          Clip.antiAlias,
                                                                      margin: EdgeInsets
                                                                          .zero,
                                                                          child: InkWell(
                                                                          onTap: _opening
                                                                              ? null
                                                                              : () => _openItem(src, item),
                                                                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                                                            Expanded(
                                                                                child: IgnorePointer(
                                                                                    child: _Cover(
                                                                                        key: ValueKey([
                                                                                          src['id'],
                                                                                          item['url'],
                                                                                          item['cover']
                                                                                        ].join('|')),
                                                                                        library: widget.library,
                                                                                        book: cardBook))),
                                                                            Padding(
                                                                                padding: const EdgeInsets.all(6),
                                                                                child: Text(item['title']?.toString() ?? '',
                                                                                    maxLines: 2,
                                                                                    overflow: TextOverflow.ellipsis,
                                                                                    style: Theme.of(ctx).textTheme.bodySmall)),
                                                                          ])))));
                                                            })),
                                                ]));
                                      })),
        ]));
  }
}

class _Cover extends StatefulWidget {
  const _Cover(
      {super.key, required this.library, required this.book, this.chapter});
  final Library library;
  final JsonMap book;
  final JsonMap? chapter;
  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  late final Future<Uint8List> bytes = _read();
  Future<Uint8List> _read() async {
    final b = widget.book;
    if (b['source'] != 'local') {
      return base64Decode(await widget.library.cover(b));
    }
    final ch = widget.chapter!;
    final list = await widget.library.pages(b, ch);
    return widget.library.image(b, ch, list.first, 0);
  }

  @override
  Widget build(BuildContext context) {
    const fallback = Center(child: Icon(Icons.menu_book_outlined, size: 38));
    return FutureBuilder<Uint8List>(
        future: bytes,
        builder: (_, s) {
          final data = s.data;
          if (data == null) return fallback;
          if (isAvifBytes(data)) {
            final key = 'cover:${widget.key}:${identityHashCode(data)}';
            return Image(
                image: StreamImageProvider(
                    () => Stream.value(DownloadProgress(
                        data.length, data.length, key, '', data)),
                    key),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => fallback);
          }
          return Image.memory(data,
              fit: BoxFit.cover,
              cacheWidth: 360,
              errorBuilder: (_, __, ___) => fallback);
        });
  }
}
