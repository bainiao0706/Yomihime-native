part of 'comic_reading_page.dart';

extension ToolBar on ComicReadingPage {
  bool _isLogicReversed(ComicReadingPageLogic logic) =>
      logic.readingMethod == ReadingMethod.rightToLeft ||
      logic.readingMethod == ReadingMethod.twoPageReversed;

  bool get isReversed {
    final logic = StateController.findOrNull<ComicReadingPageLogic>();
    if (logic != null) return _isLogicReversed(logic);
    return appdata.settings[9] == "2" || appdata.settings[9] == "6";
  }

  Widget _buildToolIconButton({
    required BuildContext context,
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    double iconSize = 24,
  }) {
    final button = enableLiquidGlassUi
        ? GlassIconActionButton(
            icon: icon,
            tooltip: tooltip,
            onTap: onPressed,
            size: 40,
          )
        : IconButton(
            iconSize: iconSize,
            icon: Icon(icon),
            onPressed: onPressed,
          );
    return Tooltip(
      message: tooltip,
      child: button,
    );
  }

  Widget _buildToolbarJumpButton({
    required BuildContext context,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    if (enableLiquidGlassUi) {
      return GlassIconActionButton(
        icon: icon,
        tooltip: "",
        onTap: onPressed,
        size: 40,
      );
    }
    return IconButton.filledTonal(
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }

  Widget _buildToolbarSurface({
    required BuildContext context,
    required Widget child,
    required EdgeInsetsGeometry padding,
    required bool top,
  }) {
    if (enableLiquidGlassUi) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          8 + MediaQuery.of(context).padding.left,
          top ? 8 : 0,
          8 + MediaQuery.of(context).padding.right,
          top ? 0 : 8,
        ),
        child: GlassSurfaceLite(
          borderRadius: 26,
          padding: padding,
          child: child,
        ),
      );
    }
    final cs = Theme.of(context).colorScheme;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface.withValues(alpha: 0.78),
            border: Border(
              top: top
                  ? BorderSide.none
                  : BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.65),
                      width: 0.6,
                    ),
              bottom: top
                  ? BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.65),
                      width: 0.6,
                    )
                  : BorderSide.none,
            ),
          ),
          padding: padding,
          child: child,
        ),
      ),
    );
  }

  ///构建底部工具栏
  Widget buildBottomToolBar(
      ComicReadingPageLogic logic, BuildContext context, bool showEps) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: StateBuilder<ComicReadingPageLogic>(
        id: "ToolBar",
        builder: (logic) {
          final total = logic.urls.length;
          final pct =
              total > 0 ? ((logic.index / total) * 100).clamp(0, 100).round() : 0;
          var text = total > 0
              ? 'E${logic.order} · ${logic.index}/$total ($pct%)'
              : 'E${logic.order} : P${logic.index}';
          if (logic.order == 0) {
            text = total > 0
                ? '${logic.index}/$total ($pct%)'
                : 'P${logic.index}';
          }

          if (logic.isLoading) text = '加载中'.tl;

          Widget child = SizedBox(
            height: 105 + MediaQuery.of(context).padding.bottom,
            child: Column(
              children: [
                const SizedBox(
                  height: 8,
                ),
                Row(
                  children: [
                    const SizedBox(
                      width: 8,
                    ),
                    _buildToolbarJumpButton(
                      context: context,
                      icon: Icons.first_page,
                      onPressed: () => !isReversed
                          ? logic.jumpToLastChapter()
                          : logic.jumpToNextChapter(),
                    ),
                    Expanded(
                      child: logic.isLoading
                          ? const LinearProgressIndicator()
                          : buildSlider(logic),
                    ),
                    _buildToolbarJumpButton(
                      context: context,
                      icon: Icons.last_page,
                      onPressed: () => !isReversed
                          ? logic.jumpToNextChapter()
                          : logic.jumpToLastChapter(),
                    ),
                    const SizedBox(
                      width: 8,
                    ),
                  ],
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final enabledBtns = appdata.appSettings.readerBottomButtons;
                    final cropBorders = appdata.appSettings.readerCropBorders;
                    final buttons = <Widget>[
                      if (App.isDesktop && enabledBtns.contains('fullscreen'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: logic.isFullScreen
                              ? "${"退出全屏".tl}(F12)"
                              : "${"全屏".tl}(F12)",
                          icon: logic.isFullScreen
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          onPressed: () {
                            logic.fullscreen();
                          },
                        ),
                      if (App.isAndroid && logic.readerSetting(76) == "0")
                        _buildToolIconButton(
                          context: context,
                          tooltip: "屏幕方向".tl,
                          icon: logic.rotation == null
                              ? Icons.screen_rotation_alt
                              : logic.rotation == false
                                  ? Icons.screen_lock_portrait
                                  : Icons.screen_lock_landscape,
                          onPressed: () {
                            if (logic.rotation == null) {
                              logic.rotation = false;
                              logic.update();
                              SystemChrome.setPreferredOrientations([
                                DeviceOrientation.portraitUp,
                                DeviceOrientation.portraitDown,
                              ]);
                            } else if (logic.rotation == false) {
                              logic.rotation = true;
                              logic.update();
                              SystemChrome.setPreferredOrientations([
                                DeviceOrientation.landscapeLeft,
                                DeviceOrientation.landscapeRight
                              ]);
                            } else {
                              logic.rotation = null;
                              logic.update();
                              SystemChrome.setPreferredOrientations(
                                  DeviceOrientation.values);
                            }
                          },
                        ),
                      if (!logic.isLoading && enabledBtns.contains('autoTurn'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: logic.runningAutoPageTurning
                              ? "停止自动翻页".tl
                              : "自动翻页".tl,
                          icon: logic.runningAutoPageTurning
                              ? Icons.pause_circle_outline
                              : Icons.timer_outlined,
                          onPressed: () {
                            logic.runningAutoPageTurning =
                                !logic.runningAutoPageTurning;
                            logic.update();
                            logic.autoPageTurning();
                          },
                        ),
                      if (showEps && enabledBtns.contains('chapters'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: "章节".tl,
                          icon: Icons.library_books,
                          onPressed: openEpsDrawer,
                        ),
                      if (!logic.isLoading && enabledBtns.contains('readingMode'))
                        Builder(
                          builder: (btnContext) => _buildToolIconButton(
                            context: btnContext,
                            tooltip: "切换阅读模式".tl,
                            icon: Icons.chrome_reader_mode_outlined,
                            onPressed: () async {
                              final box =
                                  btnContext.findRenderObject() as RenderBox?;
                              final overlay = Overlay.of(btnContext)
                                  .context
                                  .findRenderObject() as RenderBox?;
                              if (box == null || overlay == null) return;
                              final pos = RelativeRect.fromRect(
                                Rect.fromPoints(
                                  box.localToGlobal(Offset.zero,
                                      ancestor: overlay),
                                  box.localToGlobal(
                                      box.size.bottomRight(Offset.zero),
                                      ancestor: overlay),
                                ),
                                Offset.zero & overlay.size,
                              );
                              final current =
                                  (logic.readingMethod.index + 1).toString();
                              final modes = <(String, String)>[
                                ('1', '从左至右'.tl),
                                ('2', '从右至左'.tl),
                                ('4', '从上至下(连续)'.tl),
                                ('5', '双页'.tl),
                                ('6', '双页(反向)'.tl),
                              ];
                              final selected = await showMenu<String>(
                                context: btnContext,
                                position: pos,
                                initialValue: current,
                                items: [
                                  for (final (value, label) in modes)
                                    CheckedPopupMenuItem<String>(
                                      value: value,
                                      checked: current == value,
                                      child: Text(label),
                                    ),
                                ],
                              );
                              if (logic._disposed ||
                                  selected == null ||
                                  (selected == current &&
                                      logic.sessionReadingMethod == null)) {
                                return;
                              }
                              final maxIdx =
                                  logic.urls.isEmpty ? 1 : logic.urls.length;
                              final targetIndex = logic.index.clamp(1, maxIdx);
                              logic.sessionReadingMethod = null;
                              logic.clearAutoSwitchState();
                              final specific =
                                  appdata.isComicSpecificSettingsEnabled(
                                readingData.id,
                                readingData.sourceKey,
                              );
                              appdata.setReaderSetting(
                                specific ? readingData.id : null,
                                specific ? readingData.sourceKey : null,
                                9,
                                selected,
                              );
                              appdata.updateSettings();
                              logic.clearPhotoViewControllers();
                              final newIndex = ComicReadingPageLogic._getIndex(
                                      targetIndex, selected)
                                  .clamp(1, maxIdx);
                              logic.index = newIndex;
                              if (selected == '4') {
                                logic.scrollManager ??= ScrollManager(logic);
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  if (!logic._disposed &&
                                      logic.urls.isNotEmpty &&
                                      logic.itemScrollController.isAttached) {
                                    logic.itemScrollController.jumpTo(
                                      index: (newIndex - 1)
                                          .clamp(0, logic.urls.length - 1),
                                    );
                                  }
                                });
                              } else {
                                final targetPage = ComicReadingPageLogic._getPage(
                                  newIndex,
                                  selected,
                                );
                                logic.replacePageController(targetPage);
                              }
                              logic.update(["ToolBar"]);
                              logic.update();
                            },
                          ),
                        ),
                      if (enabledBtns.contains('cropToggle'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: cropBorders ? "关闭裁剪边缘".tl : "开启裁剪边缘".tl,
                          icon: cropBorders ? Icons.crop : Icons.crop_free,
                          onPressed: () {
                            appdata.appSettings.readerCropBorders = !cropBorders;
                            appdata.updateSettings();
                            logic.update(["ToolBar"]);
                            logic.update();
                          },
                        ),
                      if (!logic.isLoading && enabledBtns.contains('save'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: "保存图片".tl,
                          icon: Icons.download,
                          onPressed: saveCurrentImage,
                        ),
                      if (!logic.isLoading && enabledBtns.contains('share'))
                        _buildToolIconButton(
                          context: context,
                          tooltip: "分享".tl,
                          icon: Icons.share,
                          onPressed: share,
                        ),
                    ];

                    if (constraints.maxWidth < buttons.length * 48) {
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var button in buttons)
                              button.paddingHorizontal(2),
                          ],
                        ),
                      );
                    }

                    final small =
                        (constraints.maxWidth - buttons.length * 50) < 120;
                    final pageTag = enableLiquidGlassUi
                        ? GlassChipTag(label: text)
                        : Container(
                            height: 26,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .tertiaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(
                              child: Text(
                                text,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          );

                    if (enableLiquidGlassUi && small) {
                      return Row(
                        children: [
                          const SizedBox(width: 8),
                          Flexible(
                            fit: FlexFit.loose,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 84),
                              child: pageTag,
                            ),
                          ),
                          const SizedBox(width: 4),
                          for (var button in buttons)
                            button.paddingHorizontal(2),
                          const SizedBox(width: 4),
                        ],
                      );
                    }

                    return Row(
                      children: [
                        if (!small) pageTag.paddingLeft(16),
                        const Spacer(),
                        for (var button in buttons)
                          if (!small)
                            button.paddingHorizontal(4)
                          else ...[button, const Spacer()],
                        if (!small) const SizedBox(width: 4),
                      ],
                    );
                  },
                )
              ],
            ),
          );

          child = _buildToolbarSurface(
            context: context,
            top: false,
            padding: EdgeInsets.only(
              left: MediaQuery.of(context).padding.left,
              right: MediaQuery.of(context).padding.right,
            ),
            child: child,
          );

          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            reverseDuration: const Duration(milliseconds: 150),
            switchInCurve: Curves.fastOutSlowIn,
            transitionBuilder: (Widget child, Animation<double> animation) {
              var tween = Tween<Offset>(
                  begin: const Offset(0, 1), end: const Offset(0, 0));
              return SlideTransition(
                position: tween.animate(animation),
                child: child,
              );
            },
            child: logic.tools
                ? child
                : const SizedBox(
                    width: 0,
                    height: 0,
                  ),
          );
        },
      ),
    );
  }

  Widget buildSlider(ComicReadingPageLogic logic) {
    if (logic.tools &&
        logic.urls.length > 1 &&
        logic.index >= 1 &&
        logic.index <= logic.urls.length) {
      return CustomSlider(
        value: logic.index.toDouble(),
        min: 1,
        reversed: isReversed,
        max: logic.urls.length.toDouble(),
        divisions: (logic.urls.length - 1).clamp(1, 1 << 16),
        onChanged: (i) {
          final page = i.toInt();
          if (!logic.isContinuousMode) logic.index = page;
          logic.jumpToPage(page);
        },
      );
    } else {
      return const SizedBox(
        height: 0,
      );
    }
  }

  Iterable<Widget> buildButtons(
      ComicReadingPageLogic logic, BuildContext context) sync* {
    if (context.width > context.height &&
        appdata.appSettings.showButtonsInReader) {
      if (logic.readingMethod != ReadingMethod.topToBottomContinuously &&
          logic.readingMethod != ReadingMethod.topToBottom) {
        yield Positioned(
          left: 12,
          top: 0,
          bottom: 0,
          child: Center(
            child: Button.icon(
              icon: const Icon(Icons.keyboard_arrow_left),
              onPressed: () {
                if (appdata.appSettings.flipPageWithClick) {
                  return;
                }
                switch (logic.readingMethod) {
                  case ReadingMethod.rightToLeft:
                  case ReadingMethod.twoPageReversed:
                    logic.jumpToNextPage();
                  default:
                    logic.jumpToLastPage();
                }
              },
              size: 24,
            ),
          ),
        );
      }
      if (logic.readingMethod != ReadingMethod.topToBottomContinuously &&
          logic.readingMethod != ReadingMethod.topToBottom) {
        yield Positioned(
          right: 12,
          top: 0,
          bottom: 0,
          child: Center(
            child: Button.icon(
              icon: const Icon(Icons.keyboard_arrow_right),
              onPressed: () {
                if (appdata.appSettings.flipPageWithClick) {
                  return;
                }
                switch (logic.readingMethod) {
                  case ReadingMethod.rightToLeft:
                  case ReadingMethod.twoPageReversed:
                    logic.jumpToLastPage();
                  default:
                    logic.jumpToNextPage();
                }
              },
              size: 24,
            ),
          ),
        );
      }
      yield Positioned(
        left: 4,
        top: 4 + MediaQuery.of(context).padding.top,
        child: _buildToolIconButton(
          context: context,
          tooltip: "关闭".tl,
          icon: Icons.close,
          onPressed: () => App.globalBack(),
        ),
      );
    }
  }

  ///构建顶部工具栏
  Widget buildTopToolBar(
      ComicReadingPageLogic comicReadingPageLogic, BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: StateBuilder<ComicReadingPageLogic>(
        id: "ToolBar",
        builder: (logic) => AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          reverseDuration: const Duration(milliseconds: 150),
          switchInCurve: Curves.fastOutSlowIn,
          child: comicReadingPageLogic.tools
              ? _buildToolbarSurface(
                  context: context,
                  top: true,
                  padding: EdgeInsets.only(
                    left: MediaQuery.of(context).padding.left,
                    right: MediaQuery.of(context).padding.right,
                  ),
                  child: Row(
                    children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                          child: _buildToolIconButton(
                            context: context,
                            tooltip: "返回".tl,
                            icon: Icons.arrow_back_outlined,
                            onPressed: () => App.globalBack(),
                            iconSize: 25,
                          ),
                        ),
                        Expanded(
                          child: SizedBox(
                            height: 50,
                            child: Builder(builder: (context) {
                              var epName = readingData.eps?.values
                                  .elementAtOrNull(
                                      comicReadingPageLogic.order - 1);
                              if (epName == null) {
                                return Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: Text(
                                    readingData.title,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 20),
                                  ),
                                );
                              } else {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      readingData.title,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 16),
                                    ),
                                    Text(
                                      epName,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                );
                              }
                            }),
                          ),
                        ),
                        //const Spacer(),

                        if (_shouldShowChapterComments())
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
                            child: _buildToolIconButton(
                              context: context,
                              tooltip: "章节评论".tl,
                              icon: Icons.comment,
                              onPressed: () => _openChapterComments(context),
                              iconSize: 25,
                            ),
                          ),
                        if (!logic.isLoading)
                          ...buildTranslationControls(
                              comicReadingPageLogic, context),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
                          child: ValueListenableBuilder<int>(
                            valueListenable: ImageEnhanceShader.instance.revision,
                            builder: (_, __, ___) {
                              final active =
                                  ImageEnhanceShader.instance.isEnabled;
                              return _buildToolIconButton(
                                context: context,
                                tooltip: "图像增强".tl,
                                icon: active
                                    ? Icons.auto_fix_high
                                    : Icons.auto_fix_high_outlined,
                                onPressed: () => _showQuickImageEnhance(
                                    context, comicReadingPageLogic),
                                iconSize: 24,
                              );
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                          child: _buildToolIconButton(
                            context: context,
                            tooltip: "阅读设置".tl,
                            icon: Icons.settings,
                            onPressed: () => showSettings(context),
                            iconSize: 25,
                          ),
                        ),
                      ],
                    ).paddingTop(MediaQuery.of(context).padding.top),
                )
              : const SizedBox(
                  width: 0,
                  height: 0,
                ),
          transitionBuilder: (Widget child, Animation<double> animation) {
            var tween = Tween<Offset>(
                begin: const Offset(0, -1), end: const Offset(0, 0));
            return SlideTransition(
              position: tween.animate(animation),
              child: child,
            );
          },
        ),
      ),
    );
  }

  Future<void> _showQuickImageEnhance(
    BuildContext context,
    ComicReadingPageLogic logic,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 520),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      "图片处理 / 增强".tl,
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: "关闭".tl,
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                ImageEnhanceControls(
                  pageImage: () => _snapshotCurrentReaderPageImage(logic),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  ({List<String> cacheKeys, InpaintMode mode})? _currentTranslationTargets(
      ComicReadingPageLogic logic) {
    if (!ImageTranslationService.isEnabledForComic(
            logic.data.id, logic.data.sourceKey) ||
        logic.urls.isEmpty) {
      return null;
    }

    var pages = <int>{};
    if (logic.isContinuousMode) {
      for (var position in logic.itemScrollListener.itemPositions.value) {
        var page = position.index + 1;
        if (page >= 1 && page <= logic.urls.length) pages.add(page);
      }
    }
    if (pages.isEmpty && logic.index >= 1 && logic.index <= logic.urls.length) {
      pages.add(logic.index);
      if (logic.effectiveIsTwoPage &&
          !(logic.index == 1 && logic.singlePageForFirstScreen) &&
          logic.index < logic.urls.length) {
        pages.add(logic.index + 1);
      }
    }
    if (pages.isEmpty) return null;

    var data = logic.data;
    var eid = data.hasEp
        ? data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    return (
      cacheKeys: [
        for (var page in pages)
          ImageTranslationService.cacheKeyFor(
              data.sourceKey, data.id, eid, page),
      ],
      mode: TranslationConfig.of(data.id, data.sourceKey).mode,
    );
  }

  /// 与 Venera 一致：原图/译文切换、失败重试和当前屏幕页面的翻译进度。
  List<Widget> buildTranslationControls(
      ComicReadingPageLogic logic, BuildContext context) {
    if (!ImageTranslationService.isEnabledForComic(
        logic.data.id, logic.data.sourceKey)) {
      return const [];
    }
    var service = ImageTranslationService.instance;
    var targets = _currentTranslationTargets(logic);
    var widgets = <Widget>[];

    widgets.add(
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
        child: _buildToolIconButton(
          context: context,
          tooltip: logic.showOriginalPages
              ? "Show translated".tl
              : "Show original".tl,
          icon:
              logic.showOriginalPages ? Icons.translate : Icons.image_outlined,
          onPressed: logic.toggleShowOriginalPages,
        ),
      ),
    );

    widgets.add(
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 0, 0),
        child: _buildToolIconButton(
          context: context,
          tooltip: '翻译处理窗口',
          icon: Icons.monitor_heart_outlined,
          onPressed: () => showTranslationActivityWindow(context),
        ),
      ),
    );
    widgets.add(PopupMenuButton<bool>(
      tooltip: '保存译图',
      icon: const Icon(Icons.download_outlined),
      onSelected: (batch) {
        if (batch) {
          exportTranslatedChapter();
        } else {
          saveCurrentImage(translatedOnly: true);
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: false, child: Text('保存译图')),
        PopupMenuItem(value: true, child: Text('保存当前章节已翻译图片')),
      ],
    ));
    if (targets != null && !logic.showOriginalPages) {
      PageTranslationStatus statusOf(String key) =>
          service.statusOf(key, targets.mode);
      var failed = [
        for (var key in targets.cacheKeys)
          if (statusOf(key) == PageTranslationStatus.failed) key,
      ];
      if (failed.isNotEmpty) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
            child: Tooltip(
              message: service.errorOf(failed.first, targets.mode) ??
                  "Translation failed".tl,
              child: IconButton(
                icon: Icon(
                  Icons.error_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
                onPressed: () => _retryTranslation(logic, failed, targets.mode),
              ),
            ),
          ),
        );
      } else if (!ImageTranslationService.isReadyForComic(
          logic.data.id, logic.data.sourceKey) &&
          targets.cacheKeys.any((key) => statusOf(key) == PageTranslationStatus.idle)) {
        final reason = McpTranslation.enabled
            ? (McpTranslation.useLocalOcr &&
                    !TranslationModels.isReadyFor(
                      TranslationConfig.of(logic.data.id, logic.data.sourceKey)
                          .sourceLang,
                    )
                ? '请先下载本机 OCR/嵌字模型'
                : (McpTranslation.installed ? '请配置 MCP 视觉模型' : '请安装 MCP 运行环境'))
            : !LlmTranslator.isConfigured
            ? '请配置翻译服务' : '请检查文字检测和识别模型';
        widgets.add(IconButton(
          tooltip: reason,
          icon: const Icon(Icons.warning_amber),
          onPressed: () => showToast(message: reason),
        ));
      } else if (targets.cacheKeys.any(
        (key) => statusOf(key) == PageTranslationStatus.translating,
      )) {
        widgets.add(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      final retranslateKey = targets.cacheKeys
          .where((key) => statusOf(key) == PageTranslationStatus.translated)
          .firstOrNull;
      if (retranslateKey != null &&
          ImageTranslationService.isReadyForComic(
              logic.data.id, logic.data.sourceKey)) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 0, 0),
            child: _buildToolIconButton(
              context: context,
              tooltip: 'Re-translate this page'.tl,
              icon: Icons.g_translate_rounded,
              onPressed: () => showConfirmDialog(
                context: context,
                title: 'Re-translate this page'.tl,
                content:
                    'Translate this page again? A paid service may charge for this request.'
                        .tl,
                onConfirm: () => _retranslateTranslation(logic, retranslateKey),
              ),
            ),
          ),
        );
      }
    }
    return widgets;
  }

  Future<void> _retranslateTranslation(
    ComicReadingPageLogic logic,
    String cacheKey,
  ) async {
    final data = logic.data;
    final eid = data.hasEp
        ? data.eps?.keys.elementAtOrNull(logic.order - 1) ?? '0'
        : '0';
    var page = 0;
    for (var i = 1; i <= logic.urls.length; i++) {
      if (ImageTranslationService.cacheKeyFor(
              data.sourceKey, data.id, eid, i) ==
          cacheKey) {
        page = i;
        break;
      }
    }
    if (page == 0) return;
    final provider = data.createImageProvider(
      logic.order,
      page - 1,
      logic.urls[page - 1],
    );
    if (provider is! TranslatedImageProvider) return;
    final service = ImageTranslationService.instance;
    if (service.isPageInProgress(cacheKey)) {
      showToast(message: '第 $page 页正在翻译中，请稍候');
      return;
    }
    try {
      final bytes = await provider.loadOriginal();
      if (!_readerMounted || logic._disposed) return;
      final replaced = await service.retranslatePage(
        cacheKey,
        '${data.id}@${data.sourceKey}',
        bytes,
        provider.translationConfig,
        chapter: ImageTranslationService.chapterIdentity(
          cid: data.id,
          sourceKey: data.sourceKey,
          eid: eid,
          config: provider.translationConfig,
          comicTitle: data.title,
          comicCover: data.historyCover,
          chapterTitle: data.hasEp
              ? data.eps?.values.elementAtOrNull(logic.order - 1) ?? data.title
              : data.title,
        ),
        legacyCacheKey: provider.legacyTranslationKey,
      );
      if (!_readerMounted || logic._disposed) return;
      if (!replaced) {
        showToast(message: 'No translatable text found on this page'.tl);
      }
    } catch (e) {
      if (_readerMounted && !logic._disposed) {
        showToast(message: '${'Translation failed'.tl}: $e');
      }
    }
  }

  void _retryTranslation(
      ComicReadingPageLogic logic, List<String> cacheKeys, InpaintMode mode) {
    var service = ImageTranslationService.instance;
    var error = service.errorOf(cacheKeys.first, mode);
    for (var key in cacheKeys) {
      service.clearFailure(key, mode);
    }
    // clearFailure advances only the failed pages' provider revisions.
    logic.refreshTranslatedImages();
    logic.update(["ToolBar"]);
    if (error != null) showToast(message: error);
  }

  Widget buildTranslationStatusOverlay(
    ComicReadingPageLogic logic,
    BuildContext context,
  ) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: StateBuilder<ComicReadingPageLogic>(
        id: "TranslationStatus",
        builder: (logic) {
        if (!ImageTranslationService.isEnabledForComic(
              logic.data.id,
              logic.data.sourceKey,
            ) ||
            logic.showOriginalPages) {
          return const SizedBox.shrink();
        }
        final service = ImageTranslationService.instance;
        final targets = _currentTranslationTargets(logic);
        final ready = ImageTranslationService.isReadyForComic(
          logic.data.id,
          logic.data.sourceKey,
        );
        final cs = Theme.of(context).colorScheme;

        Widget? cardContent;
        if (!ready) {
          final missingOcr = McpTranslation.useLocalOcr &&
              !TranslationModels.isReadyFor(
                TranslationConfig.of(logic.data.id, logic.data.sourceKey)
                    .sourceLang,
              );
          final reason = missingOcr
              ? '必须先下载本机 OCR/嵌字模型'
              : McpTranslation.enabled
                  ? (McpTranslation.installed ? '请配置 MCP 视觉模型' : '请安装 MCP 运行环境')
                  : !LlmTranslator.isConfigured
                      ? '请配置翻译服务'
                      : '请检查文字检测和识别模型';
          cardContent = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: cs.tertiary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: cs.onSurface),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: missingOcr
                    ? () => context.to(
                          () => TranslationModelsPage(
                            sourceLang: TranslationConfig.of(
                              logic.data.id,
                              logic.data.sourceKey,
                            ).sourceLang,
                          ),
                        )
                    : () => _openTranslationSettingsForReader(context, logic),
                child: Text(missingOcr ? '下载 OCR 模型' : '去设置'),
              ),
            ],
          );
        } else {
          final translatingTarget = targets != null &&
              targets.cacheKeys.any(
                (key) =>
                    service.statusOf(key, targets.mode) ==
                    PageTranslationStatus.translating,
              );
          final activeCount = service.activeCount;
          final queuedCount = service.queuedCount;
          final failed = targets == null
              ? const <String>[]
              : [
                  for (final key in targets.cacheKeys)
                    if (service.statusOf(key, targets.mode) ==
                        PageTranslationStatus.failed)
                      key,
                ];
          final prompt = logic.pendingSavePrompt;
          if (translatingTarget || activeCount > 0 || queuedCount > 0) {
            cardContent = _ReaderTranslationProgressCard(
              fallbackPage: logic.index,
              queuedCount: queuedCount,
              onCancel: service.cancelAll,
              onOpenWindow: () => showTranslationActivityWindow(context),
            );
          } else if (failed.isNotEmpty && targets != null) {
            final err =
                service.errorOf(failed.first, targets.mode) ?? '翻译失败';
            cardContent = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 18, color: cs.error),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(
                    err,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: cs.onSurface),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () =>
                      _retryTranslation(logic, failed, targets.mode),
                  child: const Text('重试'),
                ),
                IconButton(
                  tooltip: '查看日志',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.monitor_heart_outlined, size: 18),
                  onPressed: () => showTranslationActivityWindow(context),
                ),
              ],
            );
          } else if (prompt != null && prompt.ep == logic.order) {
            cardContent = Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      size: 18,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '第 ${prompt.pageIndex + 1} 页翻译完成，是否保存译图？',
                      style: TextStyle(fontSize: 13, color: cs.onSurface),
                    ),
                  ],
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () {
                    final targetEp = prompt.ep;
                    final targetPage = prompt.pageIndex;
                    logic.dismissSavePrompt();
                    unawaited(saveTranslatedPage(targetEp, targetPage));
                  },
                  child: const Text('保存本页'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () {
                    logic.dismissSavePrompt();
                    unawaited(exportTranslatedChapter());
                  },
                  child: const Text('保存本章'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => logic.dismissSavePrompt(),
                  child: const Text('不保存'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: cs.onSurfaceVariant,
                  ),
                  onPressed: () =>
                      logic.dismissSavePrompt(suppressSession: true),
                  child: const Text('不再提示'),
                ),
              ],
            );
          } else if (logic.translationTransientNotice != null) {
            cardContent = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    logic.translationTransientNotice!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: cs.onSurface),
                  ),
                ),
              ],
            );
          }
        }

        if (cardContent == null) return const SizedBox.shrink();
        final topOffset =
            MediaQuery.of(context).padding.top + (logic.tools ? 64 : 12);
        return AnimatedPadding(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.fromLTRB(12, topOffset, 12, 0),
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1.0,
            child: Material(
              elevation: 4,
              color: cs.surfaceContainerHigh.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: cardContent,
              ),
            ),
          ),
        );
        },
      ),
    );
  }

  bool _shouldShowChapterComments() {
    if (!readingData.hasEp ||
        readingData.eps == null ||
        readingData.eps!.isEmpty) {
      return false;
    }

    var showChapterComments =
        appdata.settings.length > 92 && appdata.settings[92] == "1";
    if (!showChapterComments) return false;

    var source = ComicSource.find(readingData.sourceKey);
    if (source == null || source.chapterCommentsLoader == null) return false;

    return true;
  }

  void _openChapterComments(BuildContext context) {
    var source = ComicSource.find(readingData.sourceKey);
    if (source == null || readingData.eps == null) return;

    var logic = StateController.find<ComicReadingPageLogic>();
    var epId = readingData.eps!.keys.elementAtOrNull(logic.order - 1);
    var chapterTitle = readingData.eps!.values.elementAtOrNull(logic.order - 1);
    if (epId == null || chapterTitle == null) return;

    showSideBar(
      context,
      ChapterCommentsPage(
        comicId: readingData.id,
        epId: epId,
        source: source,
        comicTitle: readingData.title,
        chapterTitle: chapterTitle,
      ),
    );
  }

  ///显示当前的章节和页面位置
  Widget buildPageInfoText(ComicReadingPageLogic _, BuildContext context) {
    final isDarkBg = _isBackgroundDark(context);
    final fgColor = isDarkBg ? Colors.white : Colors.black87;
    final strokeColor = isDarkBg ? Colors.black : Colors.white;
    return Positioned(
      bottom: 13,
      left: 25,
      child: StateBuilder<ComicReadingPageLogic>(
        id: "PageInfo",
        builder: (logic) {
          var epName =
              readingData.eps?.values.elementAtOrNull(logic.order - 1) ?? "E1";
          if (epName.length > 8) {
            epName = "${epName.substring(0, 8)}...";
          }
          var text = readingData.hasEp
              ? "$epName : ${logic.index}/${logic.urls.length}"
              : "${logic.index}/${logic.urls.length}";
          return Stack(
            children: [
              Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 1.4
                    ..color = strokeColor,
                ),
              ),
              Text(
                text,
                style: TextStyle(
                  fontSize: 14,
                  color: fgColor,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget buildStatusInfo(ComicReadingPageLogic logic, BuildContext context) {
    final isDarkBg = _isBackgroundDark(context);
    return Positioned(
      bottom: 13,
      right: 25,
      child: StateBuilder<ComicReadingPageLogic>(
        id: "PageInfo",
        builder: (_) => Row(
          children: [
            _ClockWidget(isDarkBg: isDarkBg),
            const SizedBox(width: 10),
            _BatteryWidget(isDarkBg: isDarkBg),
          ],
        ),
      ),
    );
  }
}

class _BatteryWidget extends StatefulWidget {
  const _BatteryWidget({required this.isDarkBg});

  final bool isDarkBg;

  @override
  _BatteryWidgetState createState() => _BatteryWidgetState();
}

class _BatteryWidgetState extends State<_BatteryWidget> {
  late int _batteryLevel = 100;
  Timer? _timer;
  bool _hasBattery = false;
  bool _isCharging = false;

  @override
  void initState() {
    super.initState();
    _checkBatteryAvailability();
  }

  void _checkBatteryAvailability() async {
    final status = await _readBatteryStatus();
    if (!mounted || status == null) {
      return;
    }
    setState(() {
      _batteryLevel = status.$1;
      _isCharging = status.$2;
      _hasBattery = true;
    });
    _timer = Timer.periodic(const Duration(seconds: 10), (timer) async {
      final status = await _readBatteryStatus();
      if (!mounted || status == null) {
        return;
      }
      if (_batteryLevel != status.$1 || _isCharging != status.$2) {
        setState(() {
          _batteryLevel = status.$1;
          _isCharging = status.$2;
        });
      }
    });
  }

  Future<(int, bool)?> _readBatteryStatus() async {
    if (OhosBatteryBridge.isSupported) {
      final status = await OhosBatteryBridge.read();
      if (status == null) {
        return null;
      }
      return (status.level, status.charging);
    }
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      final state = await battery.batteryState;
      if (level <= 0 && state == BatteryState.unknown) {
        return null;
      }
      final charging =
          state == BatteryState.charging || state == BatteryState.full;
      return (level, charging);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasBattery) {
      return const SizedBox.shrink();
    }
    return _batteryInfo(_batteryLevel);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _batteryInfo(int batteryLevel) {
    final fgColor = widget.isDarkBg ? Colors.white : Colors.black87;
    final strokeColor = widget.isDarkBg ? Colors.black : Colors.white;
    IconData batteryIcon;
    Color batteryColor = fgColor;

    if (_isCharging) {
      batteryIcon = Icons.battery_charging_full;
    } else if (batteryLevel >= 96) {
      batteryIcon = Icons.battery_full_sharp;
    } else if (batteryLevel >= 84) {
      batteryIcon = Icons.battery_6_bar_sharp;
    } else if (batteryLevel >= 72) {
      batteryIcon = Icons.battery_5_bar_sharp;
    } else if (batteryLevel >= 60) {
      batteryIcon = Icons.battery_4_bar_sharp;
    } else if (batteryLevel >= 48) {
      batteryIcon = Icons.battery_3_bar_sharp;
    } else if (batteryLevel >= 36) {
      batteryIcon = Icons.battery_2_bar_sharp;
    } else if (batteryLevel >= 24) {
      batteryIcon = Icons.battery_1_bar_sharp;
    } else if (batteryLevel >= 12) {
      batteryIcon = Icons.battery_0_bar_sharp;
    } else {
      batteryIcon = Icons.battery_alert_sharp;
      batteryColor = Colors.red;
    }

    return Row(
      children: [
        Icon(
          batteryIcon,
          size: 16,
          color: batteryColor,
          shadows: List.generate(9, (index) {
            if (index == 4) {
              return null;
            }
            double offsetX = (index % 3 - 1) * 0.8;
            double offsetY = ((index / 3).floor() - 1) * 0.8;
            return Shadow(
              color: strokeColor,
              offset: Offset(offsetX, offsetY),
            );
          }).whereType<Shadow>().toList(),
        ),
        Stack(
          children: [
            Text(
              '$batteryLevel%',
              style: TextStyle(
                fontSize: 14,
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 1.4
                  ..color = strokeColor,
              ),
            ),
            Text(
              '$batteryLevel%',
              style: TextStyle(fontSize: 14, color: fgColor),
            ),
          ],
        ),
      ],
    );
  }
}

class _ClockWidget extends StatefulWidget {
  const _ClockWidget({required this.isDarkBg});

  final bool isDarkBg;

  @override
  _ClockWidgetState createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<_ClockWidget> {
  late String _currentTime;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _currentTime = _getCurrentTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final time = _getCurrentTime();
      if (_currentTime != time) {
        setState(() {
          _currentTime = time;
        });
      }
    });
  }

  String _getCurrentTime() {
    final now = DateTime.now();
    return "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fgColor = widget.isDarkBg ? Colors.white : Colors.black87;
    final strokeColor = widget.isDarkBg ? Colors.black : Colors.white;
    return Stack(
      children: [
        Text(
          _currentTime,
          style: TextStyle(
            fontSize: 14,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = strokeColor,
          ),
        ),
        Text(
          _currentTime,
          style: TextStyle(fontSize: 14, color: fgColor),
        ),
      ],
    );
  }
}

class _ReaderTranslationProgressCard extends StatefulWidget {
  const _ReaderTranslationProgressCard({
    required this.fallbackPage,
    required this.queuedCount,
    required this.onCancel,
    required this.onOpenWindow,
  });

  final int fallbackPage;
  final int queuedCount;
  final VoidCallback onCancel;
  final VoidCallback onOpenWindow;

  @override
  State<_ReaderTranslationProgressCard> createState() =>
      _ReaderTranslationProgressCardState();
}

class _ReaderTranslationProgressCardState
    extends State<_ReaderTranslationProgressCard> {
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    TranslationActivityTracker.instance.addListener(_onChanged);
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    TranslationActivityTracker.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String _formatElapsed(DateTime startedAt) {
    final s = DateTime.now().difference(startedAt).inSeconds;
    if (s < 60) return '${s}s';
    final m = s ~/ 60;
    final rem = s % 60;
    return '${m}m${rem.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tracker = TranslationActivityTracker.instance;
    final activeJob = tracker.jobs
            .where((j) => j.stage != TranslationJobStage.queued)
            .firstOrNull ??
        tracker.jobs.firstOrNull;
    final title = activeJob == null
        ? '第 ${widget.fallbackPage} 页 · 正在翻译'
        : '${activeJob.pageLabel} · ${activeJob.stage.label}';
    final provider = activeJob?.providerLabel;
    final isGpu = provider != null && provider.contains('GPU');
    final pct = activeJob?.progress == null
        ? null
        : '${(activeJob!.progress! * 100).round()}%';
    final elapsed =
        activeJob == null ? null : _formatElapsed(activeJob.startedAt);
    final engineLabel =
        activeJob?.engineLabel ?? TranslationActivityTracker.currentEngineLabel();
    final metaParts = <String>[
      if (activeJob?.detail != null && activeJob!.detail!.isNotEmpty)
        activeJob.detail!,
      if (pct != null) pct,
      if (widget.queuedCount > 0) '队列 ${widget.queuedCount}',
      engineLabel,
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
              if (provider != null && provider.isNotEmpty) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: isGpu
                        ? Colors.green.withValues(alpha: 0.16)
                        : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    provider,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isGpu ? Colors.green : cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (elapsed != null) ...[
                const SizedBox(width: 6),
                Text(
                  elapsed,
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const SizedBox(width: 4),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: widget.onCancel,
                child: const Text('取消', style: TextStyle(fontSize: 12)),
              ),
              IconButton(
                tooltip: '打开翻译处理窗口',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: const Icon(Icons.monitor_heart_outlined, size: 18),
                onPressed: widget.onOpenWindow,
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: activeJob?.progress,
              minHeight: 3.5,
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            metaParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
