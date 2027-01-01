part of 'comic_reading_page.dart';

const _kMaxTapOffset = 100.0;

/// Returns the 0-based `(leftPageIndex, rightPageIndex)` displayed in a
/// double-page spread matching `buildType56()` in `image_view.dart`.
(int?, int?) resolveDoublePageSpread({
  required int currentIndex,
  required int totalPages,
  required bool singlePageForFirstScreen,
  required bool reversed,
}) {
  if (totalPages <= 0) return (null, null);
  final pageIdx = (currentIndex - 1).clamp(0, totalPages - 1);
  final int firstImage;
  if (singlePageForFirstScreen) {
    firstImage = pageIdx == 0 ? -1 : (pageIdx.isOdd ? pageIdx : pageIdx - 1);
  } else {
    firstImage = pageIdx.isEven ? pageIdx : pageIdx - 1;
  }
  int? inBounds(int i) => (i >= 0 && i < totalPages) ? i : null;
  final rawLeft = reversed ? firstImage + 1 : firstImage;
  final rawRight = reversed ? firstImage : firstImage + 1;
  return (inBounds(rawLeft), inBounds(rawRight));
}

/// Control scroll when readingMethod is [ReadingMethod.topToBottomContinuously]
/// and the image has been enlarge
class ScrollManager {
  ComicReadingPageLogic logic;

  ScrollManager(this.logic);

  Offset? tapLocation;

  int? startTime;

  Offset? moveOffset;

  int get fingers => TapController.fingers;

  void tapDown(PointerDownEvent details) {
    moveOffset = Offset.zero;
    startTime = DateTime.now().millisecondsSinceEpoch;
    var logic = StateController.find<ComicReadingPageLogic>();
    var temp = logic.noScroll;
    logic.noScroll = fingers >= 2;
    if (temp != logic.noScroll) {
      logic.update();
    }
  }

  void tapUp(PointerUpEvent details) {
    var logic = StateController.find<ComicReadingPageLogic>();
    var temp = logic.noScroll;
    logic.noScroll = fingers >= 2;
    if (temp != logic.noScroll) {
      logic.update();
    }
    tapLocation = null;

    if (moveOffset != null && moveOffset != Offset.zero && startTime != null) {
      if (moveOffset!.dx * moveOffset!.dx + moveOffset!.dy * moveOffset!.dy >
          400) {
        final dt = (DateTime.now().millisecondsSinceEpoch - startTime!)
            .clamp(1, 1000000)
            .toDouble();
        final offset = moveOffset! / dt * 100;
        final controller = logic.maybePhotoViewController;
        controller?.animatePosition?.call(
            controller.position, controller.position + offset);
      }
    }
    moveOffset = null;
    startTime = null;
  }

  /// handle pointer move event
  void addOffset(Offset value) {
    final controller = logic.maybePhotoViewController;
    if (controller == null) return;
    final initial = controller.getInitialScale?.call() ?? 1.0;
    if (((controller.scale ?? initial) - initial).abs() <= 0.02) {
      // 未放大时列表自身负责滚动, 到达章节边界后继续拖动则按阈值/冷却切章。
      final atEnd = value.dy < 0 && logic.isAtChapterEnd;
      final atStart = value.dy > 0 && logic.isAtChapterStart;
      if ((atEnd || atStart) && !logic.tools) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (ScrollExtension.overscrollAccum * value.dy < 0) {
          ScrollExtension.overscrollAccum = 0.0;
        }
        ScrollExtension.overscrollAccum += value.dy;
        if (ScrollExtension.overscrollAccum.abs() >= 180.0 &&
            nowMs - ScrollExtension.lastChapterSwitchMs >= 600) {
          ScrollExtension.overscrollAccum = 0.0;
          ScrollExtension.lastChapterSwitchMs = nowMs;
          if (atEnd) {
            logic.jumpToNextChapter();
          } else {
            logic.jumpToLastChapter(jumpToLast: true);
          }
        }
      } else {
        ScrollExtension.overscrollAccum = 0.0;
      }
      return;
    }
    if (moveOffset != null) {
      moveOffset = moveOffset! + value;
    }
    if (logic.scrollController.hasClients &&
        !logic.isAtScrollEnd &&
        !logic.isAtScrollStart) {
      value = Offset(value.dx, 0);
    }
    controller.updateMultiple(position: controller.position + value);
    return;
  }
}

class _TapDownPointer {
  int id;
  Offset offset;

  double getDistance() {
    return offset.dx * offset.dx + offset.dy * offset.dy;
  }

  _TapDownPointer(this.id) : offset = const Offset(0, 0);
}

class TapController {
  static Offset? _tapOffset;

  static DateTime lastScrollTime = DateTime(2023);

  static bool ignoreNextTap = false;

  static bool longTimePressScale = false;

  static _TapDownPointer? _tapDownPointer;

  static void Function(PointerUpEvent event)? onTapUpReplacement;

  static final Set<int> _activePointers = <int>{};

  static int get fingers => _activePointers.length;

  static void reset() {
    _activePointers.clear();
    _tapOffset = null;
    _tapDownPointer = null;
    _doubleClickRecognizer = null;
    ignoreNextTap = false;
    longTimePressScale = false;
    onTapUpReplacement = null;
  }

  static void onTapCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (_tapDownPointer?.id == event.pointer) {
      _tapDownPointer = null;
      _tapOffset = null;
    }
  }

  static void onTapDown(PointerDownEvent event) {
    if ((event.buttons & kSecondaryMouseButton) != 0) {
      return;
    }
    _activePointers.add(event.pointer);
    if (ignoreNextTap) {
      ignoreNextTap = false;
      return;
    }
    var logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null || logic._disposed) return;

    if (logic.readerSetting(55) == "1") {
      _tapDownPointer = _TapDownPointer(event.pointer);
      Future.delayed(const Duration(milliseconds: 300), () {
        if (event.pointer == _tapDownPointer?.id &&
            !logic._disposed &&
            identical(
                StateController.findOrNull<ComicReadingPageLogic>(), logic)) {
          onTapUpReplacement = _handleLongPressEnd;
          _handleLongPressStart(event.position);
        }
      });
    } else if (appdata.appSettings.readerLongTapMenu) {
      _tapDownPointer = _TapDownPointer(event.pointer);
      Future.delayed(const Duration(milliseconds: 500), () {
        if (event.pointer == _tapDownPointer?.id &&
            !logic._disposed &&
            logic._isReaderRouteCurrent() &&
            identical(
                StateController.findOrNull<ComicReadingPageLogic>(), logic)) {
          _tapDownPointer = null;
          _tapOffset = null;
          handleSecondaryTapAt(event.position);
        }
      });
    }

    if (logic.readingMethod == ReadingMethod.topToBottomContinuously) {
      logic.scrollManager?.tapDown(event);
    }

    final globalCtx = App.globalContext;
    if (logic.tools &&
        globalCtx != null &&
        (event.position.dy < MediaQuery.paddingOf(globalCtx).top + 50 ||
            MediaQuery.sizeOf(globalCtx).height - event.position.dy <
                105 + MediaQuery.paddingOf(globalCtx).bottom)) {
      return;
    }

    if (!logic.scrollController.hasClients) {
      _tapOffset = event.position;
    } else if (logic.scrollController.hasClients &&
        (DateTime.now() - lastScrollTime).inMilliseconds > 50) {
      _tapOffset = event.position;
    }
  }

  static void Function(PointerUpEvent detail)? _doubleClickRecognizer;

  static void handleSecondaryTapAt(Offset position) {
    if (!appdata.appSettings.readerLongTapMenu) return;
    final ctx = App.globalContext;
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (ctx == null ||
        !ctx.mounted ||
        logic == null ||
        logic._disposed ||
        !logic._isReaderRouteCurrent()) {
      return;
    }
    showReaderMenu(ctx, logic, position);
  }

  static void showReaderMenu(
      BuildContext ctx, ComicReadingPageLogic logic, Offset position) {
    if (!ctx.mounted || logic._disposed || !logic._isReaderRouteCurrent()) {
      return;
    }
    final overlay =
        Overlay.maybeOf(ctx)?.context.findRenderObject() as RenderBox?;
    final overlaySize = overlay?.size ?? MediaQuery.sizeOf(ctx);
    final hasPages = !logic.isLoading && logic.urls.isNotEmpty;
    final tappedIndex = logic.lastSecondaryTapPageIndex;
    logic.lastSecondaryTapPageIndex = null;
    int primaryPageIndex = 0;
    int? secondaryPageIndex;
    if (hasPages) {
      if (logic.effectiveIsTwoPage) {
        final (leftIdx, rightIdx) = resolveDoublePageSpread(
          currentIndex: logic.index,
          totalPages: logic.urls.length,
          singlePageForFirstScreen: logic.singlePageForFirstScreen,
          reversed: logic.readingMethod == ReadingMethod.twoPageReversed,
        );
        final clickedLeft = position.dx < overlaySize.width / 2;
        final fallbackPrimary = clickedLeft
            ? (leftIdx ??
                rightIdx ??
                (logic.index - 1).clamp(0, logic.urls.length - 1))
            : (rightIdx ??
                leftIdx ??
                (logic.index - 1).clamp(0, logic.urls.length - 1));
        if (tappedIndex != null &&
            (tappedIndex == leftIdx || tappedIndex == rightIdx)) {
          primaryPageIndex = tappedIndex;
        } else {
          primaryPageIndex = fallbackPrimary;
        }
        final other = primaryPageIndex == leftIdx ? rightIdx : leftIdx;
        if (other != null && other != primaryPageIndex) {
          secondaryPageIndex = other;
        }
      } else {
        primaryPageIndex =
            (tappedIndex ?? (logic.index - 1)).clamp(0, logic.urls.length - 1);
      }
    }
    final primaryPageNumber = primaryPageIndex + 1;
    final targetEid = logic.data.hasEp
        ? logic.data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    final mode = TranslationConfig.of(logic.data.id, logic.data.sourceKey).mode;
    final primaryCacheKey = hasPages
        ? ImageTranslationService.cacheKeyFor(
            logic.data.sourceKey,
            logic.data.id,
            targetEid,
            primaryPageNumber,
          )
        : '';
    final primaryTranslated = hasPages &&
        ImageTranslationService.instance.isTranslated(primaryCacheKey, mode);
    final secondaryPageNumber =
        secondaryPageIndex == null ? null : secondaryPageIndex + 1;
    final secondaryTranslated = hasPages &&
        secondaryPageNumber != null &&
        ImageTranslationService.instance.isTranslated(
          ImageTranslationService.cacheKeyFor(
            logic.data.sourceKey,
            logic.data.id,
            targetEid,
            secondaryPageNumber,
          ),
          mode,
        );
    PopupMenuItem<void> menuItem({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return PopupMenuItem<void>(
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 10),
            Text(label),
          ],
        ),
      );
    }

    showMenu<void>(
      context: ctx,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        (overlaySize.width - position.dx).clamp(0.0, overlaySize.width),
        (overlaySize.height - position.dy)
            .clamp(0.0, overlaySize.height),
      ),
      items: [
        if (logic.data.hasEp)
          menuItem(
            icon: Icons.library_books_outlined,
            label: "章节".tl,
            onTap: logic.openEpsView,
          ),
        menuItem(
          icon: appdata.appSettings.readerCropBorders
              ? Icons.crop
              : Icons.crop_free,
          label: appdata.appSettings.readerCropBorders
              ? "关闭裁剪边缘".tl
              : "裁剪边缘".tl,
          onTap: () {
            appdata.appSettings.readerCropBorders =
                !appdata.appSettings.readerCropBorders;
            appdata.updateSettings();
            logic.update();
          },
        ),
        if (hasPages && logic.saveCurrentImageCallback != null)
          menuItem(
            icon: Icons.download_outlined,
            label: "保存图片".tl,
            onTap: logic.saveCurrentImageCallback!,
          ),
        if (hasPages && logic.translatePageCallback != null)
          menuItem(
            icon: Icons.g_translate_rounded,
            label: primaryTranslated
                ? '重新翻译本页（第 $primaryPageNumber 页）'
                : '翻译本页（第 $primaryPageNumber 页）',
            onTap: () => unawaited(
              logic.translatePageCallback!(primaryPageIndex),
            ),
          ),
        if (hasPages &&
            logic.translatePageCallback != null &&
            secondaryPageIndex != null &&
            secondaryPageNumber != null)
          menuItem(
            icon: Icons.g_translate_outlined,
            label: secondaryTranslated
                ? '重新翻译另一页（第 $secondaryPageNumber 页）'
                : '翻译另一页（第 $secondaryPageNumber 页）',
            onTap: () => unawaited(
              logic.translatePageCallback!(secondaryPageIndex!),
            ),
          ),
        menuItem(
          icon: Icons.monitor_heart_outlined,
          label: '翻译处理窗口',
          onTap: () => showTranslationActivityWindow(ctx),
        ),
        if (hasPages && logic.saveTranslatedCallback != null)
          menuItem(
            icon: Icons.translate,
            label: '保存译图',
            onTap: logic.saveTranslatedCallback!,
          ),
        if (hasPages && logic.exportTranslatedCallback != null)
          menuItem(
            icon: Icons.collections_outlined,
            label: '保存当前章节已翻译图片',
            onTap: logic.exportTranslatedCallback!,
          ),
        if (hasPages && logic.shareCurrentImageCallback != null)
          menuItem(
            icon: Icons.share_outlined,
            label: "分享".tl,
            onTap: logic.shareCurrentImageCallback!,
          ),
        menuItem(
          icon: Icons.settings_outlined,
          label: "设置".tl,
          onTap: () => showSettings(ctx),
        ),
        if (App.isDesktop)
          menuItem(
            icon: logic.isFullScreen
                ? Icons.fullscreen_exit
                : Icons.fullscreen,
            label: logic.isFullScreen ? "退出全屏".tl : "全屏".tl,
            onTap: logic.fullscreen,
          ),
        menuItem(
          icon: Icons.exit_to_app,
          label: "退出".tl,
          onTap: () => App.globalBack(),
        ),
      ],
    );
  }

  static void onTapUp(PointerUpEvent detail) async {
    _activePointers.remove(detail.pointer);
    if (onTapUpReplacement != null) {
      onTapUpReplacement!(detail);
      onTapUpReplacement = null;
      return;
    }

    var logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null) return;

    _tapDownPointer = null;

    if (logic.readingMethod == ReadingMethod.topToBottomContinuously) {
      logic.scrollManager?.tapUp(detail);
    }

    if (_tapOffset != null) {
      var distance = (detail.position - _tapOffset!).distanceSquared;
      if (distance > _kMaxTapOffset || distance < -_kMaxTapOffset) {
        return;
      }
      _tapOffset = null;
    } else {
      return;
    }

    if (logic.readerSetting(49) == "1") {
      if (_doubleClickRecognizer == null) {
        bool flag = false;
        void recognizer(PointerUpEvent another) {
          var d = detail.position - another.position;
          if (d.dx.abs() < 30 && d.dy.abs() < 30) {
            flag = true;
          }
        }
        _doubleClickRecognizer = recognizer;
        await Future.delayed(const Duration(milliseconds: 200));
        if (identical(_doubleClickRecognizer, recognizer)) {
          _doubleClickRecognizer = null;
        }
        if (flag &&
            !logic._disposed &&
            identical(StateController.findOrNull<ComicReadingPageLogic>(), logic)) {
          _handleDoubleClick(detail.position);
          return;
        }
      } else {
        _doubleClickRecognizer!.call(detail);
        return;
      }
    }

    final globalCtx = App.globalContext;
    if (globalCtx != null &&
        globalCtx.mounted &&
        !logic._disposed &&
        identical(StateController.findOrNull<ComicReadingPageLogic>(), logic)) {
      _handleClick(detail, logic, globalCtx);
    }
  }

  static void onPointerMove(PointerMoveEvent event) {
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null) return;
    if (event.pointer == _tapDownPointer?.id) {
      _tapDownPointer!.offset += event.delta;
      if (_tapDownPointer!.getDistance() > 1) {
        _tapDownPointer = null;
      }
    }
    if (logic.readingMethod == ReadingMethod.topToBottomContinuously &&
        logic.scrollManager != null &&
        logic.scrollManager!.fingers != 2) {
      logic.scrollManager!.addOffset(event.delta);
    }
  }

  static void _handleClick(PointerUpEvent detail, ComicReadingPageLogic logic,
      BuildContext context) {
    if (logic.isOnChapterCommentsPage) {
      logic.toggleTools();
      return;
    }
    bool flag = false;
    bool flag2 = false;
    final range = (int.tryParse(logic.readerSetting(40)) ?? 30) / 100;
    final viewportSize = MediaQuery.sizeOf(context);
    if (logic.readerSetting(0) == "1" && !logic.tools) {
      void updatePageWithSetting(bool next) {
        if (logic.readerSetting(70) == "1") {
          next = !next;
        }
        next ? logic.jumpToNextPage() : logic.jumpToLastPage();
      }

      switch (logic.readingMethod) {
        case ReadingMethod.leftToRight:
        case ReadingMethod.twoPage:
          detail.position.dx > viewportSize.width * (1 - range)
              ? updatePageWithSetting(true)
              : flag = true;
          detail.position.dx < viewportSize.width * range
              ? updatePageWithSetting(false)
              : flag2 = true;
          break;
        case ReadingMethod.rightToLeft:
        case ReadingMethod.twoPageReversed:
          detail.position.dx > viewportSize.width * (1 - range)
              ? updatePageWithSetting(false)
              : flag = true;
          detail.position.dx < viewportSize.width * range
              ? updatePageWithSetting(true)
              : flag2 = true;
          break;
        case ReadingMethod.topToBottom:
          detail.position.dy > viewportSize.height * (1 - range)
              ? updatePageWithSetting(true)
              : flag = true;
          detail.position.dy < viewportSize.height * range
              ? updatePageWithSetting(false)
              : flag2 = true;
          break;
        case ReadingMethod.topToBottomContinuously:
          detail.position.dy > viewportSize.height * (1 - range)
              ? logic.jumpToNextPage()
              : flag = true;
          detail.position.dy < viewportSize.height * range
              ? logic.jumpToLastPage()
              : flag2 = true;
          break;
      }
    } else {
      flag = flag2 = true;
    }
    if (flag && flag2) {
      logic.toggleTools();
    }
  }

  static void _handleDoubleClick(Offset position) async {
    if (!appdata.appSettings.readerPinchZoom) return;
    var logic = StateController.find<ComicReadingPageLogic>();
    var controller = logic.maybePhotoViewController;
    if (controller == null) return;
    final initial = controller.getInitialScale?.call();
    if (controller.scale == null || initial == null) {
      return;
    }
    if (!logic.readingMethod.useComicImage) {
      controller.onDoubleClick?.call();
      return;
    }
    double target;
    if ((controller.scale! - initial).abs() > 0.02) {
      target = initial;
    } else {
      target = initial * 1.75;
    }
    final ctx = App.globalContext;
    if (ctx == null || !ctx.mounted) return;
    var size = MediaQuery.sizeOf(ctx);
    controller.animateScale?.call(target,
        Offset(size.width / 2 - position.dx, size.height / 2 - position.dy));
  }

  static void _handleLongPressStart(Offset position) {
    if (!appdata.appSettings.readerPinchZoom) return;
    var logic = StateController.find<ComicReadingPageLogic>();
    var controller = logic.maybePhotoViewController;
    if (controller == null) return;
    final initial = controller.getInitialScale?.call();
    if (controller.scale == null || initial == null) {
      return;
    }
    if ((controller.scale! - initial).abs() > 0.02) {
      return;
    }
    final target = initial * (logic.effectiveIsTwoPage ? 2.0 : 1.75);
    final ctx = App.globalContext;
    if (ctx == null || !ctx.mounted) return;
    var size = MediaQuery.sizeOf(ctx);
    controller.animateScale?.call(target,
        Offset(size.width / 2 - position.dx, size.height / 2 - position.dy));
    controller.updateState?.call(null);
  }

  static void _handleLongPressEnd(PointerUpEvent event) {
    var logic = StateController.find<ComicReadingPageLogic>();
    var controller = logic.maybePhotoViewController;
    if (controller == null) return;
    final initial = controller.getInitialScale?.call();
    if (controller.scale == null || initial == null) {
      return;
    }
    if ((controller.scale! - initial).abs() <= 0.02) {
      return;
    }
    controller.animateScale?.call(initial);
    controller.updateState?.call(null);
  }
}
