library pica_reader;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_selector/file_selector.dart' show getDirectoryPath;
import 'package:battery_plus/battery_plus.dart';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/components/custom_slider.dart';
import 'package:pica_comic/components/scrollable_list/src/item_positions_listener.dart';
import 'package:pica_comic/components/scrollable_list/src/scrollable_positioned_list.dart';
import 'package:window_manager/window_manager.dart';
import 'package:pica_comic/components/window_frame.dart';
import 'package:pica_comic/foundation/image_loader/base_image_provider.dart';
import 'package:pica_comic/foundation/image_loader/file_image_loader.dart';
import 'package:pica_comic/foundation/image_loader/stream_image_provider.dart';
import 'package:pica_comic/foundation/image_loader/cached_image.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/eh_network/eh_models.dart' as eh;
import 'package:pica_comic/network/eh_network/get_gallery_id.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/network/htmanga_network/htmanga_main_network.dart';
import 'package:pica_comic/network/jm_network/jm_models.dart' as jm;
import 'package:pica_comic/network/jm_network/jm_image.dart';
import 'package:pica_comic/network/nhentai_network/nhentai_main_network.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/comic_page.dart';
import 'package:pica_comic/pages/follow_updates_page.dart';
import 'package:pica_comic/pages/settings/settings_page.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/gamepad_focus.dart';
import 'package:pica_comic/suwayomi/suwayomi_input_config.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'dart:math' as math;
import 'package:pica_comic/utils/keep_screen_on.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/pages/reader/shader_image.dart';
import 'package:pica_comic/pages/settings/image_enhance_controls.dart';
import 'package:pica_comic/foundation/image_translation/mcp_translation.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';
import 'package:pica_comic/foundation/image_translation/translation_activity.dart';
import 'package:pica_comic/foundation/image_translation/translation_config.dart';
import 'package:pica_comic/foundation/image_translation/translation_models.dart';
import 'package:pica_comic/foundation/image_translation/translation_service.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';
import 'package:pica_comic/pages/reader/translation_activity_window.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/utils/save_image.dart';
import 'package:pica_comic/utils/time.dart';
import 'package:pica_comic/network/jm_network/jm_network.dart';
import '../../foundation/app.dart';
import '../../foundation/platform_utils.dart';
import '../../network/hitomi_network/hitomi_models.dart';
import '../../utils/key_down_event.dart';
import '../../utils/ohos_continuation.dart';
import '../../utils/ohos_battery.dart';
import '../../utils/ohos_decor.dart';
import '../../utils/ohos_device_info.dart';
import 'package:pica_comic/network/picacg_network/methods.dart' as picacg;
import 'package:pica_comic/utils/translations.dart';

import 'package:pica_comic/network/cloudflare.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

part 'eps_view.dart';

part 'chapter_comments.dart';

part 'image_view.dart';

part 'image.dart';

part 'touch_control.dart';

part 'reading_logic.dart';

part 'tool_bar.dart';

part 'reading_type.dart';

part 'reading_settings.dart';

part 'reading_data.dart';

part 'translated_image_provider.dart';

part 'continuation.dart';

part 'console_reader.dart';

void _setReaderSystemUi({required bool showBars}) {
  final alwaysShowStatusBar =
      appdata.settings.length > 95 && appdata.settings[95] == "1";
  final mode = showBars || alwaysShowStatusBar
      ? SystemUiMode.edgeToEdge
      : (PlatformUtils.isOhos
          ? SystemUiMode.immersiveSticky
          : SystemUiMode.immersive);
  SystemChrome.setEnabledSystemUIMode(mode);
}

void _restoreAppOrientations() {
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
  } else {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }
}

///阅读器
class ComicReadingPage extends StatelessWidget {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  final ReadingData readingData;

  late final History history = _findOrCreateHistory(readingData);

  final int initialPage;

  final int initialEp;

  ReadingType get type => readingData.type;

  ComicReadingPage(this.readingData, this.initialPage, this.initialEp,
      {super.key}) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.picacg(
      String target, this.initialEp, List<String> eps, String title,
      {super.key,
      this.initialPage = 1,
      String historySubTitle = '',
      String historyCover = ''})
      : readingData = PicacgReadingData(
          title,
          target,
          eps,
          historySubTitle: historySubTitle,
          historyCover: historyCover,
        ) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.ehentai(eh.Gallery gallery,
      {super.key, this.initialPage = 1})
      : initialEp = 1,
        readingData = EhReadingData(gallery) {
    StateController.put(ComicReadingPageLogic(
        1,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.jmComic(jm.JmComicInfo comic, this.initialEp,
      {super.key, this.initialPage = 1})
      : readingData = JmReadingData(
          comic.name,
          comic.id,
          comic.series.values.toList(),
          comic.epNames,
        ) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.hitomi(HitomiComic comic, String link,
      {super.key, this.initialPage = 1})
      : initialEp = 1,
        readingData = HitomiReadingData(
          comic.title,
          comic.target,
          comic.files,
          link,
          historySubTitle: comic.subTitle,
          historyCover: comic.cover,
        ) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.htmanga(String target, String title,
      {super.key,
      this.initialPage = 1,
      String historySubTitle = '',
      String historyCover = ''})
      : initialEp = 1,
        readingData = HtReadingData(
          title,
          target,
          historySubTitle: historySubTitle,
          historyCover: historyCover,
        ) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  ComicReadingPage.nhentai(String target, String title,
      {super.key,
      this.initialPage = 1,
      String historySubTitle = '',
      String historyCover = ''})
      : initialEp = 1,
        readingData = NhentaiReadingData(
          title,
          target,
          historySubTitle: historySubTitle,
          historyCover: historyCover,
        ) {
    StateController.put(ComicReadingPageLogic(
        initialEp,
        readingData,
        initialPage,
        () => _updateHistory(
            StateController.find<ComicReadingPageLogic>(), false)));
  }

  _updateHistory(ComicReadingPageLogic? logic, bool updateMePage) {
    if (!readingData.recordHistory ||
        logic == null ||
        logic.urls.isEmpty ||
        logic.isOnChapterCommentsPage) {
      return;
    }
    final safeIndex = logic.index.clamp(1, logic.length);
    if (readingData.hasEp) {
      if (logic.order == 1 && safeIndex == 1) {
        history.ep = 0;
        history.page = 0;
      } else {
        if (logic.order == readingData.eps?.length &&
            safeIndex == logic.length) {
          history.ep = logic.order;
          history.page = logic.length;
        } else {
          history.ep = logic.order;
          history.page = safeIndex;
        }
      }
    } else {
      if (safeIndex == logic.length) {
        history.ep = 0;
        history.page = logic.length;
      } else if (safeIndex == 1) {
        history.ep = 0;
        history.page = 0;
      } else {
        history.ep = 1;
        history.page = safeIndex;
      }
    }
    history.maxPage = logic.length;
    HistoryManager().saveReadHistory(history, updateMePage);
    logic.reportReadingProgress(immediate: updateMePage);
  }

  History _findOrCreateHistory(ReadingData readingData) {
    final target = readingData.historyTarget;
    if (!readingData.recordHistory) {
      return History(
        readingData.historyType,
        DateTime.now(),
        readingData.title,
        readingData.historySubTitle,
        readingData.historyCover,
        0,
        0,
        target,
      );
    }
    final historyManager = HistoryManager();
    final history = historyManager.findSync(target);
    if (history != null) {
      return history;
    }
    final newHistory = History(
      readingData.historyType,
      DateTime.now(),
      readingData.title,
      readingData.historySubTitle,
      readingData.historyCover,
      0,
      0,
      target,
    );
    unawaited(historyManager.addHistory(newHistory));
    return newHistory;
  }

  bool get useDarkBackground => appdata.appSettings.useDarkBackground;

  Color _resolveBackgroundColor(BuildContext context) {
    switch (appdata.appSettings.readerBackgroundMode) {
      case 1:
        return Colors.black;
      case 2:
        return Colors.white;
      case 3:
        return const Color(0xFF1E1E1E);
      case 4:
        return const Color(0xFFF4ECD8);
      default:
        return useDarkBackground
            ? Colors.black
            : Theme.of(context).colorScheme.surface;
    }
  }

  bool _isBackgroundDark(BuildContext context) {
    return _resolveBackgroundColor(context).computeLuminance() < 0.4;
  }

  ColorFilter? _resolveColorFilter() {
    switch (appdata.appSettings.readerColorFilter) {
      case 1: // 灰度
        return const ColorFilter.matrix(<double>[
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 2: // 护眼暖色
        return const ColorFilter.matrix(<double>[
          1.0, 0, 0, 0, 8,
          0, 0.94, 0, 0, 2,
          0, 0, 0.78, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 3: // 怀旧
        return const ColorFilter.matrix(<double>[
          0.393, 0.769, 0.189, 0, 0,
          0.349, 0.686, 0.168, 0, 0,
          0.272, 0.534, 0.131, 0, 0,
          0, 0, 0, 1, 0,
        ]);
      case 4: // 反色
        return const ColorFilter.matrix(<double>[
          -1, 0, 0, 0, 255,
          0, -1, 0, 0, 255,
          0, 0, -1, 0, 255,
          0, 0, 0, 1, 0,
        ]);
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StateBuilder<ComicReadingPageLogic>(initState: (logic) {
      TapController.reset();
      _setReaderSystemUi(showBars: false);
      if (supportsKeepScreenOn && logic.readerSetting(14) == "1") {
        setKeepScreenOn();
        logic.keepScreenOnHeld = true;
      }
      final orientationSetting = logic.readerSetting(76);
      if (orientationSetting == "1") {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight
        ]);
      } else if (orientationSetting == "2") {
        SystemChrome.setPreferredOrientations(
            [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
      } else if (App.isMobile) {
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      }
      //进入阅读器时清除内存中的缓存, 并且增大限制
      BaseImageProvider.clearCache();
      BaseImageProvider.setCacheSizeLimit(100 * 1024 * 1024);
      ImageTranslationService.instance
          .addListener(logic.refreshTranslatedImages);
      TranslationModels.availability.addListener(logic.refreshTranslatedImages);
      logic.translationDoneSub = ImageTranslationService
          .instance.onPageTranslated
          .listen((event) => _handlePageTranslated(logic, event));
      logic.translationIndexCallback ??= (_) {
        if (!logic._disposed &&
            ImageTranslationService.isEnabledForComic(
                readingData.id, readingData.sourceKey)) {
          logic.update(["TranslationStatus"]);
        }
      };
      logic.addIndexChangeCallback(logic.translationIndexCallback!);
      logic.openEpsView = openEpsDrawer;
      logic.saveCurrentImageCallback = saveCurrentImage;
      logic.saveTranslatedCallback = () => saveCurrentImage(translatedOnly: true);
      logic.exportTranslatedCallback = exportTranslatedChapter;
      logic.translatePageCallback = translateSpecificPage;
      logic.shareCurrentImageCallback = share;
      logic.continuationIndexCallback ??= (_) {
        if (readingData.recordHistory) {
          unawaited(syncReaderContinuationState(readingData, logic));
        }
      };
      logic.addIndexChangeCallback(logic.continuationIndexCallback!);
      logic.attachInputServices();
      if (readingData.recordHistory) {
        unawaited(syncReaderContinuationState(readingData, logic));
      }
      OhosDecorBridge.holdDecorDark(this);
      if (App.isDesktop && appdata.appSettings.readerAutoFullscreen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!logic._disposed && !logic.isFullScreen) {
            logic.fullscreen();
          }
        });
      }
      if (useDarkBackground) {}
    }, dispose: (logic) {
      ImageTranslationService.instance
          .removeListener(logic.refreshTranslatedImages);
      TranslationModels.availability.removeListener(logic.refreshTranslatedImages);
      logic.translationDoneSub?.cancel();
      logic.translationDoneSub = null;
      if (logic.translationIndexCallback != null) {
        logic.removeIndexChangeCallback(logic.translationIndexCallback!);
        logic.translationIndexCallback = null;
      }
      ImageTranslationService.instance.clearQueue();
      //清除缓存并减小最大缓存
      BaseImageProvider.clearCache();
      BaseImageProvider.setCacheSizeLimit(50 * 1024 * 1024);
      logic.clearPhotoViewControllers();
      TapController.reset();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      _restoreAppOrientations();
      if (logic.listenVolume != null) {
        logic.listenVolume!.stop();
      }
      if (logic.continuationIndexCallback != null) {
        logic.removeIndexChangeCallback(logic.continuationIndexCallback!);
        logic.continuationIndexCallback = null;
      }
      unawaited(clearReaderContinuationState());
      if (supportsKeepScreenOn && logic.keepScreenOnHeld) {
        cancelKeepScreenOn();
        logic.keepScreenOnHeld = false;
      }
      logic.runningAutoPageTurning = false;
      logic.cancelCursorTimer();
      logic.stopAggressivePreload();
      ComicImage.clear();
      if (identical(
          StateController.findOrNull<ComicReadingPageLogic>(), logic)) {
        StateController.remove<ComicReadingPageLogic>();
      }
      // 更新本地收藏
      if (readingData.recordHistory) {
        LocalFavoritesManager()
            .onReadEnd(readingData.favoriteId, readingData.favoriteType);
        LocalFavoritesManager()
            .markAsRead(readingData.favoriteId, readingData.favoriteType);
        updateFollowUpdatesUI();
      }
      // Save progress first. disposeResources owns the data source.
      _updateHistory(logic, true);
      // 退出全屏
      if (logic.isFullScreen) {
        logic.fullscreen();
      }
      logic.disposeResources();
      if (!DownloadManager().isDownloading) {
        ImageManager.clearTasks();
      }
      // 更新漫画详情页面
      Future.microtask(() {
        if (readingData.recordHistory && BaseComicPage.tagsStack.isNotEmpty) {
          BaseComicPage.tagsStack.last.updateHistory(history);
        }
      });
      OhosDecorBridge.releaseDecorDark(this);
      if (useDarkBackground) {}
    }, builder: (logic) {
      final resolvedBg = _resolveBackgroundColor(context);
      final isDarkBg = _isBackgroundDark(context);
      final colorFilter = _resolveColorFilter();
      final dimAlpha = (() {
        final manual = appdata.appSettings.readerDimLevel / 100.0;
        final night = MediaQuery.of(context).platformBrightness ==
                    Brightness.dark &&
                appdata.appSettings.reduceBrightnessInDarkMode
            ? 0.2
            : 0.0;
        return manual > night ? manual : night;
      })();

      Widget reader = Scaffold(
        backgroundColor: resolvedBg,
        endDrawerEnableOpenDragGesture: false,
        key: _scaffoldKey,
        endDrawer: Drawer(
          child: buildEpsView(),
        ),
        body: StateBuilder<ComicReadingPageLogic>(builder: (logic) {
          if (logic.isLoading) {
            loadInfo(logic);
            return buildLoadingView(logic, context);
          } else if (logic.urls.isNotEmpty) {
            if (logic.readingMethod == ReadingMethod.topToBottomContinuously &&
                !logic.haveUsedInitialPage &&
                initialPage != 0) {
              logic.haveUsedInitialPage = true;
              final requestId = logic._loadRequestSeq;
              final ep = logic.order;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (logic.isCurrentEpisodeFrame(requestId, ep)) {
                  logic.jumpToPage(initialPage);
                }
              });
            }
            //监听音量键
            if (logic.readerSetting(7) == "1") {
              if (logic.listenVolume == null) {
                logic.listenVolume = ListenVolumeController(
                    () => logic.jumpToLastPage(), () => logic.jumpToNextPage());
                logic.listenVolume!.listenVolumeChange();
              }
            } else if (logic.listenVolume != null) {
              logic.listenVolume!.stop();
              logic.listenVolume = null;
            }

            if (logic.readingMethod == ReadingMethod.topToBottomContinuously) {
              logic.scrollManager ??= ScrollManager(logic);
            }

            var body = GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapUp: (details) =>
                  TapController.handleSecondaryTapAt(details.globalPosition),
              child: Listener(
                onPointerMove: TapController.onPointerMove,
                onPointerUp: TapController.onTapUp,
                onPointerDown: TapController.onTapDown,
                behavior: HitTestBehavior.translucent,
                onPointerCancel: TapController.onTapCancel,
                child: ValueListenableBuilder<bool>(
                  valueListenable: XboxGamepadService.instance.console,
                  builder: (context, consoleMode, _) {
                    return Stack(
                      children: [
                        colorFilter == null
                            ? buildComicView(
                                logic,
                                context,
                                readingData.id,
                              )
                            : ColorFiltered(
                                colorFilter: colorFilter,
                                child: buildComicView(
                                  logic,
                                  context,
                                  readingData.id,
                                ),
                              ),
                        if (dimAlpha > 0)
                          Positioned(
                            top: 0,
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: IgnorePointer(
                              child: ColoredBox(
                                color: Colors.black.withValues(alpha: dimAlpha),
                              ),
                            ),
                          ),
                        if (consoleMode) ...[
                          if (appdata.appSettings.showPageInfoInReader &&
                              !logic.isOnChapterCommentsPage)
                            buildConsoleReaderPill(logic, context),
                          if (!logic.isOnChapterCommentsPage)
                            buildTranslationStatusOverlay(logic, context),
                          if (!logic.isOnChapterCommentsPage)
                            buildConsoleReaderOverlay(logic, context),
                        ] else ...[
                          if (appdata.appSettings.showPageInfoInReader &&
                              !logic.isOnChapterCommentsPage)
                            buildPageInfoText(logic, context),
                          if (appdata
                                  .appSettings.enableClockAndBatteryInfoInReader &&
                              !logic.isOnChapterCommentsPage)
                            buildStatusInfo(logic, context),
                          if (!logic.isOnChapterCommentsPage)
                            buildBottomToolBar(
                                logic, context, readingData.hasEp),
                          if (!logic.isOnChapterCommentsPage)
                            ...buildButtons(logic, context),
                          if (!logic.isOnChapterCommentsPage)
                            buildTopToolBar(logic, context),
                          if (!logic.isOnChapterCommentsPage)
                            buildTranslationStatusOverlay(logic, context),
                        ],
                      ],
                    );
                  },
                ),
              ),
            );

            Widget wrapped = KeyboardListener(
              focusNode: logic.focusNode,
              autofocus: true,
              onKeyEvent: logic.handleKeyboard,
              child: body,
            );
            if (App.isDesktop) {
              final content = wrapped;
              wrapped = StateBuilder<ComicReadingPageLogic>(
                id: "Cursor",
                builder: (logic) => MouseRegion(
                  cursor: logic.cursorHidden &&
                          !logic.tools &&
                          appdata.appSettings.readerHideCursor
                      ? SystemMouseCursors.none
                      : SystemMouseCursors.basic,
                  onHover: (_) => logic.onMouseHover(),
                  child: content,
                ),
              );
            }
            return wrapped;
          } else {
            return buildErrorView(logic, context);
          }
        }),
      );
      if (PlatformUtils.isOhos) {
        reader = MediaQuery.removeViewPadding(
          context: context,
          removeTop: true,
          removeLeft: true,
          removeRight: true,
          removeBottom: true,
          child: reader,
        );
      }
      return DefaultTextStyle.merge(
        style: TextStyle(
          color: isDarkBg ? Colors.white : Colors.black87,
          fontSize: 16,
        ),
        child: reader,
      );
    });
  }

  Widget buildLoadingView(ComicReadingPageLogic logic, BuildContext context) {
    void openMenu(Offset position) {
      if (appdata.appSettings.readerLongTapMenu) {
        TapController.showReaderMenu(context, logic, position);
      } else {
        logic.toggleTools();
      }
    }

    // The gesture surface is behind the controls: taps on the menu must not
    // also dismiss it or trigger a page turn while there are no pages.
    return KeyboardListener(
      focusNode: logic.focusNode,
      autofocus: true,
      onKeyEvent: logic.handleKeyboard,
      child: ValueListenableBuilder<bool>(
        valueListenable: XboxGamepadService.instance.console,
        builder: (context, consoleMode, _) => Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: logic.toggleTools,
                onSecondaryTapUp: (event) => openMenu(event.globalPosition),
                onLongPressStart: (event) => openMenu(event.globalPosition),
                child: const Center(child: CircularProgressIndicator()),
              ),
            ),
            if (consoleMode)
              buildConsoleReaderOverlay(logic, context)
            else ...[
              buildBottomToolBar(logic, context, readingData.hasEp),
              buildTopToolBar(logic, context),
            ],
          ],
        ),
      ),
    );
  }

  Widget buildErrorView(ComicReadingPageLogic logic, BuildContext context) {
    final iconColor = _isBackgroundDark(context) ? Colors.white : Colors.black87;
    void openSwitchChapter() {
      if (!readingData.hasEp) {
        showToast(message: "没有其它章节".tl);
        return;
      }
      if (XboxGamepadService.instance.console.value) {
        logic.openConsoleMenu(tab: 2);
        return;
      }
      if (MediaQuery.sizeOf(context).width > 600) {
        showSideBar(
          context,
          buildEpsView(),
          title: null,
          addTopPadding: true,
          width: 400,
        );
      } else {
        showModalBottomSheet(
          context: context,
          useSafeArea: false,
          builder: (context) {
            return buildEpsView();
          },
        );
      }
    }

    return ValueListenableBuilder<bool>(
      valueListenable: XboxGamepadService.instance.console,
      builder: (context, consoleMode, _) {
        final cfe = CloudflareException.fromString(logic.errorMessage ?? "");
        Widget actionButton({
          required String label,
          required VoidCallback onTap,
          bool preferred = false,
        }) {
          if (consoleMode) {
            return PadTile(
              preferred: preferred,
              onTap: onTap,
              child: Container(
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
          }
          return FilledButton(onPressed: onTap, child: Text(label));
        }

        return IconTheme(
          data: IconThemeData(color: iconColor),
          child: SafeArea(
            child: Stack(
              children: [
                Positioned(
                  left: 8,
                  top: 12,
                  child: consoleMode
                      ? PadTile(
                          onTap: () => App.globalBack(),
                          child: Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.arrow_back),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () => App.globalBack(),
                        ),
                ),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          size: 60,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          logic.errorMessage ?? "未知错误".tl,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: Row(
                            children: [
                              Expanded(
                                child: cfe != null
                                    ? actionButton(
                                        label: "验证".tl,
                                        preferred: true,
                                        onTap: () => passCloudflare(
                                          cfe,
                                          () => logic.change(),
                                        ),
                                      )
                                    : actionButton(
                                        label: "重试".tl,
                                        preferred: true,
                                        onTap: () => logic.change(),
                                      ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: actionButton(
                                  label: "切换章节".tl,
                                  onTap: openSwitchChapter,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (consoleMode) buildConsoleReaderOverlay(logic, context),
              ],
            ),
          ),
        );
      },
    );
  }

  void loadInfo(ComicReadingPageLogic logic) async {
    final ep = logic.order;
    final requestId = logic.beginEpisodeLoad(ep);
    if (requestId == null) return;
    readingData.chooseRemotePage = (local, remote, device) async {
      final context = _scaffoldKey.currentContext;
      if (context == null || !logic.isCurrentEpisodeLoad(requestId, ep)) {
        return null;
      }
      return showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('选择阅读进度'),
          content: Text('本地读到第 $local 页，$device 读到第 $remote 页。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('保留本地第 $local 页'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('使用远端第 $remote 页'),
            ),
          ],
        ),
      );
    };
    Res<List<String>> res;
    int? resume;
    try {
      res = await readingData.loadEp(ep);
      if (!logic.isCurrentEpisodeLoad(requestId, ep)) return;
      if (res.success) resume = readingData.resumePage(ep);
    } catch (error) {
      // The source can throw instead of returning Res.error. Release the
      // active request so retry can start, but never overwrite a newer chapter.
      res = Res.error(error.toString());
    }
    final applied = logic.finishEpisodeLoad(requestId, ep, res, resumePage: resume);
    if (applied && logic.urls.isNotEmpty && readingData.recordHistory) {
      history.readEpisode.add(ep);
    }
  }

  Widget buildEpsView() {
    return EpsView(readingData);
  }

  void openEpsDrawer() {
    var context = App.globalContext!;
    showSideBar(
      context,
      buildEpsView(),
      title: null,
      width: 400,
      addTopPadding: true,
    );
  }

  /// Used when [ComicReadingPageLogic.readingMethod] is [ReadingMethod.topToBottomContinuously].
  ///
  /// Select a image form screen, to share or download
  Future<int?> selectImage() async {
    var logic = StateController.find<ComicReadingPageLogic>();
    var items = logic.itemScrollListener.itemPositions.value
        .where((item) => item.index < logic.urls.length)
        .toList();
    if (items.isEmpty) {
      return null;
    }
    if (items.length == 1) {
      return items[0].index;
    }
    int? res;
    await showDialog(
        context: App.globalContext!,
        builder: (context) {
          return SimpleDialog(
            title: Text("选择屏幕上的图片".tl),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 400,
                ),
                child: Column(
                  children: [
                    for (var item in items)
                      ListTile(
                        title: Text((item.index + 1).toString()),
                        onTap: () {
                          res = item.index;
                          App.globalBack();
                        },
                        trailing: const Icon(Icons.arrow_right),
                      )
                  ],
                ),
              )
            ],
          );
        });
    return res;
  }

  String getImageKey(int index) {
    var logic = StateController.find<ComicReadingPageLogic>();
    if (type == ComicType.ehentai) {
      return "${readingData.id}${index + 1}";
    }
    return type == ReadingType.hitomi
        ? (readingData as HitomiReadingData).images[index].hash
        : logic.urls[index];
  }

  Future<File> _getFileFromStream(Stream<DownloadProgress> stream) async {
    await for (var event in stream) {
      if (event.finished) {
        return event.getFile();
      }
    }
    throw "failed";
  }

  void share() async {
    var logic = StateController.find<ComicReadingPageLogic>();
    final ep = logic.order;
    int? index = logic.index - 1;
    if (logic.readingMethod == ReadingMethod.topToBottomContinuously) {
      index = await selectImage();
    }
    if (!_readerMounted || index == null || ep != logic.order ||
        index < 0 || index >= logic.urls.length) {
      return;
    }
    try {
      final file = await _getFileFromStream(
          readingData.loadImage(ep, index, logic.urls[index]));
      if (_readerMounted && ep == logic.order) shareImage(file);
    } catch (error) {
      if (_readerMounted) showToast(message: '分享失败：$error');
    }
  }

  bool get _readerMounted => _scaffoldKey.currentState?.mounted == true;

  Future<void> saveCurrentImage({bool translatedOnly = false}) async {
    if (!_readerMounted) return;
    try {
      final logic = StateController.find<ComicReadingPageLogic>();
      final ep = logic.order;
      final index = logic.isContinuousMode ? await selectImage() : logic.index - 1;
      if (!_readerMounted || index == null || ep != logic.order ||
          index < 0 || index >= logic.urls.length) {
        return;
      }
      final url = logic.urls[index];
      final name = _pageName(ep, index);
      if (translatedOnly || !logic.showOriginalPages) {
        final bytes = await _translationReader(ep)(index, url);
        if (!_readerMounted) return;
        if (bytes != null) {
          await saveImageBytes(bytes, '${name}_translated.png',
              subfolderName: readingData.title, confirmation: '已保存翻译后的图片');
          return;
        }
        if (translatedOnly) {
          showToast(message: '当前页暂无译图');
          return;
        }
      }
      final bytes = await _originalBytes(ep, index, url);
      if (_readerMounted) {
        await saveImageBytes(bytes, name,
            subfolderName: readingData.title, confirmation: '已保存原图');
      }
    } catch (e) {
      if (_readerMounted) showToast(message: '保存失败：$e');
    }
  }

  String _pageName(int ep, int index) =>
      'ch${ep.toString().padLeft(4, '0')}_p${(index + 1).toString().padLeft(4, '0')}';

  Future<Uint8List> _originalBytes(int ep, int index, String url) async {
    final done = await readingData.loadImage(ep, index, url)
        .timeout(const Duration(minutes: 2)).firstWhere((e) => e.finished);
    return done.data ?? await done.getFile().readAsBytes();
  }

  // Snapshot chapter and language pair before opening the folder picker.
  Future<Uint8List?> Function(int, String) _translationReader(int ep) {
    final data = readingData;
    final eid = data.hasEp ? data.eps?.keys.elementAtOrNull(ep - 1) ?? '0' : '0';
    final config = TranslationConfig.of(data.id, data.sourceKey);
    final chapter = ImageTranslationService.chapterIdentity(
      cid: data.id,
      sourceKey: data.sourceKey,
      eid: eid,
      config: config,
      comicTitle: data.title,
      comicCover: data.historyCover,
      chapterTitle: data.hasEp
          ? data.eps?.values.elementAtOrNull(ep - 1) ?? data.title
          : data.title,
    );
    return (index, url) => ImageTranslationService.instance.renderStoredPage(
      ImageTranslationService.pageKeyInScope(chapter.scopePrefix, index + 1),
      () => _originalBytes(ep, index, url),
      config.mode,
      chapter: chapter,
      forExport: true,
      legacyCacheKey: '${chapter.scopePrefix}${data.buildImageKey(ep, index, url)}',
    );
  }

  void _handlePageTranslated(
    ComicReadingPageLogic logic,
    ({String cacheKey, InpaintMode mode}) event,
  ) {
    if (logic._disposed ||
        !_readerMounted ||
        logic.isLoading ||
        logic.showOriginalPages ||
        !ImageTranslationService.isEnabledForComic(
            readingData.id, readingData.sourceKey)) {
      return;
    }
    final data = readingData;
    final eid = data.hasEp
        ? data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    final prefix =
        ImageTranslationService.chapterScopePrefix(data.sourceKey, data.id, eid);
    if (!event.cacheKey.startsWith(prefix)) return;
    final tail = event.cacheKey.substring(prefix.length);
    final match = RegExp(r'^p(\d+)@$').firstMatch(tail);
    if (match == null) return;
    final pageNum = int.tryParse(match.group(1)!);
    if (pageNum == null || pageNum < 1 || pageNum > logic.urls.length) return;

    final action = TranslationConfig.afterSaveAction;
    if (action == 'auto') {
      final rk = ImageTranslationService.renderedKey(event.cacheKey, event.mode);
      if (logic.autoSavedTranslationKeys.add(rk)) {
        unawaited(saveTranslatedPage(logic.order, pageNum - 1, auto: true));
      }
    } else if (action == 'ask' && !logic.suppressSavePromptForSession) {
      logic.pendingSavePrompt = (
        ep: logic.order,
        pageIndex: pageNum - 1,
        cacheKey: event.cacheKey,
      );
      logic.update(["TranslationStatus"]);
    }
  }

  Future<void> saveTranslatedPage(
    int ep,
    int pageIndex, {
    bool auto = false,
  }) async {
    if (!_readerMounted) return;
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null ||
        logic._disposed ||
        ep != logic.order ||
        pageIndex < 0 ||
        pageIndex >= logic.urls.length) {
      return;
    }
    try {
      final url = logic.urls[pageIndex];
      final name = _pageName(ep, pageIndex);
      final bytes = await _translationReader(ep)(pageIndex, url);
      if (!_readerMounted) return;
      if (bytes == null) {
        if (!auto) showToast(message: '当前页暂无译图');
        return;
      }
      if (auto) {
        final saved = await saveTranslatedImageAuto(
          bytes,
          '${name}_translated.png',
          subfolderName: readingData.title,
        );
        if (saved != null && !logic._disposed) {
          logic.showTranslationNotice('已自动保存第 ${pageIndex + 1} 页译图');
        }
      } else {
        await saveImageBytes(
          bytes,
          '${name}_translated.png',
          subfolderName: readingData.title,
          confirmation: '已保存第 ${pageIndex + 1} 页译图',
        );
      }
    } catch (e) {
      if (!auto && _readerMounted) {
        showToast(message: '保存失败：$e');
      }
    }
  }

  Future<void> translateSpecificPage(int pageIndex) async {
    if (!_readerMounted) return;
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null ||
        logic._disposed ||
        pageIndex < 0 ||
        pageIndex >= logic.urls.length) {
      return;
    }
    final data = readingData;
    final config = TranslationConfig.of(data.id, data.sourceKey);
    if (!ImageTranslationService.isReadyForComic(data.id, data.sourceKey)) {
      final ctx = App.globalContext;
      if (McpTranslation.useLocalOcr &&
          !TranslationModels.isReadyFor(config.sourceLang)) {
        showToast(message: '使用本地 OCR 与嵌字模式前，必须先下载 OCR/嵌字模型');
        if (ctx != null && ctx.mounted) {
          await ctx.to(() => TranslationModelsPage(sourceLang: config.sourceLang));
        }
      } else {
        showToast(message: '请先配置 AI 翻译服务或 CLI 模型');
        if (ctx != null && ctx.mounted) {
          await _openTranslationSettingsForReader(ctx, logic);
        }
      }
      return;
    }
    if (!ImageTranslationService.isEnabledForComic(data.id, data.sourceKey)) {
      ImageTranslationService.setEnabledForComic(data.id, data.sourceKey, true);
      appdata.saveData();
    }
    if (logic.showOriginalPages) {
      logic.toggleShowOriginalPages();
    }
    final eid = data.hasEp
        ? data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    final cacheKey = ImageTranslationService.cacheKeyFor(
      data.sourceKey,
      data.id,
      eid,
      pageIndex + 1,
    );
    final service = ImageTranslationService.instance;
    if (service.isPageInProgress(cacheKey)) {
      if (_readerMounted) {
        showToast(message: '第 ${pageIndex + 1} 页正在翻译中，请稍候');
      }
      return;
    }
    service.clearFailure(cacheKey, config.mode);
    final imageKey =
        data.buildImageKey(logic.order, pageIndex, logic.urls[pageIndex]);
    final legacyKey = ImageTranslationService.legacyCacheKeyFor(
      imageKey,
      data.sourceKey,
      data.id,
      eid,
    );
    logic.showTranslationNotice('开始翻译第 ${pageIndex + 1} 页…');
    final ep = logic.order;
    try {
      final bytes =
          await _originalBytes(ep, pageIndex, logic.urls[pageIndex]);
      if (!_readerMounted || logic._disposed || logic.order != ep) return;
      final replaced = await service.retranslatePage(
        cacheKey,
        '${data.id}@${data.sourceKey}',
        bytes,
        config,
        chapter: ImageTranslationService.chapterIdentity(
          cid: data.id,
          sourceKey: data.sourceKey,
          eid: eid,
          config: config,
          comicTitle: data.title,
          comicCover: data.historyCover,
          chapterTitle: data.hasEp
              ? data.eps?.values.elementAtOrNull(ep - 1) ?? data.title
              : data.title,
        ),
        legacyCacheKey: legacyKey,
      );
      if (!_readerMounted || logic._disposed) return;
      if (!replaced) {
        showToast(message: '第 ${pageIndex + 1} 页未检测到需要翻译的文本');
      }
    } catch (e) {
      if (_readerMounted && !logic._disposed) {
        showToast(message: '第 ${pageIndex + 1} 页翻译失败：$e');
      }
    }
  }

  Future<void> exportTranslatedChapter() async {
    if (!_readerMounted) return;
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic == null || logic.exportingTranslations) return;
    logic.exportingTranslations = true;
    try {
      final ep = logic.order;
      final urls = List<String>.of(logic.urls);
      if (urls.isEmpty) {
        showToast(message: '本章暂无图片');
        return;
      }
      final read = _translationReader(ep);
      final directory = App.isDesktop ? await getDirectoryPath() : null;
      if (!_readerMounted || (App.isDesktop && directory == null)) return;
      var saved = 0, failed = 0;
      Object? firstError;
      for (var i = 0; i < urls.length && _readerMounted; i++) {
        try {
          final bytes = await read(i, urls[i]);
          if (bytes == null) continue;
          await exportTranslatedImage(directory, '${_pageName(ep, i)}_translated', bytes);
          saved++;
        } catch (e) {
          firstError ??= e;
          failed++;
        }
      }
      if (!_readerMounted) return;
      final skipped = urls.length - saved - failed;
      showToast(message: '已保存 $saved 张译图，跳过 $skipped 张'
          '${failed == 0 ? '' : '，失败 $failed 张：$firstError'}');
    } catch (e) {
      if (_readerMounted) showToast(message: '导出失败：$e');
    } finally {
      logic.exportingTranslations = false;
    }
  }
}
