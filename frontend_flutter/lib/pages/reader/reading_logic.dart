part of 'comic_reading_page.dart';

extension PageControllerExtension on PageController {
  void animatedJumpToPage(int page) {
    final current = this.page?.round() ?? 0;
    if ((current - page).abs() > 1) {
      jumpToPage(page > current ? page - 1 : page + 1);
    }
    animateToPage(page,
        duration: const Duration(milliseconds: 300), curve: Curves.ease);
  }

  void jumpByDeviceType(int page) {
    if (StateController.find<ComicReadingPageLogic>().mouseScroll ||
        !appdata.appSettings.readerPageTurnAnimation) {
      jumpToPage(page);
    } else {
      animatedJumpToPage(page);
    }
  }
}

/// Pure helper deciding whether the reader should auto-switch between
/// single/webtoon and double-page mode on viewport resize (with hysteresis).
ReadingMethod? computeAutoTwoPageMethod({
  required ReadingMethod current,
  required ReadingMethod? savedSingleMethod,
  required double width,
  required double height,
  required bool enabled,
}) {
  if (!enabled || width <= 0 || height <= 0) return null;
  final aspect = width / height;
  if (!current.isTwoPage && width >= 960 && aspect >= 1.22) {
    return current == ReadingMethod.rightToLeft
        ? ReadingMethod.twoPageReversed
        : ReadingMethod.twoPage;
  }
  if (current.isTwoPage && (width < 880 || aspect < 1.05)) {
    return savedSingleMethod ??
        (current == ReadingMethod.twoPageReversed
            ? ReadingMethod.rightToLeft
            : ReadingMethod.leftToRight);
  }
  return null;
}

class ComicReadingPageLogic extends StateController {
  ///控制页面, 用于非从上至下(连续)阅读方式
  late PageController pageController;

  ///用于从上至下(连续)阅读方式, 跳转至指定项目
  var itemScrollController = ItemScrollController();

  ///用于从上至下(连续)阅读方式, 获取当前滚动到的元素的序号
  var itemScrollListener = ItemPositionsListener.create();

  ///用于从上至下(连续)阅读方式, 控制滚动
  var scrollController = ScrollController(keepScrollOffset: true);

  int get _activePhotoViewKey {
    if (readingMethod == ReadingMethod.topToBottomContinuously) return 0;
    if (effectiveIsTwoPage) {
      if (pageController.hasClients && pageController.page != null) {
        return pageController.page!.round();
      }
      return twoPageIndexFor(index);
    }
    return index;
  }

  /// 双页模式下因竖屏视口自动临时切换为单页（不修改用户保存的设置）。
  bool autoSinglePageInPortrait = false;

  /// 记录由窗口拉宽自动切到双页前的单页/条漫模式，变窄时切回原模式。
  ReadingMethod? _autoSwitchReturnMethod;

  /// Whether this reader session currently holds the keep-screen-on lock.
  bool keepScreenOnHeld = false;

  /// Clears transient auto-switch state on manual reading-mode changes.
  void clearAutoSwitchState() {
    autoSinglePageInPortrait = false;
    _autoSwitchReturnMethod = null;
  }

  /// Reads a reader setting honoring per-comic overrides when enabled.
  String readerSetting(int settingIndex) =>
      appdata.getReaderSetting(data.id, data.sourceKey, settingIndex);

  /// 当前实际是否以双页跨页方式渲染。
  bool get effectiveIsTwoPage =>
      readingMethod.isTwoPage && !autoSinglePageInPortrait;

  /// 当前实际生效的渲染阅读模式（竖屏双页自动降级为同方向单页）。
  ReadingMethod get effectiveReadingMethod {
    final method = readingMethod;
    if (method.isTwoPage && autoSinglePageInPortrait) {
      return method == ReadingMethod.twoPageReversed
          ? ReadingMethod.rightToLeft
          : ReadingMethod.leftToRight;
    }
    return method;
  }

  int _loadRequestSeq = 0;
  int? _activeLoadRequestId;
  int? _loadingEpisode;
  int? _resumeAnchor;

  void _invalidatePendingLoad() {
    data.invalidateEpisodeLoad();
    _loadRequestSeq++;
    _activeLoadRequestId = null;
    _loadingEpisode = null;
    errorMessage = null;
  }

  /// 开始一个章节加载请求；若同一章节已有进行中的请求则返回 null（去重）。
  int? beginEpisodeLoad(int ep) {
    if (_disposed) return null;
    if (_activeLoadRequestId != null && _loadingEpisode == ep) {
      return null;
    }
    final requestId = ++_loadRequestSeq;
    _activeLoadRequestId = requestId;
    _loadingEpisode = ep;
    _resumeAnchor = null;
    XboxGamepadService.instance.readerErrorFocus.value = false;
    urls = [];
    errorMessage = null;
    return requestId;
  }

  bool isCurrentEpisodeLoad(int requestId, int ep) {
    return !_disposed &&
        _activeLoadRequestId == requestId &&
        _loadingEpisode == ep &&
        order == ep;
  }

  bool isCurrentEpisodeFrame(int requestId, int ep) {
    return !_disposed && _loadRequestSeq == requestId && order == ep;
  }

  /// 提交当前加载请求的结果；若请求已过期或已销毁则返回 false。
  bool finishEpisodeLoad(
    int requestId,
    int ep,
    Res<List<String>> res, {
    int? resumePage,
    void Function(void Function())? schedulePostFrame,
  }) {
    if (!isCurrentEpisodeLoad(requestId, ep)) {
      return false;
    }
    _activeLoadRequestId = null;
    _loadingEpisode = null;
    final shouldJumpToLast = jumpToLastPageOnChapterLoad;
    jumpToLastPageOnChapterLoad = false;
    if (res.error) {
      errorMessage = res.errorMessage;
    } else {
      errorMessage = null;
      urls = res.data;
      if (resumePage != null && !shouldJumpToLast) {
        applyResumePage(resumePage);
      } else if (urls.isNotEmpty && index > urls.length) {
        applyResumePage(urls.length);
      }
    }
    isLoading = false;
    XboxGamepadService.instance.readerErrorFocus.value =
        urls.isEmpty && isReaderActive;
    update();
    if (shouldJumpToLast && !res.error && urls.isNotEmpty) {
      final schedule = schedulePostFrame ??
          (cb) => WidgetsBinding.instance.addPostFrameCallback((_) => cb());
      schedule(() {
        if (!isCurrentEpisodeFrame(requestId, ep) || urls.isEmpty) {
          return;
        }
        jumpToPage(urls.length);
      });
    }
    return true;
  }

  void applyResumePage(int page) {
    if (urls.isEmpty) return;
    _index = page.clamp(1, urls.length);
    _resumeAnchor = _index;
    haveUsedInitialPage = true;
    if (readingMethod != ReadingMethod.topToBottomContinuously) {
      replacePageController(effectiveIsTwoPage ? twoPageIndexFor(index) : index);
    }
  }

  void reportReadingProgress({required bool immediate}) {
    if (index < 1 || index > urls.length) return;
    // A cover or the second image of a spread has no following page on screen.
    final nextPageVisible = effectiveIsTwoPage &&
        index < urls.length &&
        twoPageIndexFor(index) == twoPageIndexFor(index + 1);
    final anchor = _resumeAnchor;
    final progressPage = anchor != null && nextPageVisible && index + 1 == anchor
        ? anchor : index;
    if (progressPage != anchor) _resumeAnchor = null;
    data.onReadingProgress(order, progressPage, urls.length,
        immediate: immediate, isTwoPage: nextPageVisible);
  }

  int twoPageIndexFor(int imageIndex) {
    return singlePageForFirstScreen
        ? imageIndex ~/ 2 + 1
        : (imageIndex + 1) ~/ 2;
  }

  /// 根据当前视口宽高比（带滞后区间）自动切换单页/条漫与双页，或竖屏临时单页。
  bool updatePortraitAdaptation(double width, double height) {
    if (_disposed || width <= 0 || height <= 0) {
      return false;
    }
    if (appdata.appSettings.readerAutoSwitchTwoPage) {
      final nextMethod = computeAutoTwoPageMethod(
        current: readingMethod,
        savedSingleMethod: _autoSwitchReturnMethod,
        width: width,
        height: height,
        enabled: true,
      );
      if (nextMethod == null || nextMethod == readingMethod) {
        return false;
      }
      if (nextMethod.isTwoPage) {
        final persistedRaw =
            int.tryParse(appdata.getReaderSetting(data.id, data.sourceKey, 9));
        if (sessionReadingMethod == null) {
          _autoSwitchReturnMethod = readingMethod;
        } else if (persistedRaw != null) {
          final persisted = ReadingMethod.values[
              (persistedRaw - 1).clamp(0, ReadingMethod.values.length - 1)];
          _autoSwitchReturnMethod = persisted.isTwoPage ? null : persisted;
        } else {
          _autoSwitchReturnMethod = null;
        }
      } else {
        _autoSwitchReturnMethod = null;
      }
      sessionReadingMethod = null;
      autoSinglePageInPortrait = false;
      appdata.setReaderSetting(
        data.id,
        data.sourceKey,
        9,
        (nextMethod.index + 1).toString(),
      );
      try {
        appdata.updateSettings();
      } catch (e) {
        // Test harnesses may render the reader before initializing App.dataPath.
        if (!e.toString().contains('LateInitializationError')) rethrow;
      }
      final maxIdx = urls.isEmpty ? 1 : urls.length;
      final preservedIndex = index.clamp(1, maxIdx);
      clearPhotoViewControllers();
      if (nextMethod == ReadingMethod.topToBottomContinuously) {
        scrollManager ??= ScrollManager(this);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed && urls.isNotEmpty && itemScrollController.isAttached) {
            itemScrollController.jumpTo(
              index: (preservedIndex - 1).clamp(0, urls.length - 1),
            );
          }
        });
      } else {
        final targetPage =
            nextMethod.isTwoPage ? twoPageIndexFor(preservedIndex) : preservedIndex;
        replacePageController(targetPage);
      }
      update(["ToolBar"]);
      update();
      return true;
    }
    if (!readingMethod.isTwoPage) {
      if (autoSinglePageInPortrait) {
        autoSinglePageInPortrait = false;
      }
      return false;
    }
    final aspect = width / height;
    final bool next;
    if (!autoSinglePageInPortrait && aspect < 0.85) {
      next = true;
    } else if (autoSinglePageInPortrait && aspect > 0.92) {
      next = false;
    } else {
      return false;
    }
    autoSinglePageInPortrait = next;
    final maxIdx = urls.isEmpty ? 1 : urls.length;
    final preservedIndex = index.clamp(1, maxIdx);
    clearPhotoViewControllers();
    final targetPage =
        effectiveIsTwoPage ? twoPageIndexFor(preservedIndex) : preservedIndex;
    replacePageController(targetPage);
    update(["ToolBar"]);
    update();
    return true;
  }

  bool _disposed = false;

  /// 当前会话临时覆盖的阅读模式（如自动检测到长条漫时仅本会话生效，不修改全局 settings[9]）
  ReadingMethod? sessionReadingMethod;

  void activateSessionWebtoonMode() {
    if (_disposed || readingMethod == ReadingMethod.topToBottomContinuously) {
      return;
    }
    final target = index;
    sessionReadingMethod = ReadingMethod.topToBottomContinuously;
    scrollManager ??= ScrollManager(this);
    update(["ToolBar"]);
    update();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && urls.isNotEmpty && itemScrollController.isAttached) {
        itemScrollController.jumpTo(
          index: (target - 1).clamp(0, urls.length - 1),
        );
      }
    });
  }

  /// 获取当前展示页对应的 PhotoViewController（若尚无控制器则返回 null）。
  PhotoViewController? get maybePhotoViewController {
    if (photoViewControllers.isEmpty) return null;
    final key = _activePhotoViewKey;
    return photoViewControllers[key] ??
        photoViewControllers[index] ??
        photoViewControllers[0] ??
        photoViewControllers.values.first;
  }

  /// 获取当前展示页对应的 PhotoViewController（兼容双页模式下跨页索引与单页图片索引分离）。
  PhotoViewController get photoViewController => maybePhotoViewController!;

  var photoViewControllers = <int, PhotoViewController>{};

  final _mountedPhotoViewControllers = <PhotoViewController, int>{};
  final _pendingDisposePhotoViewControllers = <PhotoViewController>{};

  void attachPhotoViewController(PhotoViewController controller) {
    _mountedPhotoViewControllers[controller] =
        (_mountedPhotoViewControllers[controller] ?? 0) + 1;
  }

  void detachPhotoViewController(PhotoViewController controller) {
    final next = (_mountedPhotoViewControllers[controller] ?? 1) - 1;
    if (next > 0) {
      _mountedPhotoViewControllers[controller] = next;
      return;
    }
    _mountedPhotoViewControllers.remove(controller);
    if (_pendingDisposePhotoViewControllers.remove(controller)) {
      controller.dispose();
    }
  }

  void _evictPhotoViewController(PhotoViewController controller) {
    if ((_mountedPhotoViewControllers[controller] ?? 0) > 0) {
      _pendingDisposePhotoViewControllers.add(controller);
      return;
    }
    _pendingDisposePhotoViewControllers.add(controller);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if ((_mountedPhotoViewControllers[controller] ?? 0) == 0 &&
          _pendingDisposePhotoViewControllers.remove(controller)) {
        controller.dispose();
      }
    });
  }

  final imageStates = <State<ComicImage>>{};

  ListenVolumeController? listenVolume;

  ScrollManager? scrollManager;

  String? errorMessage;

  void clearPhotoViewControllers() {
    final removed = photoViewControllers.values.toList();
    photoViewControllers.clear();
    for (final ctrl in removed) {
      _evictPhotoViewController(ctrl);
    }
  }

  void prunePhotoViewControllers(int activeKey, {int radius = 3}) {
    if (readingMethod == ReadingMethod.topToBottomContinuously) return;
    final keysToRemove = <int>[];
    for (final key in photoViewControllers.keys) {
      if ((key - activeKey).abs() > radius) {
        keysToRemove.add(key);
      }
    }
    if (keysToRemove.isEmpty) return;
    for (final key in keysToRemove) {
      final ctrl = photoViewControllers.remove(key);
      if (ctrl != null) {
        _evictPhotoViewController(ctrl);
      }
    }
  }

  bool noScroll = false;

  bool mouseScroll = false;

  bool cursorHidden = false;

  Timer? _cursorTimer;

  void onMouseHover() {
    cancelCursorTimer();
    if (_disposed || !App.isDesktop || !appdata.appSettings.readerHideCursor) {
      return;
    }
    _cursorTimer = Timer(const Duration(seconds: 2), () {
      if (!_disposed && !tools && appdata.appSettings.readerHideCursor) {
        cursorHidden = true;
        update(["Cursor"]);
      }
    });
  }

  void cancelCursorTimer() {
    _cursorTimer?.cancel();
    _cursorTimer = null;
    if (cursorHidden) {
      cursorHidden = false;
      if (!_disposed) update(["Cursor"]);
    }
  }

  double currentScale = 1.0;

  bool get isCtrlPressed => HardwareKeyboard.instance.isControlPressed;

  // Visible, queued and decoded pages share one chapter-local reservation.
  final _requestedPages = <int>{};

  Timer? _aggressiveLoadTimer;

  int _aggressiveCursor = 0;

  bool autoWebtoonNotifiedForChapter = false;

  void startAggressivePreload(
    BuildContext context,
    ImageProvider Function(int index) providerBuilder,
  ) {
    if (!appdata.appSettings.readerAggressivePageLoading || urls.isEmpty) {
      stopAggressivePreload();
      return;
    }
    if (_aggressiveLoadTimer != null || _requestedPages.length >= urls.length) {
      return;
    }
    var busy = false;
    _aggressiveLoadTimer =
        Timer.periodic(const Duration(milliseconds: 500), (timer) async {
      if (_disposed ||
          !context.mounted ||
          !appdata.appSettings.readerAggressivePageLoading ||
          urls.isEmpty) {
        stopAggressivePreload();
        return;
      }
      if (busy ||
          ImageManager.haveTask ||
          scrollController.positions.any((p) => p.isScrollingNotifier.value) ||
          pageController.positions.any((p) => p.isScrollingNotifier.value)) {
        return;
      }
      while (_aggressiveCursor < urls.length &&
          _requestedPages.contains(_aggressiveCursor)) {
        _aggressiveCursor++;
      }
      if (_aggressiveCursor >= urls.length) {
        stopAggressivePreload();
        return;
      }
      final targetIndex = _aggressiveCursor++;
      _requestedPages.add(targetIndex);
      busy = true;
      try {
        await precacheImage(providerBuilder(targetIndex), context);
      } finally {
        busy = false;
      }
    });
  }

  void stopAggressivePreload() {
    _aggressiveLoadTimer?.cancel();
    _aggressiveLoadTimer = null;
    _aggressiveCursor = 0;
  }

  bool _shouldSkipChapter(int ep) {
    return (appdata.appSettings.readerSkipReadChapters && data.isEpRead(ep)) ||
        (appdata.appSettings.readerSkipFilteredChapters &&
            data.isEpFiltered(ep)) ||
        (appdata.appSettings.readerSkipDuplicateChapters &&
            data.isEpDuplicate(ep));
  }

  /// 查找从 [fromOrder] 出发的下一个未被跳过的有效章节序号（1-based）。
  int? findNextEligibleChapter(int fromOrder, {required bool forward}) {
    if (!data.hasEp || data.eps == null) return null;
    final total = data.eps!.length;
    if (forward) {
      for (int candidate = fromOrder + 1; candidate <= total; candidate++) {
        if (!_shouldSkipChapter(candidate)) {
          return candidate;
        }
      }
    } else {
      for (int candidate = fromOrder - 1; candidate >= 1; candidate--) {
        if (!_shouldSkipChapter(candidate)) {
          return candidate;
        }
      }
    }
    return null;
  }

  bool haveUsedInitialPage = false;

  /// 切换到上一章后, 章节加载完成时跳转到该章末尾
  bool jumpToLastPageOnChapterLoad = false;

  bool isOnChapterCommentsPage = false;

  /// 当前是否为连续滚动阅读模式
  bool get isContinuousMode =>
      readingMethod == ReadingMethod.topToBottomContinuously;

  /// 是否已滚动到本章开头(带 2px 容差, 避免浮点严格相等判断失效)
  bool get isAtScrollStart =>
      scrollController.hasClients &&
      scrollController.position.pixels <=
          scrollController.position.minScrollExtent + 2;

  /// 是否已滚动到本章末尾(带 2px 容差)
  bool get isAtScrollEnd =>
      scrollController.hasClients &&
      scrollController.position.pixels >=
          scrollController.position.maxScrollExtent - 2;

  /// 已滚动到章末且存在下一章
  bool get isAtChapterEnd =>
      isContinuousMode &&
      data.hasEp &&
      order < (data.eps?.length ?? 1) &&
      isAtScrollEnd;

  /// 已滚动到章首且存在上一章
  bool get isAtChapterStart =>
      isContinuousMode && data.hasEp && order > 1 && isAtScrollStart;

  /// 双页模式下是否在第一页时显示单页
  bool get singlePageForFirstScreen => appdata.implicitData[1] == '1';

  var focusNode = FocusNode();

  static int _getIndex(int initPage, [String? mode]) {
    final m = mode ?? appdata.settings[9];
    if (m == "5" || m == "6") {
      if (appdata.implicitData[1] == '1') {
        if (initPage <= 1) return 1;
        return initPage % 2 == 0 ? initPage : initPage - 1;
      }
      return initPage % 2 == 1 ? initPage : initPage - 1;
    } else {
      return initPage;
    }
  }

  static int _getPage(int initPage, [String? mode]) {
    final m = mode ?? appdata.settings[9];
    if (m == "5" || m == "6") {
      return appdata.implicitData[1] == '1'
          ? initPage ~/ 2 + 1
          : (initPage + 1) ~/ 2;
    } else {
      return initPage;
    }
  }

  void _attachItemScrollListener() {
    itemScrollListener.itemPositions.addListener(() {
      if (_disposed) return;
      final positions = itemScrollListener.itemPositions.value;
      if (positions.isEmpty) {
        return;
      }
      int minIndex = positions.first.index;
      for (final pos in positions) {
        if (pos.index < minIndex) {
          minIndex = pos.index;
        }
      }
      final newIndex =
          (minIndex + 1).clamp(1, urls.isEmpty ? 1 : urls.length);
      if (newIndex != index) {
        index = newIndex;
      }
    });
  }

  ComicReadingPageLogic(
      this.order, this.data, int initialPage, this.updateHistory) {
    if (initialPage <= 0) {
      initialPage = 1;
    }
    final mode = appdata.getReaderSetting(data.id, data.sourceKey, 9);
    pageController = _createPageController(_getPage(initialPage, mode));
    _index = _getIndex(initialPage, mode);
    order <= 0 ? order = 1 : order;
    _attachItemScrollListener();
  }

  PageController _createPageController(int initialPage) {
    final controller = PageController(initialPage: initialPage);
    controller.addListener(() {
      if (controller == pageController) {
        _syncIndexFromPageController();
      }
    });
    return controller;
  }

  /// 安全替换 [pageController]：在当前帧结束后释放旧控制器，避免泄漏或提前 dispose 报错。
  void replacePageController(int initialPage) {
    final oldController = pageController;
    pageController = _createPageController(initialPage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldController.dispose();
    });
  }

  void _syncIndexFromPageController() {
    if (_disposed ||
        urls.isEmpty ||
        readingMethod == ReadingMethod.topToBottomContinuously ||
        !pageController.hasClients) {
      return;
    }
    final page = pageController.page?.round();
    if (page == null) {
      return;
    }
    int? newIndex;
    if (effectiveIsTwoPage) {
      if (page <= 0) {
        return;
      }
      newIndex = singlePageForFirstScreen
          ? (page * 2 - 2).clamp(1, urls.length)
          : page * 2 - 1;
    } else {
      if (page <= 0 || page > urls.length) {
        return;
      }
      newIndex = page;
    }
    if (newIndex >= 1 && newIndex <= urls.length && newIndex != index) {
      index = newIndex;
    }
  }

  final void Function() updateHistory;

  ReadingData data;

  bool isLoading = true;

  ///旋转方向: null-跟随系统, false-竖向, true-横向
  bool? rotation;

  ///当前的页面, 0和最后一个为空白页, 用于进行章节跳转
  late int _index;

  ///当前的页面, 0和最后一个为空白页, 用于进行章节跳转
  int get index => _index;

  ///当前的页面, 0和最后一个为空白页, 用于进行章节跳转
  set index(int value) {
    if (_index == value) {
      return;
    }
    _index = value;
    for (var element in _indexChangeCallbacks) {
      element(value);
    }
    updateHistory();
    update(["ToolBar", "PageInfo", if (consoleMenuOpen) "ConsoleReader"]);
  }

  final _indexChangeCallbacks = <void Function(int)>[];

  void Function(int)? continuationIndexCallback;

  void addIndexChangeCallback(void Function(int) callback) {
    _indexChangeCallbacks.add(callback);
  }

  void removeIndexChangeCallback(void Function(int) callback) {
    _indexChangeCallbacks.remove(callback);
  }

  ///当前的章节位置, 从1开始
  int order;

  ///工具栏是否打开
  bool tools = false;

  /// 手柄阅读器覆盖菜单状态
  bool consoleMenuOpen = false;
  int consoleMenuTab = 0;
  bool consoleCompareOriginal = false;
  bool _consoleChapterDesc = false;
  int _consoleChapterGroupIndex = -1;
  final List<List<double>> _consoleEnhanceHistory = <List<double>>[];
  final List<List<double>> _consoleEnhanceRedo = <List<double>>[];

  void _safeUpdateSettings() {
    try {
      appdata.updateSettings();
    } catch (e) {
      if (!e.toString().contains('LateInitializationError')) rethrow;
    }
  }

  void _safeWriteData() {
    try {
      appdata.writeData();
    } catch (e) {
      if (!e.toString().contains('LateInitializationError')) rethrow;
    }
  }

  String _safeReaderSetting(int settingIndex, {String fallback = '0'}) {
    if (appdata.settings.length <= settingIndex) return fallback;
    final specific =
        appdata.isComicSpecificSettingsEnabled(data.id, data.sourceKey);
    return appdata.getReaderSetting(
      specific ? data.id : null,
      specific ? data.sourceKey : null,
      settingIndex,
    );
  }

  void _safeSetReaderSetting(int settingIndex, String value) {
    while (appdata.settings.length <= settingIndex) {
      appdata.settings.add('0');
    }
    final specific =
        appdata.isComicSpecificSettingsEnabled(data.id, data.sourceKey);
    appdata.setReaderSetting(
      specific ? data.id : null,
      specific ? data.sourceKey : null,
      settingIndex,
      value,
    );
  }

  void openConsoleMenu({int? tab}) {
    if (_disposed) return;
    consoleMenuOpen = true;
    if (tab != null) consoleMenuTab = tab.clamp(0, 4);
    XboxGamepadService.instance.readerMenuOpen.value = true;
    update(["ConsoleReader", "Cursor"]);
  }

  void closeConsoleMenu() {
    if (_disposed) return;
    consoleMenuOpen = false;
    if (consoleCompareOriginal) {
      consoleCompareOriginal = false;
      EnhancedComicImage.bypass.value = false;
    }
    XboxGamepadService.instance.readerMenuOpen.value = false;
    update(["ConsoleReader", "Cursor"]);
  }

  void toggleConsoleMenu({int? tab}) {
    if (_disposed) return;
    if (consoleMenuOpen) {
      if (tab != null && tab != consoleMenuTab) {
        consoleMenuTab = tab.clamp(0, 4);
        update(["ConsoleReader"]);
      } else {
        closeConsoleMenu();
      }
    } else {
      openConsoleMenu(tab: tab);
    }
  }

  bool stepConsoleMenuTab(int delta) {
    if (_disposed || !consoleMenuOpen || !_isReaderRouteCurrent()) return false;
    consoleMenuTab = (consoleMenuTab + delta) % 5;
    if (consoleMenuTab < 0) consoleMenuTab += 5;
    update(["ConsoleReader"]);
    return true;
  }

  bool handleConsoleBack() {
    if (!_disposed && consoleMenuOpen && _isReaderRouteCurrent()) {
      closeConsoleMenu();
      return true;
    }
    return false;
  }

  void setConsoleCompareOriginal(bool value) {
    if (_disposed || consoleCompareOriginal == value) return;
    consoleCompareOriginal = value;
    EnhancedComicImage.bypass.value = value;
    update(["ConsoleReader"]);
  }

  void toggleConsoleChapterSort() {
    if (_disposed) return;
    _consoleChapterDesc = !_consoleChapterDesc;
    update(["ConsoleReader"]);
  }

  void setConsoleChapterGroup(int groupIndex) {
    if (_disposed) return;
    _consoleChapterGroupIndex = groupIndex;
    update(["ConsoleReader"]);
  }

  List<double> get consoleEnhanceValues {
    final s = ImageEnhanceShader.instance;
    return [s.strength, s.clarity, s.contrast, s.vibrance, s.denoise, s.gamma];
  }

  void _writeConsoleEnhanceValues(List<double> values) {
    for (final ctrl in imageEnhanceControlSpecs) {
      final idx = ctrl.$3;
      final v = idx < values.length ? values[idx] : ctrl.$7;
      ImageEnhanceShader.writeSetting(ctrl.$2, v.toStringAsFixed(2));
    }
  }

  void setConsoleEnhanceEnabled(bool enabled) {
    if (_disposed) return;
    ImageEnhanceShader.writeSetting(
      ImageEnhanceShader.enabledSettingIndex,
      enabled ? '1' : '0',
    );
    if (!enabled && consoleCompareOriginal) {
      consoleCompareOriginal = false;
      EnhancedComicImage.bypass.value = false;
    }
    ImageEnhanceShader.instance.revision.value++;
    _safeUpdateSettings();
    update(["ConsoleReader"]);
  }

  void applyConsoleEnhanceValues(
    List<double> values, {
    bool undo = false,
    bool redo = false,
  }) {
    if (_disposed) return;
    final before = consoleEnhanceValues;
    _writeConsoleEnhanceValues(values);
    final after = consoleEnhanceValues;
    if (_doubleListEquals(before, after)) {
      update(["ConsoleReader"]);
      return;
    }
    if (undo) {
      if (_consoleEnhanceRedo.length >= 20) _consoleEnhanceRedo.removeAt(0);
      _consoleEnhanceRedo.add(before);
    } else if (redo) {
      if (_consoleEnhanceHistory.length >= 20) {
        _consoleEnhanceHistory.removeAt(0);
      }
      _consoleEnhanceHistory.add(before);
    } else {
      if (_consoleEnhanceHistory.length >= 20) {
        _consoleEnhanceHistory.removeAt(0);
      }
      _consoleEnhanceHistory.add(before);
      _consoleEnhanceRedo.clear();
    }
    ImageEnhanceShader.instance.revision.value++;
    _safeUpdateSettings();
    update(["ConsoleReader"]);
  }

  bool _doubleListEquals(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.0001) return false;
    }
    return true;
  }

  void undoConsoleEnhance() {
    if (_consoleEnhanceHistory.isEmpty) return;
    applyConsoleEnhanceValues(_consoleEnhanceHistory.removeLast(), undo: true);
  }

  void redoConsoleEnhance() {
    if (_consoleEnhanceRedo.isEmpty) return;
    applyConsoleEnhanceValues(_consoleEnhanceRedo.removeLast(), redo: true);
  }

  void resetConsoleEnhance() {
    applyConsoleEnhanceValues(imageEnhancePresets['自然']!);
  }

  void applyReadingMode(int newValue) {
    if (_disposed) return;
    final clamped = newValue.clamp(1, ReadingMethod.values.length);
    _safeSetReaderSetting(9, clamped.toString());
    _safeUpdateSettings();
    sessionReadingMethod = null;
    clearAutoSwitchState();
    tools = false;
    showSettings = false;
    final maxIdx = urls.isEmpty ? 1 : urls.length;
    final preservedIndex = index.clamp(1, maxIdx);
    final modeStr = clamped.toString();
    final newIndex = _getIndex(preservedIndex, modeStr).clamp(1, maxIdx);
    _index = newIndex;
    clearPhotoViewControllers();
    if (clamped == 4) {
      scrollManager ??= ScrollManager(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && urls.isNotEmpty && itemScrollController.isAttached) {
          itemScrollController.jumpTo(
            index: (newIndex - 1).clamp(0, urls.length - 1),
          );
        }
      });
    } else {
      final targetPage = _getPage(newIndex, modeStr);
      replacePageController(targetPage);
    }
    update(["ToolBar", "ConsoleReader"]);
    update();
  }

  void toggleTools() {
    if (_disposed) return;
    if (XboxGamepadService.instance.console.value) {
      toggleConsoleMenu();
      return;
    }
    tools = !tools;
    update(["ToolBar", "Cursor"]);
    _setReaderSystemUi(showBars: tools);
  }

  ///是否显示设置窗口
  bool showSettings = false;

  ///所有的图片链接
  var urls = <String>[];

  /// 仅在当前阅读会话中切换原图，便于与译文对照。
  bool get showOriginalPages => data.showOriginalPages;

  void toggleShowOriginalPages() {
    if (_disposed) return;
    if (urls.isNotEmpty) {
      for (int i = 0; i < urls.length; i++) {
        PaintingBinding.instance.imageCache.evict(
          data.createImageProvider(order, i, urls[i]),
        );
      }
    }
    data.showOriginalPages = !data.showOriginalPages;
    stopAggressivePreload();
    _requestedPages.clear();
    update(["ToolBar", "TranslationStatus"]);
    update();
  }

  int _lastTranslationVisualRevision = -1;

  void refreshTranslatedImages() {
    if (_disposed || isLoading) return;
    // Always refresh lightweight status/toolbar widgets; only rebuild the
    // full reader tree when a translated image or engine state actually changed.
    update(["ToolBar", "TranslationStatus", if (consoleMenuOpen) "ConsoleReader"]);
    final rev = ImageTranslationService.instance.visualRevision;
    if (rev != _lastTranslationVisualRevision) {
      _lastTranslationVisualRevision = rev;
      update();
    }
  }

  ({int ep, int pageIndex, String cacheKey})? pendingSavePrompt;
  bool suppressSavePromptForSession = false;
  String? translationTransientNotice;
  Timer? _translationNoticeTimer;
  final Set<String> autoSavedTranslationKeys = <String>{};
  StreamSubscription<({String cacheKey, InpaintMode mode})>? translationDoneSub;
  void Function(int)? translationIndexCallback;

  void showTranslationNotice(
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) {
    if (_disposed) return;
    translationTransientNotice = message;
    _translationNoticeTimer?.cancel();
    _translationNoticeTimer = Timer(duration, () {
      if (_disposed) return;
      translationTransientNotice = null;
      update(["TranslationStatus"]);
    });
    update(["TranslationStatus"]);
  }

  void dismissSavePrompt({bool suppressSession = false}) {
    pendingSavePrompt = null;
    if (suppressSession) {
      suppressSavePromptForSession = true;
    }
    update(["TranslationStatus"]);
  }

  void reload() {
    _invalidatePendingLoad();
    jumpToLastPageOnChapterLoad = false;
    stopAggressivePreload();
    scrollController.resetSmoothScroll();
    autoWebtoonNotifiedForChapter = false;
    index = 1;
    isOnChapterCommentsPage = false;
    replacePageController(1);
    isLoading = true;
    _requestedPages.clear();
    update();
  }

  void change() {
    _invalidatePendingLoad();
    jumpToLastPageOnChapterLoad = false;
    isLoading = !isLoading;
    update();
  }

  ReadingMethod get readingMethod {
    if (sessionReadingMethod != null) {
      return sessionReadingMethod!;
    }
    final raw =
        int.tryParse(appdata.getReaderSetting(data.id, data.sourceKey, 9)) ?? 1;
    return ReadingMethod.values[
        (raw - 1).clamp(0, ReadingMethod.values.length - 1)];
  }

  void jumpToNextPage() {
    if (_disposed || urls.isEmpty) return;
    scrollController.resetSmoothScroll();
    if (isAtChapterEnd) {
      jumpToNextChapter();
      return;
    }
    if (effectiveReadingMethod.index < 3) {
      if (pageController.hasClients) pageController.jumpToPage(index + 1);
    } else if (readingMethod == ReadingMethod.topToBottomContinuously) {
      if (appdata.appSettings.readerWebtoonTapScrollByPage) {
        if (urls.isEmpty) return;
        final target = (index + 1).clamp(1, urls.length);
        if (!appdata.appSettings.readerPageTurnAnimation) {
          jumpToPage(target);
        } else if (itemScrollController.isAttached) {
          itemScrollController.scrollTo(
            index: target - 1,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
          if (index != target) {
            index = target;
          }
        }
      } else if (scrollController.hasClients) {
        scrollController.jumpTo(scrollController.position.pixels + 600);
      }
    } else {
      final p = pageController.hasClients ? pageController.page?.round() : null;
      if (p != null) pageController.jumpToPage(p + 1);
    }
  }

  void jumpToLastPage() {
    if (_disposed || urls.isEmpty) return;
    scrollController.resetSmoothScroll();
    if (isAtChapterStart) {
      jumpToLastChapter(jumpToLast: true);
      return;
    }
    if (effectiveReadingMethod.index < 3) {
      if (pageController.hasClients) pageController.jumpToPage(index - 1);
    } else if (readingMethod == ReadingMethod.topToBottomContinuously) {
      if (appdata.appSettings.readerWebtoonTapScrollByPage) {
        if (urls.isEmpty) return;
        final target = (index - 1).clamp(1, urls.length);
        if (!appdata.appSettings.readerPageTurnAnimation) {
          jumpToPage(target);
        } else if (itemScrollController.isAttached) {
          itemScrollController.scrollTo(
            index: target - 1,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
          if (index != target) {
            index = target;
          }
        }
      } else if (scrollController.hasClients) {
        scrollController.jumpTo(scrollController.position.pixels - 600);
      }
    } else {
      final p = pageController.hasClients ? pageController.page?.round() : null;
      if (p != null) pageController.jumpToPage(p - 1);
    }
  }

  void jumpToPage(int i, [bool updateWidget = false]) {
    if (_disposed || length <= 0) return;
    scrollController.resetSmoothScroll();
    i = i.clamp(1, length);
    if (readingMethod == ReadingMethod.topToBottomContinuously) {
      if (itemScrollController.isAttached) {
        itemScrollController.jumpTo(index: i - 1);
      }
    } else if (!effectiveIsTwoPage) {
      if (pageController.hasClients) {
        pageController.jumpToPage(i);
      }
    } else {
      var page = twoPageIndexFor(i);
      if (pageController.hasClients) {
        pageController.jumpToPage(page);
      }
    }
    if (index != i) {
      index = i;
    }
    if (updateWidget) {
      update(["ToolBar"]);
    }
  }

  void jumpByDeviceType(int page) {
    Future.microtask(() {
      if (_disposed || !pageController.hasClients || urls.isEmpty) {
        return;
      }
      if (mouseScroll || !appdata.appSettings.readerPageTurnAnimation) {
        pageController.jumpToPage(page);
      } else {
        pageController.animatedJumpToPage(page);
      }
    });
  }

  void jumpToNextChapter() {
    scrollController.resetSmoothScroll();
    final eps = data.eps;
    final nextOrder = findNextEligibleChapter(order, forward: true);
    if (!data.hasEp || nextOrder == null) {
      if (urls.isNotEmpty) {
        if (readingMethod != ReadingMethod.topToBottomContinuously) {
          if (effectiveReadingMethod.index < 3) {
            jumpByDeviceType(urls.length);
          } else if (effectiveIsTwoPage) {
            jumpByDeviceType(twoPageIndexFor(urls.length));
          }
        } else {
          jumpToPage(urls.length);
          index = urls.length;
          update(["ToolBar"]);
        }
      }
      if (data.hasEp && eps != null && order < eps.length) {
        showToast(message: "已跳过剩余章节".tl);
      }
      return;
    }
    jumpToChapter(nextOrder);
  }

  void jumpToChapter(int index, {bool jumpToLast = false}) {
    if (_disposed) return;
    reportReadingProgress(immediate: false);
    _invalidatePendingLoad();
    jumpToLastPageOnChapterLoad = jumpToLast;
    // An explicit chapter change supersedes the opening page and its timer.
    haveUsedInitialPage = true;
    runningAutoPageTurning = false;
    _autoTurnToken++;
    if (tools) _setReaderSystemUi(showBars: false);
    scrollController.resetSmoothScroll();
    stopAggressivePreload();
    autoWebtoonNotifiedForChapter = false;
    order = index;
    urls = [];
    isLoading = true;
    tools = false;
    _index = 1;
    _consoleChapterGroupIndex = -1;
    isOnChapterCommentsPage = false;
    replacePageController(1);
    _requestedPages.clear();
    clearPhotoViewControllers();
    update();
  }

  void jumpToLastChapter({bool jumpToLast = false}) {
    scrollController.resetSmoothScroll();
    final prevOrder = findNextEligibleChapter(order, forward: false);
    if (order == 1 || !data.hasEp || prevOrder == null) {
      if (urls.isNotEmpty) {
        if (readingMethod != ReadingMethod.topToBottomContinuously) {
          jumpByDeviceType(1);
        } else {
          jumpToPage(1);
          index = 1;
          update(["ToolBar"]);
        }
      }
      if (data.hasEp && order > 1) {
        showToast(message: "没有更早的可读章节".tl);
      }
      return;
    }

    jumpToChapter(prevOrder, jumpToLast: jumpToLast);
  }

  ///当前章节的长度
  int get length => urls.length;

  /// 是否处于自动翻页状态
  bool runningAutoPageTurning = false;
  int _autoTurnToken = 0;

  /// 自动翻页
  void autoPageTurning() async {
    final token = ++_autoTurnToken;
    if (_disposed || urls.isEmpty || index >= urls.length) {
      runningAutoPageTurning = false;
      if (!_disposed) update();
      return;
    }
    final sec = (int.tryParse(readerSetting(33)) ?? 3).clamp(1, 60);
    for (int i = 0; i < sec * 10; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
      if (_disposed || !runningAutoPageTurning || token != _autoTurnToken) {
        return;
      }
    }
    if (_disposed || !runningAutoPageTurning || token != _autoTurnToken) {
      return;
    }
    jumpToNextPage();
    autoPageTurning();
  }

  static bool isReaderActive = false;

  StreamSubscription<GamepadButtonEvent>? _gamepadBtnSub;
  StreamSubscription<GamepadAnalogEvent>? _gamepadAnalogSub;
  VoidCallback? _consoleModeListener;
  VoidCallback? _fullscreenTransitionListener;
  int _lastZoomAnalogMs = 0;

  bool _isReaderRouteCurrent() {
    final ctx = focusNode.context;
    if (ctx != null && ctx.mounted) {
      final route = ModalRoute.of(ctx);
      if (route != null && !route.isCurrent) {
        return false;
      }
      final scaffold = Scaffold.maybeOf(ctx);
      if (scaffold != null &&
          (scaffold.isDrawerOpen || scaffold.isEndDrawerOpen)) {
        return false;
      }
    }
    return true;
  }

  bool _readerMenuHandler() {
    if (_disposed || !_isReaderRouteCurrent()) return false;
    toggleConsoleMenu();
    return true;
  }

  void attachInputServices() {
    isReaderActive = true;
    final pad = XboxGamepadService.instance;
    pad.enterReader(this);
    if (!pad.readerMenus.contains(_readerMenuHandler)) {
      pad.readerMenus.add(_readerMenuHandler);
    }
    pad.onReaderBack = handleConsoleBack;
    pad.onReaderTabStep = stepConsoleMenuTab;
    if (_consoleModeListener == null) {
      _consoleModeListener = () {
        if (_disposed) return;
        if (!pad.console.value) {
          closeConsoleMenu();
        }
        TapController.reset();
        if (noScroll) {
          noScroll = false;
          update();
        }
      };
      pad.console.addListener(_consoleModeListener!);
    }
    if (_fullscreenTransitionListener == null) {
      _fullscreenTransitionListener = () {
        if (_disposed) return;
        TapController.reset();
        if (noScroll) {
          noScroll = false;
          update();
        }
      };
      pad.fullscreenTransitioning.addListener(_fullscreenTransitionListener!);
    }
    final shouldErrorFocus = !isLoading && urls.isEmpty && isReaderActive;
    final showEntryNotice =
        pad.console.value && !Platform.environment.containsKey('FLUTTER_TEST');
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !isReaderActive) return;
        pad.readerErrorFocus.value = !isLoading && urls.isEmpty && isReaderActive;
        if (pad.console.value &&
            !Platform.environment.containsKey('FLUTTER_TEST')) {
          pad.showNotice(
            'Xbox 阅读菜单 · LB / RB 翻页 · LT / RT 切话 · RS 缩放 · LS 平移 · X 画质 · B 返回',
          );
        }
      });
    } else {
      pad.readerErrorFocus.value = shouldErrorFocus;
      if (showEntryNotice) {
        pad.showNotice(
          'Xbox 阅读菜单 · LB / RB 翻页 · LT / RT 切话 · RS 缩放 · LS 平移 · X 画质 · B 返回',
        );
      }
    }
    _gamepadBtnSub ??= pad.onButtonEvent.listen((event) {
      if (_disposed ||
          !isReaderActive ||
          !InputControlConfig.instance.gamepadEnabled ||
          !_isReaderRouteCurrent()) {
        return;
      }
      final isConsole = pad.console.value;
      if (isConsole && consoleMenuOpen) return;
      final button = event.button;
      final activeCtrl = maybePhotoViewController;
      final initialScale = activeCtrl?.getInitialScale?.call() ?? 1.0;
      final curScale = activeCtrl?.scale ?? initialScale;
      final isZoomed = activeCtrl != null && curScale > initialScale * 1.02;
      if (isZoomed &&
          (button == GamepadButton.lStickLeft ||
              button == GamepadButton.lStickRight ||
              button == GamepadButton.lStickUp ||
              button == GamepadButton.lStickDown)) {
        return;
      }
      final lStickAnalogActive =
          readingMethod == ReadingMethod.topToBottomContinuously &&
              scrollController.hasClients;
      final rStickAnalogActive =
          appdata.appSettings.readerPinchZoom &&
              photoViewControllers.isNotEmpty;
      if (lStickAnalogActive &&
          (button == GamepadButton.lStickUp ||
              button == GamepadButton.lStickDown)) {
        return;
      }
      if (rStickAnalogActive &&
          (button == GamepadButton.rStickUp ||
              button == GamepadButton.rStickDown)) {
        return;
      }
      final action = InputControlConfig.instance.matchGamepadButton(
        button,
        inReader: true,
      );
      if (isConsole) {
        if (action != null) {
          if (event.isRepeat && !action.supportsRepeat) {
            return;
          }
          switch (action) {
            case InputAction.toggleToolbar:
              toggleConsoleMenu(tab: 0);
            case InputAction.openChapters:
              if (data.hasEp) openConsoleMenu(tab: 2);
            case InputAction.exitReader:
              if (consoleMenuOpen) {
                closeConsoleMenu();
              } else {
                App.globalBack();
              }
            default:
              _executeInputAction(action, isShift: false);
          }
          return;
        }
        switch (button) {
          case GamepadButton.rb:
            _executeInputAction(InputAction.nextPage, isShift: false);
          case GamepadButton.lb:
            _executeInputAction(InputAction.prevPage, isShift: false);
          case GamepadButton.a:
            if (isContinuousMode && scrollController.hasClients) {
              scrollController.smoothTo(480);
            } else {
              _executeInputAction(InputAction.nextPage, isShift: false);
            }
          case GamepadButton.lStickRight:
            _executeInputAction(InputAction.nextPage, isShift: false);
          case GamepadButton.lStickLeft:
            _executeInputAction(InputAction.prevPage, isShift: false);
          case GamepadButton.x:
            if (!event.isRepeat) openConsoleMenu(tab: 1);
          default:
            break;
        }
        return;
      }
      if (action != null) {
        if (event.isRepeat && !action.supportsRepeat) {
          return;
        }
        _executeInputAction(action, isShift: false);
      }
    });
    _gamepadAnalogSub ??= pad.onAnalog.listen((event) {
      if (_disposed ||
          !isReaderActive ||
          !InputControlConfig.instance.gamepadEnabled ||
          !_isReaderRouteCurrent()) {
        return;
      }
      if (pad.console.value && consoleMenuOpen) return;
      final controller = maybePhotoViewController;
      final initial = controller?.getInitialScale?.call() ?? 1.0;
      final curScale = controller?.scale ?? initial;
      final isZoomed = controller != null && curScale > initial * 1.02;
      if (isZoomed && (event.leftX.abs() > 0.05 || event.leftY.abs() > 0.05)) {
        final speed = 18.0 * InputControlConfig.instance.stickScrollSpeed;
        final dx = -event.leftX * speed;
        final dy = event.leftY * speed;
        final ctx = App.globalContext;
        final focusCtx = focusNode.context;
        final viewport = (ctx != null && ctx.mounted)
            ? MediaQuery.sizeOf(ctx)
            : (focusCtx != null && focusCtx.mounted
                ? MediaQuery.sizeOf(focusCtx)
                : const Size(1280, 720));
        final ratio = initial > 0 ? curScale / initial : curScale;
        final maxDx = ((viewport.width * (ratio - 1.0)) / 2)
            .clamp(0.0, double.infinity);
        final maxDy = ((viewport.height * (ratio - 1.0)) / 2)
            .clamp(0.0, double.infinity);
        final pos = controller.position;
        final nextPos = Offset(
          (pos.dx + dx).clamp(-maxDx, maxDx),
          (pos.dy + dy).clamp(-maxDy, maxDy),
        );
        controller.updateMultiple(position: nextPos);
      } else if (event.leftY.abs() > 0.01 &&
          readingMethod == ReadingMethod.topToBottomContinuously &&
          scrollController.hasClients) {
        final speed = InputControlConfig.instance.stickScrollSpeed;
        scrollController.smoothTo(-event.leftY * 26.0 * speed);
      }
      if (event.rightY.abs() > 0.25 && appdata.appSettings.readerPinchZoom) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastZoomAnalogMs >= 70) {
          _lastZoomAnalogMs = now;
          _zoomReaderBy(event.rightY > 0 ? 1.08 : 0.925);
        }
      }
    });
  }

  void _zoomReaderBy(double factor) {
    final controller = maybePhotoViewController;
    if (controller == null || !appdata.appSettings.readerPinchZoom) {
      return;
    }
    final initial = controller.getInitialScale?.call() ?? 1.0;
    final current = controller.scale ?? initial;
    final minScale = appdata.appSettings.readerDisableZoomOut
        ? initial
        : initial * 0.5;
    final isContinuous =
        readingMethod == ReadingMethod.topToBottomContinuously;
    final maxScale = isContinuous ? 2.5 : initial * 4.0;
    final prevScale = currentScale;
    final next = (current * factor).clamp(minScale, maxScale);
    if (next <= initial * 1.02) {
      controller.updateMultiple(scale: next, position: Offset.zero);
    } else {
      controller.updateMultiple(scale: next);
    }
    currentScale = next;
    if (isContinuous &&
        ((prevScale <= 1.05 && next > 1.05) ||
            (prevScale > 1.05 && next <= 1.05))) {
      update();
    }
  }

  void _resetReaderZoom() {
    final controller = maybePhotoViewController;
    if (controller == null) return;
    controller.reset();
    currentScale = controller.getInitialScale?.call() ?? 1.0;
  }

  bool _executeInputAction(InputAction action, {required bool isShift}) {
    final reverse = readingMethod == ReadingMethod.rightToLeft ||
        readingMethod == ReadingMethod.twoPageReversed;
    switch (action) {
      case InputAction.nextPage:
        if (isShift) {
          reverse ? jumpToNextPage() : jumpToLastPage();
        } else {
          reverse ? jumpToLastPage() : jumpToNextPage();
        }
        return true;
      case InputAction.prevPage:
        reverse ? jumpToNextPage() : jumpToLastPage();
        return true;
      case InputAction.scrollDown:
        if (readingMethod == ReadingMethod.topToBottomContinuously) {
          if (scrollController.hasClients) {
            scrollController.smoothTo(180);
          }
        } else {
          reverse ? jumpToLastPage() : jumpToNextPage();
        }
        return true;
      case InputAction.scrollUp:
        if (readingMethod == ReadingMethod.topToBottomContinuously) {
          if (scrollController.hasClients) {
            scrollController.smoothTo(-180);
          }
        } else {
          reverse ? jumpToNextPage() : jumpToLastPage();
        }
        return true;
      case InputAction.nextChapter:
        jumpToNextChapter();
        return true;
      case InputAction.prevChapter:
        jumpToLastChapter();
        return true;
      case InputAction.toggleToolbar:
        toggleTools();
        return true;
      case InputAction.toggleFullscreen:
        fullscreen();
        return true;
      case InputAction.zoomIn:
        _zoomReaderBy(1.2);
        return true;
      case InputAction.zoomOut:
        _zoomReaderBy(1 / 1.2);
        return true;
      case InputAction.resetZoom:
        _resetReaderZoom();
        return true;
      case InputAction.openChapters:
        if (data.hasEp) {
          openEpsView();
        }
        return true;
      case InputAction.exitReader:
        if (consoleMenuOpen) {
          closeConsoleMenu();
          return true;
        }
        if (showSettings) {
          showSettings = false;
          update();
        } else if (App.isDesktop && isFullScreen) {
          fullscreen();
        } else {
          App.globalBack();
        }
        return true;
      case InputAction.quickSwitcher:
      case InputAction.refreshCurrent:
      case InputAction.navigateBack:
      case InputAction.nextTab:
      case InputAction.prevTab:
        return false;
    }
  }

  void disposeResources() {
    if (_disposed) return;
    _disposed = true;
    _invalidatePendingLoad();
    if (_autoSwitchReturnMethod != null) {
      final restored = _autoSwitchReturnMethod!;
      _autoSwitchReturnMethod = null;
      final specific = appdata.isComicSpecificSettingsEnabled(
        data.id,
        data.sourceKey,
      );
      appdata.setReaderSetting(
        specific ? data.id : null,
        specific ? data.sourceKey : null,
        9,
        (restored.index + 1).toString(),
      );
      try {
        appdata.updateSettings();
      } catch (e) {
        if (!e.toString().contains('LateInitializationError')) rethrow;
      }
    }
    data.dispose();
    jumpToLastPageOnChapterLoad = false;
    isReaderActive = false;
    final pad = XboxGamepadService.instance;
    pad.readerMenus.remove(_readerMenuHandler);
    if (_consoleModeListener != null) {
      pad.console.removeListener(_consoleModeListener!);
      _consoleModeListener = null;
    }
    if (_fullscreenTransitionListener != null) {
      pad.fullscreenTransitioning.removeListener(_fullscreenTransitionListener!);
      _fullscreenTransitionListener = null;
    }
    if (pad.onReaderBack == handleConsoleBack) pad.onReaderBack = null;
    if (pad.onReaderTabStep == stepConsoleMenuTab) pad.onReaderTabStep = null;
    final resetBypass = consoleCompareOriginal;
    if (consoleCompareOriginal) {
      consoleCompareOriginal = false;
    }
    if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle) {
      scheduleMicrotask(() {
        pad.readerMenuOpen.value = false;
        pad.readerErrorFocus.value = false;
        if (resetBypass) EnhancedComicImage.bypass.value = false;
      });
    } else {
      pad.readerMenuOpen.value = false;
      pad.readerErrorFocus.value = false;
      if (resetBypass) EnhancedComicImage.bypass.value = false;
    }
    pad.leaveReader(this);
    _gamepadBtnSub?.cancel();
    _gamepadBtnSub = null;
    _gamepadAnalogSub?.cancel();
    _gamepadAnalogSub = null;
    _translationNoticeTimer?.cancel();
    _translationNoticeTimer = null;
    translationDoneSub?.cancel();
    translationDoneSub = null;
    runningAutoPageTurning = false;
    _autoTurnToken++;
    cancelCursorTimer();
    stopAggressivePreload();
    clearPhotoViewControllers();
    pageController.dispose();
    scrollController.dispose();
    focusNode.dispose();
  }

  void refresh_() {
    _invalidatePendingLoad();
    jumpToLastPageOnChapterLoad = false;
    stopAggressivePreload();
    autoWebtoonNotifiedForChapter = false;
    final oldPageController = pageController;
    final oldScrollController = scrollController;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldPageController.dispose();
      oldScrollController.dispose();
    });
    pageController = _createPageController(1);
    itemScrollController = ItemScrollController();
    itemScrollListener = ItemPositionsListener.create();
    _attachItemScrollListener();
    scrollController = ScrollController(keepScrollOffset: true);
    clearPhotoViewControllers();
    noScroll = false;
    currentScale = 1.0;
    _index = 1;
    _consoleChapterGroupIndex = -1;
    isOnChapterCommentsPage = false;
    _resumeAnchor = null;
    pendingSavePrompt = null;
    suppressSavePromptForSession = false;
    // Sources may return immutable or shared lists.
    urls = [];
    isLoading = true;
    tools = false;
    showSettings = false;
    _requestedPages.clear();
    update();
  }

  bool isFullScreen = false;
  bool _togglingFullscreen = false;
  bool _pendingExitFullscreen = false;
  Rect? _preFullscreenRect;
  bool _wasMaximized = false;

  void fullscreen() async {
    if (App.isWindows && XboxGamepadService.instance.console.value) return;
    if (_togglingFullscreen) {
      if (!isFullScreen) return;
      _pendingExitFullscreen = true;
      return;
    }
    _togglingFullscreen = true;
    try {
      if (App.isDesktop) {
        if (isFullScreen) {
          await windowManager.setFullScreen(false);
          isFullScreen = false;
          if (_wasMaximized) {
            await windowManager.maximize();
          } else if (_preFullscreenRect != null) {
            await windowManager.setBounds(_preFullscreenRect!);
          }
        } else {
          final wasMaximized = await windowManager.isMaximized();
          Rect? preRect;
          if (!wasMaximized) {
            preRect = await windowManager.getBounds();
          }
          await windowManager.setFullScreen(true);
          _wasMaximized = wasMaximized;
          _preFullscreenRect = preRect;
          isFullScreen = true;
        }
      } else {
        const channel = MethodChannel("pica_comic/full_screen");
        final target = !isFullScreen;
        await channel.invokeMethod("set", target);
        isFullScreen = target;
      }
      try {
        final ctx = App.globalContext;
        if (ctx != null && ctx.mounted) {
          WindowFrame.of(ctx).setWindowFrame(!isFullScreen);
        }
      } catch (_) {}
      if (!_disposed) {
        focusNode.requestFocus();
      }
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Fullscreen", "$e\n$s");
    } finally {
      _togglingFullscreen = false;
      if (_pendingExitFullscreen && isFullScreen) {
        _pendingExitFullscreen = false;
        fullscreen();
      } else {
        _pendingExitFullscreen = false;
      }
    }
  }

  void handleKeyboard(KeyEvent event) {
    if (_disposed || !_isReaderRouteCurrent()) return;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    final primaryFocus = FocusManager.instance.primaryFocus;
    final focusCtx = primaryFocus?.context;
    final isEditableFocused = focusCtx != null &&
        (focusCtx.widget is EditableText ||
            focusCtx.findAncestorStateOfType<EditableTextState>() != null);
    if (isEditableFocused) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        primaryFocus?.unfocus();
      }
      return;
    }
    if (isOnChapterCommentsPage) return;
    final config = InputControlConfig.instance;
    if (!config.keyboardEnabled) return;
    final isShift = HardwareKeyboard.instance.isShiftPressed;

    if (event.logicalKey == LogicalKeyboardKey.home) {
      jumpToPage(1);
      return;
    }
    if (event.logicalKey == LogicalKeyboardKey.end) {
      if (urls.isNotEmpty) jumpToPage(urls.length);
      return;
    }
    if (event.logicalKey == LogicalKeyboardKey.space &&
        readingMethod == ReadingMethod.topToBottomContinuously) {
      if (scrollController.hasClients) {
        scrollController.smoothTo(isShift ? -420 : 420);
      }
      return;
    }
    final action = config.matchKeyEvent(event, inReader: true);
    if (action != null) {
      if (event is KeyRepeatEvent && !action.supportsRepeat) return;
      _executeInputAction(action, isShift: isShift);
    }
  }

  late final void Function() openEpsView;

  int? lastSecondaryTapPageIndex;
  Future<void> Function(int pageIndex)? translatePageCallback;
  void Function()? saveCurrentImageCallback;
  void Function()? saveTranslatedCallback;
  void Function()? exportTranslatedCallback;
  bool exportingTranslations = false;

  void Function()? shareCurrentImageCallback;
}
