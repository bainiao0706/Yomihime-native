part of pica_settings;

Widget _readingGroupCard(
  BuildContext context, {
  String? title,
  required List<Widget> children,
}) {
  final scheme = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dividerColor =
      scheme.outlineVariant.withValues(alpha: isDark ? 0.24 : 0.42);
  return Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: isDark ? 0.36 : 0.6),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) ...[
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
              ),
              const SizedBox(height: 8),
            ],
            IconTheme.merge(
              data: IconThemeData(size: 20, color: scheme.onSurfaceVariant),
              child: ListTileTheme.merge(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 0, vertical: 2),
                minLeadingWidth: 24,
                horizontalTitleGap: 12,
                titleTextStyle:
                    Theme.of(context).textTheme.bodyLarge?.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurface,
                        ),
                subtitleTextStyle:
                    Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < children.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          thickness: 0.6,
                          color: dividerColor,
                        ),
                      children[i],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _readingSliderRow(
  BuildContext context, {
  IconData? icon,
  required String title,
  required double value,
  required double min,
  required double max,
  required int divisions,
  required String label,
  required ValueChanged<double> onChanged,
  bool compact = false,
}) {
  if (XboxGamepadService.instance.console.value) {
    final clamped = value.clamp(min, max).toDouble();
    final span = max - min;
    final step = divisions > 0 ? span / divisions : 1.0;
    final progress = span <= 0 ? 0.0 : (clamped - min) / span;
    return PadStepperRow(
      title: title,
      valueLabel: label,
      progress: progress,
      onDecrement: clamped <= min + 1e-6
          ? null
          : () => onChanged((clamped - step).clamp(min, max).toDouble()),
      onIncrement: clamped >= max - 1e-6
          ? null
          : () => onChanged((clamped + step).clamp(min, max).toDouble()),
    );
  }
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 16 : 0,
      vertical: 10,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurface,
                    ),
              ),
            ),
            Container(
              constraints: const BoxConstraints(minWidth: 44),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Padding(
          padding: EdgeInsets.only(left: icon != null ? 24 : 0),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
              overlayColor: scheme.primary.withValues(alpha: 0.14),
              inactiveTrackColor:
                  scheme.outlineVariant.withValues(alpha: 0.45),
            ),
            child: Slider(
              min: min,
              max: max,
              divisions: divisions,
              value: value.clamp(min, max),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    ),
  );
}

class ReadingSettings extends StatefulWidget {
  const ReadingSettings(this.popUp, {super.key});

  final bool popUp;

  @override
  State<ReadingSettings> createState() => _ReadingSettingsState();
}

class _ReadingSettingsState extends State<ReadingSettings>
    with WidgetsBindingObserver {
  bool keepScreenOn = appdata.settings[14] == "1";
  bool lowBrightness = appdata.settings[18] == "1";
  bool pageChangeValue = appdata.settings[0] == "1";
  bool showThreeButton = appdata.settings[4] == "1";
  bool useVolumeKeyChangePage = appdata.settings[7] == "1";
  late String _lastReadingMode = appdata.settings[9];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncReadingMode();
  }

  @override
  void didChangeMetrics() {
    _syncReadingMode();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncReadingMode();
    }
  }

  void _syncReadingMode() {
    final current = appdata.settings[9];
    if (current != _lastReadingMode && mounted) {
      setState(() {
        _lastReadingMode = current;
      });
    }
  }

  Widget _selectRow({
    required IconData icon,
    required String title,
    required int value,
    required List<String> values,
    required ValueChanged<int> onChanged,
  }) {
    if (XboxGamepadService.instance.console.value) {
      final current = value.clamp(0, values.length - 1);
      return PadActionRow(
        icon: icon,
        title: title,
        trailingText: values[current],
        onTap: () async {
          final chosen = await showPadChoiceDialog<int>(
            context: context,
            title: title,
            current: current,
            options: [
              for (var i = 0; i < values.length; i++)
                (value: i, label: values[i], subtitle: null),
            ],
          );
          if (chosen != null && mounted) onChanged(chosen);
        },
      );
    }
    return SelectSetting(
      leading: Icon(icon, size: 20),
      title: title,
      initialValue: value,
      values: values,
      onChanged: onChanged,
    );
  }

  Widget _switchSettingRow({
    required String title,
    required int settingsIndex,
    required IconData icon,
  }) {
    if (XboxGamepadService.instance.console.value) {
      return PadSwitchRow(
        icon: icon,
        title: title,
        value: appdata.settings[settingsIndex] == '1',
        onChanged: (value) {
          setState(() {
            appdata.settings[settingsIndex] = value ? '1' : '0';
          });
          appdata.updateSettings();
        },
      );
    }
    return SwitchSetting(
      title: title,
      settingsIndex: settingsIndex,
      icon: Icon(icon, size: 20),
    );
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    _lastReadingMode = appdata.settings[9];
    final readingModeIndex =
        ((int.tryParse(appdata.settings[9]) ?? 1) - 1).clamp(0, 5);
    final orientationIndex = (int.tryParse(appdata.settings[76]) ?? 0).clamp(0, 2);
    final autoTurnInterval = (int.tryParse(appdata.settings[33]) ?? 1).clamp(1, 20);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _readingGroupCard(
          context,
          title: "阅读模式与布局".tl,
          children: [
            _selectRow(
              icon: Icons.chrome_reader_mode_outlined,
              title: "阅读模式".tl,
              value: readingModeIndex,
              values: [
                "从左至右".tl,
                "从右至左".tl,
                "从上至下".tl,
                "从上至下(连续)".tl,
                "双页".tl,
                "双页(反向)".tl
              ],
              onChanged: (i) {
                setState(() {
                  appdata.settings[9] = (i + 1).toString();
                  _lastReadingMode = appdata.settings[9];
                });
                appdata.updateSettings();
              },
            ),
            if (appdata.settings[9] == "5" || appdata.settings[9] == "6")
              if (console)
                PadSwitchRow(
                  icon: Icons.looks_one_outlined,
                  title: "首页显示单张图片".tl,
                  value: appdata.implicitData[1] == '1',
                  onChanged: (b) {
                    setState(() {
                      appdata.implicitData[1] = b ? '1' : '0';
                    });
                    appdata.writeData();
                  },
                )
              else
                ListTile(
                  leading: const Icon(Icons.looks_one_outlined, size: 20),
                  title: Text("首页显示单张图片".tl),
                  trailing: AdaptiveSwitch(
                    value: appdata.implicitData[1] == '1',
                    onChanged: (b) {
                      setState(() {
                        appdata.implicitData[1] = b ? '1' : '0';
                      });
                      appdata.writeData();
                    },
                  ),
                ),
            if (appdata.settings[9] != "4")
              _selectRow(
                icon: Icons.fit_screen_outlined,
                title: "图片缩放".tl,
                value: int.tryParse(appdata.settings[41]) ?? 0,
                values: ["容纳".tl, "适应宽度".tl, "适应高度".tl],
                onChanged: (i) {
                  setState(() {
                    appdata.settings[41] = i.toString();
                  });
                  appdata.updateSettings();
                },
              ),
            Builder(builder: (context) {
              const preloadValues = ["0", "1", "2", "3", "4", "5", "10", "15"];
              final idx = preloadValues.indexOf(appdata.settings[28]);
              return _selectRow(
                icon: Icons.image_outlined,
                title: "图片预加载".tl,
                value: idx >= 0 ? idx : 2,
                values: preloadValues,
                onChanged: (i) {
                  setState(() {
                    appdata.settings[28] = preloadValues[i];
                  });
                  appdata.updateSettings();
                },
              );
            }),
            if (App.isAndroid)
              _selectRow(
                icon: Icons.screen_lock_rotation_outlined,
                title: "固定屏幕方向".tl,
                value: orientationIndex,
                values: [
                  "禁用".tl,
                  "横屏".tl,
                  "竖屏".tl,
                ],
                onChanged: (i) {
                  setState(() {
                    appdata.settings[76] = i.toString();
                  });
                  appdata.updateSettings();
                },
              ),
          ],
        ),
        _readingGroupCard(
          context,
          title: "翻页与手势".tl,
          children: [
            _switchSettingRow(
              title: "点按翻页".tl,
              settingsIndex: 0,
              icon: Icons.touch_app_outlined,
            ),
            _switchSettingRow(
              title: "反转点按翻页".tl,
              settingsIndex: 70,
              icon: Icons.swap_horiz_rounded,
            ),
            if (App.isAndroid)
              _switchSettingRow(
                title: "使用音量键翻页".tl,
                settingsIndex: 7,
                icon: Icons.volume_mute_outlined,
              ),
            _readingSliderRow(
              context,
              icon: Icons.timer_outlined,
              title: "自动翻页时间间隔".tl,
              value: autoTurnInterval.toDouble(),
              min: 1,
              max: 20,
              divisions: 19,
              label: "${autoTurnInterval}s",
              onChanged: (v) {
                appdata.settings[33] = v.round().clamp(1, 20).toString();
                appdata.updateSettings();
                setState(() {});
              },
            ),
            _switchSettingRow(
              title: "双击缩放".tl,
              settingsIndex: 49,
              icon: Icons.zoom_out_map_outlined,
            ),
            _switchSettingRow(
              title: "长按缩放".tl,
              settingsIndex: 55,
              icon: Icons.zoom_in_outlined,
            ),
          ],
        ),
        _readingGroupCard(
          context,
          title: "屏幕与界面".tl,
          children: [
            _switchSettingRow(
              title: "宽屏时显示控制按钮".tl,
              settingsIndex: 4,
              icon: Icons.control_camera_outlined,
            ),
            if (App.isAndroid)
              _switchSettingRow(
                title: "保持屏幕常亮".tl,
                settingsIndex: 14,
                icon: Icons.screenshot_outlined,
              ),
            _switchSettingRow(
              title: "深色模式下降低图片亮度".tl,
              settingsIndex: 18,
              icon: Icons.brightness_4_outlined,
            ),
            if (App.isMobile)
              if (console)
                PadSwitchRow(
                  icon: Icons.signal_cellular_alt_outlined,
                  title: "始终显示状态栏".tl,
                  value: appdata.settings.length > 95 &&
                      appdata.settings[95] == "1",
                  onChanged: (b) {
                    setState(() {
                      while (appdata.settings.length <= 95) {
                        appdata.settings.add("0");
                      }
                      appdata.settings[95] = b ? "1" : "0";
                    });
                    appdata.updateSettings();
                  },
                )
              else
                ListTile(
                  leading: const Icon(Icons.signal_cellular_alt_outlined, size: 20),
                  title: Text("始终显示状态栏".tl),
                  trailing: AdaptiveSwitch(
                    value: appdata.settings.length > 95 &&
                        appdata.settings[95] == "1",
                    onChanged: (b) {
                      setState(() {
                        while (appdata.settings.length <= 95) {
                          appdata.settings.add("0");
                        }
                        appdata.settings[95] = b ? "1" : "0";
                      });
                      appdata.updateSettings();
                    },
                  ),
                ),
            if (App.isMobile)
              _switchSettingRow(
                title: "在阅读器中显示时间和电量信息".tl,
                settingsIndex: 98,
                icon: Icons.battery_std_outlined,
              ),
            _switchSettingRow(
              title: "显示页面信息".tl,
              settingsIndex: 57,
              icon: Icons.insert_drive_file_outlined,
            ),
            _switchSettingRow(
              title: "使用深色背景".tl,
              settingsIndex: 81,
              icon: Icons.dark_mode_outlined,
            ),
          ],
        ),
        ReaderExtraSettings(onChanged: _syncReadingMode),
        Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        ),
      ],
    );
  }
}

/// Yomihime 追加的阅读器显示 / 色彩 / 操作设置，阅读器侧栏与全局设置共用。
class ReaderExtraSettings extends StatefulWidget {
  const ReaderExtraSettings({
    super.key,
    this.onChanged,
    this.showTitle = true,
  });

  /// 设置变更后回调（阅读器内用于即时刷新画面）。
  final VoidCallback? onChanged;

  final bool showTitle;

  @override
  State<ReaderExtraSettings> createState() => _ReaderExtraSettingsState();
}

class _ReaderExtraSettingsState extends State<ReaderExtraSettings> {
  static const List<(String, String)> _bottomButtonItems = [
    ('fullscreen', '全屏'),
    ('autoTurn', '自动翻页'),
    ('chapters', '章节'),
    ('readingMode', '阅读模式切换'),
    ('cropToggle', '裁剪边缘'),
    ('save', '保存图片'),
    ('share', '分享'),
  ];

  late final s = appdata.appSettings;

  void _changed(VoidCallback fn) {
    setState(fn);
    appdata.updateSettings();
    widget.onChanged?.call();
  }

  Future<void> _showBottomButtonsDialog() async {
    final selected = Set<String>.from(s.readerBottomButtons);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text("自定义阅读器底部按钮".tl),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (id, label) in _bottomButtonItems)
                  CheckboxListTile(
                    title: Text(label.tl),
                    value: selected.contains(id),
                    contentPadding: EdgeInsets.zero,
                    onChanged: (checked) {
                      setDialogState(() {
                        if (checked == true) {
                          selected.add(id);
                        } else if (selected.length > 1) {
                          selected.remove(id);
                        }
                      });
                    },
                  ),
                if (selected.length <= 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      "至少保留一个按钮".tl,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setDialogState(() {
                  selected
                    ..clear()
                    ..addAll(_bottomButtonItems.map((item) => item.$1));
                });
              },
              child: Text("恢复默认".tl),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text("取消".tl),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      _changed(() => s.readerBottomButtons = selected);
                      Navigator.of(dialogContext).pop();
                    },
              child: Text("确定".tl),
            ),
          ],
        ),
      ),
    );
  }

  Widget _select({
    required IconData icon,
    required String title,
    required int value,
    required List<String> values,
    required void Function(int) onChange,
  }) {
    if (XboxGamepadService.instance.console.value) {
      final current = value.clamp(0, values.length - 1);
      return PadActionRow(
        icon: icon,
        title: title,
        trailingText: values[current],
        onTap: () async {
          final chosen = await showPadChoiceDialog<int>(
            context: context,
            title: title,
            current: current,
            options: [
              for (var i = 0; i < values.length; i++)
                (value: i, label: values[i], subtitle: null),
            ],
          );
          if (chosen != null && mounted) onChange(chosen);
        },
      );
    }
    return ListTile(
      leading: Icon(icon, size: 20),
      title: Text(title),
      trailing: components.Select(
        width: 128,
        initialValue: value,
        values: values,
        onChange: onChange,
      ),
    );
  }

  Widget _slider({
    required IconData icon,
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String label,
    required ValueChanged<double> onChanged,
  }) {
    return _readingSliderRow(
      context,
      icon: icon,
      title: title,
      value: value,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChanged: onChanged,
      compact: !widget.showTitle,
    );
  }

  Widget _switch({
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    if (XboxGamepadService.instance.console.value) {
      return PadSwitchRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
    }
    return SwitchListTile(
      contentPadding: widget.showTitle
          ? const EdgeInsets.symmetric(horizontal: 0, vertical: 2)
          : null,
      secondary: Icon(icon, size: 20),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _section(String title, List<Widget> children) {
    if (!widget.showTitle) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return _readingGroupCard(context, title: title, children: children);
  }

  @override
  Widget build(BuildContext context) {
    final currentButtons = s.readerBottomButtons;
    final selectedLabels = _bottomButtonItems
        .where((item) => currentButtons.contains(item.$1))
        .map((item) => item.$2.tl)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section("显示与色彩".tl, [
          _select(
            icon: Icons.format_color_fill_outlined,
            title: "背景颜色".tl,
            value: s.readerBackgroundMode,
            values: ["跟随主题".tl, "黑色".tl, "白色".tl, "深灰".tl, "护眼米黄".tl],
            onChange: (i) => _changed(() => s.readerBackgroundMode = i),
          ),
          _select(
            icon: Icons.filter_vintage_outlined,
            title: "色彩滤镜".tl,
            value: s.readerColorFilter,
            values: ["无".tl, "灰度".tl, "护眼暖色".tl, "怀旧".tl, "反色".tl],
            onChange: (i) => _changed(() => s.readerColorFilter = i),
          ),
          _slider(
            icon: Icons.brightness_6_outlined,
            title: "画面变暗".tl,
            value: s.readerDimLevel.toDouble(),
            min: 0,
            max: 80,
            divisions: 16,
            label: "${s.readerDimLevel}%",
            onChanged: (v) => _changed(() => s.readerDimLevel = v.round()),
          ),
          _slider(
            icon: Icons.vertical_distribute_outlined,
            title: "连续模式页面间距".tl,
            value: s.readerContinuousPageGap,
            min: 0,
            max: 48,
            divisions: 12,
            label: "${s.readerContinuousPageGap.round()}px",
            onChanged: (v) => _changed(() => s.readerContinuousPageGap = v),
          ),
        ]),
        _section("章节切换".tl, [
          _switch(
            icon: Icons.done_all_outlined,
            title: "跳过已读章节".tl,
            value: s.readerSkipReadChapters,
            onChanged: (b) => _changed(() => s.readerSkipReadChapters = b),
          ),
          _switch(
            icon: Icons.filter_list_off_outlined,
            title: "跳过已筛选章节".tl,
            value: s.readerSkipFilteredChapters,
            onChanged: (b) => _changed(() => s.readerSkipFilteredChapters = b),
          ),
          _switch(
            icon: Icons.content_copy_outlined,
            title: "跳过重复章节".tl,
            value: s.readerSkipDuplicateChapters,
            onChanged: (b) => _changed(() => s.readerSkipDuplicateChapters = b),
          ),
          _switch(
            icon: Icons.auto_stories_outlined,
            title: "显示章节过渡页".tl,
            value: s.readerShowChapterTransition,
            onChanged: (b) => _changed(() => s.readerShowChapterTransition = b),
          ),
          _switch(
            icon: Icons.bookmark_border_outlined,
            title: "保留已阅读作品的阅读位置".tl,
            subtitle: "重新打开已读完的作品时保留上次页码，而非重置到开头".tl,
            value: s.readerPreserveReadingPosition,
            onChanged: (b) =>
                _changed(() => s.readerPreserveReadingPosition = b),
          ),
        ]),
        _section("条漫与页面布局".tl, [
          _switch(
            icon: Icons.view_day_outlined,
            title: "自动进入条漫模式".tl,
            subtitle: "检测到长条图时自动切换为连续条漫".tl,
            value: s.readerAutoWebtoonMode,
            onChanged: (b) => _changed(() => s.readerAutoWebtoonMode = b),
          ),
          _switch(
            icon: Icons.aspect_ratio_outlined,
            title: "窗口尺寸自动切换单/双页".tl,
            subtitle: "条漫或单页模式下窗口拉宽自动切换为双页，变窄自动切回单页，并同步更新阅读模式设置".tl,
            value: s.readerAutoSwitchTwoPage,
            onChanged: (b) => _changed(() => s.readerAutoSwitchTwoPage = b),
          ),
          _slider(
            icon: Icons.width_normal_outlined,
            title: "条漫侧边留白".tl,
            value: s.readerWebtoonSidePadding.toDouble(),
            min: 0,
            max: 75,
            divisions: 15,
            label: "${s.readerWebtoonSidePadding}%",
            onChanged: (v) =>
                _changed(() => s.readerWebtoonSidePadding = v.round()),
          ),
          _switch(
            icon: Icons.swipe_vertical_outlined,
            title: "条漫点按按页滚动".tl,
            value: s.readerWebtoonTapScrollByPage,
            onChanged: (b) =>
                _changed(() => s.readerWebtoonTapScrollByPage = b),
          ),
          _slider(
            icon: Icons.space_bar_outlined,
            title: "双页中间空白".tl,
            value: s.readerDualPageGap.toDouble(),
            min: 0,
            max: 48,
            divisions: 12,
            label: "${s.readerDualPageGap}px",
            onChanged: (v) => _changed(() => s.readerDualPageGap = v.round()),
          ),
        ]),
        _section("画面与宽图处理".tl, [
          _switch(
            icon: Icons.crop_outlined,
            title: "裁剪边缘".tl,
            value: s.readerCropBorders,
            onChanged: (b) => _changed(() => s.readerCropBorders = b),
          ),
          _switch(
            icon: Icons.vertical_split_outlined,
            title: "拆分双页/宽图".tl,
            subtitle: "连续模式下将宽图拆分为两页纵向显示；开启「旋转横向图片」时优先旋转".tl,
            value: s.readerSplitWidePages,
            onChanged: (b) => _changed(() => s.readerSplitWidePages = b),
          ),
          _switch(
            icon: Icons.rotate_90_degrees_cw_outlined,
            title: "旋转横向图片".tl,
            subtitle: "将横向宽图自动旋转 90° 适应竖屏".tl,
            value: s.readerRotateWidePages,
            onChanged: (b) => _changed(() => s.readerRotateWidePages = b),
          ),
          _switch(
            icon: Icons.animation_outlined,
            title: "翻页动画".tl,
            value: s.readerPageTurnAnimation,
            onChanged: (b) => _changed(() => s.readerPageTurnAnimation = b),
          ),
          _switch(
            icon: Icons.pinch_outlined,
            title: "捏合放大".tl,
            value: s.readerPinchZoom,
            onChanged: (b) => _changed(() => s.readerPinchZoom = b),
          ),
          _switch(
            icon: Icons.zoom_in_map_outlined,
            title: "禁用缩小".tl,
            value: s.readerDisableZoomOut,
            onChanged: (b) => _changed(() => s.readerDisableZoomOut = b),
          ),
        ]),
        _section("页面加载与操作".tl, [
          if (App.isDesktop)
            _switch(
              icon: Icons.fullscreen_outlined,
              title: "进入阅读器时自动全屏".tl,
              value: s.readerAutoFullscreen,
              onChanged: (b) => _changed(() => s.readerAutoFullscreen = b),
            ),
          if (App.isDesktop)
            _switch(
              icon: Icons.mouse_outlined,
              title: "空闲时隐藏鼠标指针".tl,
              subtitle: "鼠标静止 2 秒后自动隐藏".tl,
              value: s.readerHideCursor,
              onChanged: (b) => _changed(() => s.readerHideCursor = b),
            ),
          _switch(
            icon: Icons.swap_vert_rounded,
            title: "反转滚轮翻页方向".tl,
            subtitle: "仅分页模式生效".tl,
            value: s.readerInvertWheel,
            onChanged: (b) => _changed(() => s.readerInvertWheel = b),
          ),
          _slider(
            icon: Icons.speed_outlined,
            title: "连续模式滚轮速度".tl,
            value: s.readerWheelSpeed,
            min: 0.5,
            max: 3.0,
            divisions: 10,
            label: "${s.readerWheelSpeed.toStringAsFixed(2)}x",
            onChanged: (v) =>
                _changed(() => s.readerWheelSpeed = (v * 4).round() / 4),
          ),
          _switch(
            icon: Icons.cloud_download_outlined,
            title: "积极地加载页面".tl,
            subtitle: "阅读时缓慢在后台预加载整章剩余页面".tl,
            value: s.readerAggressivePageLoading,
            onChanged: (b) =>
                _changed(() => s.readerAggressivePageLoading = b),
          ),
          _switch(
            icon: Icons.touch_app_outlined,
            title: "长按/右键操作菜单".tl,
            subtitle: "长按菜单仅在关闭「长按缩放」时触发，桌面端右键始终可用".tl,
            value: s.readerLongTapMenu,
            onChanged: (b) => _changed(() => s.readerLongTapMenu = b),
          ),
          _switch(
            icon: Icons.create_new_folder_outlined,
            title: "按作品标题分文件夹保存图片".tl,
            value: s.readerSaveInSubfolder,
            onChanged: (b) => _changed(() => s.readerSaveInSubfolder = b),
          ),
          if (XboxGamepadService.instance.console.value)
            PadActionRow(
              icon: Icons.tune_outlined,
              title: "自定义阅读器底部按钮".tl,
              subtitle:
                  "${selectedLabels.length}/${_bottomButtonItems.length}：${selectedLabels.join('、')}",
              onTap: _showBottomButtonsDialog,
            )
          else
            ListTile(
              leading: const Icon(Icons.tune_outlined, size: 20),
              title: Text("自定义阅读器底部按钮".tl),
              subtitle: Text(
                "${selectedLabels.length}/${_bottomButtonItems.length}：${selectedLabels.join('、')}",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              onTap: _showBottomButtonsDialog,
            ),
        ]),
      ],
    );
  }
}

class ImageEnhanceSettings extends StatelessWidget {
  const ImageEnhanceSettings({super.key, this.showTitle = false});

  final bool showTitle;

  @override
  Widget build(BuildContext context) => _readingGroupCard(
    context,
    title: showTitle ? "图片处理 / 增强".tl : null,
    children: const [ImageEnhanceControls()],
  );
}
