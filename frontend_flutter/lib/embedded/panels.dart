part of 'bookshelf.dart';

typedef _Content = List<Widget> Function(_PanelState state);

const _trackerStatusChoices = <(String, String)>[
  ('reading', '阅读中'),
  ('completed', '已读完'),
  ('on_hold', '搁置'),
  ('dropped', '弃坑'),
  ('plan_to_read', '计划阅读'),
];

const _retentionLabels = ['关闭', '读完当前话即删', '保留最近 1 话', '保留最近 2 话'];
const _groupByChoices = <(String, String)>[
  ('none', '不分组'),
  ('category', '按分类'),
  ('source', '按图源'),
  ('status', '按阅读状态'),
  ('tracked', '按追踪状态'),
];

const _shelfSortChoices = <String>[
  '新增',
  '标题',
  '最近阅读',
  '章节数',
  '未读数',
  '更新时间',
  '随机',
];

const _shelfFilterFlags = <String>[
  '未读',
  '已下载',
  '已书签',
  '已读完',
  '已完结',
  '已追踪',
  '自定义更新频率',
  '有历史',
  'NSFW',
];

String _normalizeShelfOrder(String raw) => switch (raw) {
      '书名' => '标题',
      '阅读' => '最近阅读',
      '更新' => '更新时间',
      _ => _shelfSortChoices.contains(raw) ? raw : '新增',
    };

String _formatByteSize(int? bytes) {
  if (bytes == null || bytes < 0) return '未知';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

String _syncFieldLabel(String field) => switch (field) {
      'books' => '书籍 (books)',
      'categories' => '分类 (categories)',
      'chapters' => '章节 (chapters)',
      'progress' => '阅读进度 (progress)',
      'bookmarks' => '书签 (bookmarks)',
      'notes' => '备注 (notes)',
      'tracks' => '追踪绑定 (tracks)',
      'historyTombstones' => '历史清空记录 (historyTombstones)',
      'activeState' => '章节状态 (activeState)',
      'nonOnlineBooks' => '非在线作品 (nonOnlineBooks)',
      'unsupportedTrackers' => '不支持或歧义追踪 (unsupportedTrackers)',
      _ => field,
    };

class _Panel extends StatefulWidget {
  const _Panel(this.title, this.library, this.content,
      {this.page = false, this.tabs = const [], this.anchor, this.footer});
  final GlobalKey? anchor;
  final bool page;
  final List<String> tabs;
  final String title;
  final Library library;
  final _Content content;
  final Widget Function(_PanelState state)? footer;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
  int tab = 0;
  bool working = false;
  String message = '';
  void update() {
    if (mounted) setState(() {});
  }

  void close() {
    if (mounted) Navigator.pop(context);
  }

  Future<void> work(Future<String?> Function() task) async {
    if (working) return;
    setState(() {
      working = true;
      message = '';
    });
    try {
      message = await task() ?? '';
    } catch (e) {
      message = e.toString();
    } finally {
      working = false;
      update();
    }
  }

  void _changeFilterTab(int next) {
    if (next != tab) setState(() => tab = next);
  }

  @override
  Widget build(BuildContext context) {
    final console = XboxGamepadService.instance.console.value;
    if (widget.tabs.isNotEmpty && widget.footer != null) return _shelfSurface(console);
    if (console) {
      final cs = Theme.of(context).colorScheme;
      final consoleBody = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 18, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                PadTile(
                  borderRadius: 12,
                  onTap: close,
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.close_rounded,
                        color: cs.onSurfaceVariant, size: 22),
                  ),
                ),
              ],
            ),
          ),
          if (working) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded,
                        color: cs.primary, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: AbsorbPointer(
              absorbing: working,
              child: ListenableBuilder(
                listenable: widget.library,
                builder: (_, __) => ListView(
                  key: ValueKey(tab),
                  padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
                  children: widget.content(this),
                ),
              ),
            ),
          ),
          if (widget.footer != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 8),
              child: ListenableBuilder(
                listenable: widget.library,
                builder: (_, __) => widget.footer!(this),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  PadKeyHint('A', '确认', cs.primary),
                  const PadKeyHint('B', '关闭', Color(0xffff9a99)),
                  PadKeyHint('RS', '滚动', cs.onSurface),
                ],
              ),
            ),
          ),
        ],
      );
      if (widget.page) {
        return Scaffold(
          backgroundColor: cs.surface,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: consoleBody,
              ),
            ),
          ),
        );
      }
      return Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        backgroundColor: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740, maxHeight: 740),
          child: consoleBody,
        ),
      );
    }

    final body = Column(children: [
      if (!widget.page)
        ListTile(
                title: Text(widget.title,
                    style: Theme.of(context).textTheme.titleLarge),
                trailing: IconButton(
                    tooltip: '关闭',
                    onPressed: close,
                    icon: const Icon(Icons.close))),
          if (working) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            ListTile(
                title:
                    Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
                leading: const Icon(Icons.info_outline)),
          Expanded(
              child: AbsorbPointer(
                  absorbing: working,
                  child: ListenableBuilder(
                      listenable: widget.library,
                      builder: (_, __) => ListView(
                          key: ValueKey(tab),
                          padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                          children: widget.content(this))))),
          if (widget.footer != null) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
              child: ListenableBuilder(
                listenable: widget.library,
                builder: (_, __) => widget.footer!(this),
              ),
            ),
          ],
        ]);
    if (widget.page) {
      return Scaffold(
          appBar: AppBar(title: Text(widget.title)),
          body: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: body)));
    }
    return Dialog(
        insetPadding: const EdgeInsets.all(18),
        child: SizedBox(width: 610, height: 680, child: body));
  }
}

Widget _choice(String label, List<String> choices, String value,
        ValueChanged<String> change) =>
    Builder(builder: (context) {
      if (XboxGamepadService.instance.console.value) {
        final current = choices.contains(value) ? value : '';
        return PadActionRow(
          title: label,
          trailingText: current,
          onTap: () async {
            final picked = await showPadChoiceDialog<String>(
              context: context,
              title: label,
              options: [
                for (final s in choices) (value: s, label: s, subtitle: null),
              ],
              current: current,
            );
            if (picked != null) change(picked);
          },
        );
      }
      return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: InputDecorator(
              decoration: InputDecoration(
                  labelText: label,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12)),
              child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                      isExpanded: true,
                      value: choices.contains(value) ? value : null,
                      items: [
                        for (final s in choices)
                          DropdownMenuItem(
                              value: s,
                              child: Text(s, overflow: TextOverflow.ellipsis))
                      ],
                      onChanged: (s) {
                        if (s != null) change(s);
                      }))));
    });

Widget _heading(String s) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(s,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)));

Widget _padDialogBtn(
  BuildContext context, {
  required String label,
  IconData? icon,
  required VoidCallback? onTap,
  bool primary = false,
  bool destructive = false,
  bool preferred = false,
}) {
  final c = Theme.of(context).colorScheme;
  final enabled = onTap != null;
  final bg = destructive
      ? c.errorContainer
      : primary
          ? c.primary
          : c.surfaceContainerHigh;
  final fg = destructive
      ? c.onErrorContainer
      : primary
          ? c.onPrimary
          : c.onSurface;
  return PadTile(
    preferred: preferred,
    onTap: onTap ?? () {},
    child: Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TrackerMetaEditor extends StatefulWidget {
  const _TrackerMetaEditor({
    super.key,
    required this.library,
    required this.bookId,
    required this.service,
    required this.track,
    required this.panelState,
  });

  final Library library;
  final int bookId;
  final String service;
  final JsonMap track;
  final _PanelState panelState;

  @override
  State<_TrackerMetaEditor> createState() => _TrackerMetaEditorState();
}

class _TrackerMetaEditorState extends State<_TrackerMetaEditor> {
  late String _status;
  late bool _private;
  late double _selectedScore;
  late final TextEditingController _scoreCtrl;
  late final TextEditingController _progressCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _finishCtrl;

  TrackerCapabilities get _caps => trackerCapabilities(widget.service);

  String _formatProgress(double value) =>
      (value - value.roundToDouble()).abs() < 1e-9
          ? value.round().toString()
          : value.toString();

  @override
  void initState() {
    super.initState();
    final rawStatus = (widget.track['status'] as String?) ?? 'reading';
    _status = _trackerStatusChoices.any((e) => e.$1 == rawStatus)
        ? rawStatus
        : 'reading';
    _private = widget.track['private'] == true;
    final rawScore = widget.track['score'];
    final scoreNum = rawScore is num ? rawScore.toDouble() : 0.0;
    _selectedScore = _snapScore(scoreNum);
    final scoreText = scoreNum == 0
        ? ''
        : (scoreNum == scoreNum.truncateToDouble()
            ? scoreNum.toInt().toString()
            : scoreNum.toStringAsFixed(1));
    _scoreCtrl = TextEditingController(text: scoreText);
    _progressCtrl = TextEditingController(
      text: _formatProgress(
          widget.library.serviceTrackProgress(widget.bookId, widget.service)),
    );
    _startCtrl = TextEditingController(
        text: (widget.track['startDate'] as String?) ?? '');
    _finishCtrl = TextEditingController(
        text: (widget.track['finishDate'] as String?) ?? '');
  }

  double _snapScore(double score) {
    final opts = _caps.scoreOptions();
    var best = opts.first.value;
    var bestDiff = (score - best).abs();
    for (final opt in opts) {
      final diff = (score - opt.value).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = opt.value;
      }
    }
    return best;
  }

  @override
  void dispose() {
    _scoreCtrl.dispose();
    _progressCtrl.dispose();
    _startCtrl.dispose();
    _finishCtrl.dispose();
    super.dispose();
  }

  double _readScore() {
    final caps = _caps;
    if (!caps.supportsScore) return 0.0;
    if (caps.scoreStep < 0.5) {
      final rawScore = _scoreCtrl.text.trim();
      if (rawScore.isEmpty) return 0.0;
      final parsed = double.tryParse(rawScore);
      if (parsed == null || !parsed.isFinite || parsed < 0 || parsed > 10) {
        throw const FormatException('评分须在 0 到 10 之间');
      }
      return double.parse(parsed.toStringAsFixed(1));
    }
    return _selectedScore;
  }

  Future<void> _saveLocal() => widget.panelState.work(() async {
        final caps = _caps;
        widget.library.updateServiceTrackMeta(
          widget.bookId,
          widget.service,
          status: _status,
          score: _readScore(),
          startDate: caps.supportsReadingDates ? _startCtrl.text.trim() : null,
          finishDate:
              caps.supportsReadingDates ? _finishCtrl.text.trim() : null,
          private: caps.supportsPrivateTracking ? _private : null,
        );
        return '已保存 ${caps.label} 本地元数据';
      });

  Future<void> _saveAndSyncRemote() => widget.panelState.work(() async {
        final caps = _caps;
        final desiredProgress =
            parseTrackerChapterProgress(widget.service, _progressCtrl.text);
        final currentProgress =
            widget.library.serviceTrackProgress(widget.bookId, widget.service);
        final progressChanged = (desiredProgress - currentProgress).abs() >= 1e-9;
        var allowRollback = false;
        if (progressChanged && desiredProgress < currentProgress) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('确认回退追踪进度？'),
              content: Text(
                '${caps.label} 当前已同步 ${_formatProgress(currentProgress)} 章，确定要主动回退为 ${_formatProgress(desiredProgress)} 章吗？',
              ),
              actions: XboxGamepadService.instance.console.value
                  ? [
                      _padDialogBtn(
                        ctx,
                        label: '取消',
                        onTap: () => Navigator.pop(ctx, false),
                      ),
                      _padDialogBtn(
                        ctx,
                        label: '确认回退',
                        destructive: true,
                        preferred: true,
                        onTap: () => Navigator.pop(ctx, true),
                      ),
                    ]
                  : [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('确认回退'),
                      ),
                    ],
            ),
          );
          if (confirmed != true) return null;
          allowRollback = true;
        }
        final saved = await widget.library.editServiceTrack(
          widget.bookId,
          widget.service,
          status: _status,
          score: _readScore(),
          startDate: caps.supportsReadingDates ? _startCtrl.text.trim() : null,
          finishDate:
              caps.supportsReadingDates ? _finishCtrl.text.trim() : null,
          private: caps.supportsPrivateTracking ? _private : null,
          progress: progressChanged ? desiredProgress : null,
          allowRollback: allowRollback,
        );
        return '已同步 ${caps.label} 记录（进度 ${_formatProgress(saved)} 章）';
      });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final caps = _caps;
    final scoreOptions = caps.scoreOptions();
    if (XboxGamepadService.instance.console.value) {
      final statusLabel = _trackerStatusChoices
          .firstWhere(
            (e) => e.$1 == _status,
            orElse: () => _trackerStatusChoices.first,
          )
          .$2;
      final scoreLabelText = scoreOptions
          .firstWhere(
            (e) => e.value == _selectedScore,
            orElse: () => scoreOptions.first,
          )
          .label;
      return Container(
        margin: const EdgeInsets.only(top: 6, bottom: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            PadActionRow(
              title: '阅读状态',
              trailingText: statusLabel,
              icon: Icons.bookmark_outline_rounded,
              onTap: () async {
                final picked = await showPadChoiceDialog<String>(
                  context: context,
                  title: '阅读状态',
                  options: [
                    for (final opt in _trackerStatusChoices)
                      (value: opt.$1, label: opt.$2, subtitle: null),
                  ],
                  current: _status,
                );
                if (picked != null && mounted) {
                  setState(() => _status = picked);
                }
              },
            ),
            if (!caps.supportsScore)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Text(
                  '${caps.scoreLabel}：不支持评分',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (caps.scoreStep < 0.5)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: TextField(
                  controller: _scoreCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: caps.scoreLabel,
                    hintText: '留空未评分',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              )
            else
              PadActionRow(
                title: caps.scoreLabel,
                trailingText: scoreLabelText,
                icon: Icons.star_outline_rounded,
                onTap: () async {
                  final picked = await showPadChoiceDialog<double>(
                    context: context,
                    title: caps.scoreLabel,
                    options: [
                      for (final opt in scoreOptions)
                        (value: opt.value, label: opt.label, subtitle: null),
                    ],
                    current: _selectedScore,
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedScore = picked);
                  }
                },
              ),
            const SizedBox(height: 8),
            TextField(
              controller: _progressCtrl,
              keyboardType: TextInputType.numberWithOptions(
                  decimal: caps.supportsDecimalChapters),
              decoration: InputDecoration(
                labelText: caps.supportsDecimalChapters
                    ? '章节进度（支持小数，如 12.5）'
                    : '章节进度（整数）',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (caps.supportsReadingDates) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _startCtrl,
                decoration: const InputDecoration(
                  labelText: '开始日期',
                  hintText: 'YYYY-MM-DD',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _finishCtrl,
                decoration: const InputDecoration(
                  labelText: '完成日期',
                  hintText: 'YYYY-MM-DD',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (caps.supportsPrivateTracking)
              PadSwitchRow(
                title: '私密记录',
                icon: Icons.lock_outline_rounded,
                value: _private,
                onChanged: (v) => setState(() => _private = v),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: Text(
                  '此平台不支持私密标记',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: _padDialogBtn(
                  context,
                  label: '仅保存本地',
                  icon: Icons.save_outlined,
                  onTap: _saveLocal,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _padDialogBtn(
                  context,
                  label: '保存并同步',
                  icon: Icons.cloud_upload_outlined,
                  primary: true,
                  onTap: _saveAndSyncRemote,
                ),
              ),
            ]),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Expanded(
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: '状态',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    isDense: true,
                    value: _status,
                    items: [
                      for (final opt in _trackerStatusChoices)
                        DropdownMenuItem(value: opt.$1, child: Text(opt.$2)),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _status = v);
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 148,
              child: !caps.supportsScore
                  ? InputDecorator(
                      decoration: InputDecoration(
                        labelText: caps.scoreLabel,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      child: Text(
                        '不支持评分',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : caps.scoreStep < 0.5
                      ? TextField(
                          controller: _scoreCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                            labelText: caps.scoreLabel,
                            hintText: '留空未评分',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        )
                      : InputDecorator(
                          decoration: InputDecoration(
                            labelText: caps.scoreLabel,
                            border: const OutlineInputBorder(),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<double>(
                              isExpanded: true,
                              isDense: true,
                              value: _selectedScore,
                              items: [
                                for (final opt in scoreOptions)
                                  DropdownMenuItem(
                                    value: opt.value,
                                    child: Text(opt.label),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _selectedScore = v);
                                }
                              },
                            ),
                          ),
                        ),
            ),
          ]),
          const SizedBox(height: 10),
          TextField(
            controller: _progressCtrl,
            keyboardType: TextInputType.numberWithOptions(
                decimal: caps.supportsDecimalChapters),
            decoration: InputDecoration(
              labelText:
                  caps.supportsDecimalChapters ? '章节进度（支持小数，如 12.5）' : '章节进度（整数）',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          if (caps.supportsReadingDates) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _startCtrl,
                  decoration: const InputDecoration(
                    labelText: '开始日期',
                    hintText: 'YYYY-MM-DD',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _finishCtrl,
                  decoration: const InputDecoration(
                    labelText: '完成日期',
                    hintText: 'YYYY-MM-DD',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            ]),
          ],
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: caps.supportsPrivateTracking
                  ? SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('私密记录'),
                      value: _private,
                      onChanged: (v) => setState(() => _private = v),
                    )
                  : Text(
                      '此平台不支持私密标记',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
            ),
            TextButton(
              onPressed: _saveLocal,
              child: const Text('仅保存本地'),
            ),
            const SizedBox(width: 6),
            FilledButton.tonal(
              onPressed: _saveAndSyncRemote,
              child: const Text('保存并同步'),
            ),
          ]),
        ],
      ),
    );
  }
}

extension _Controls on _Shelf {
  Future<void> panel(String title, _Content builder,
      {bool page = false,
      List<String> tabs = const [],
      GlobalKey? anchor,
      Widget Function(_PanelState state)? footer}) async {
    if (!mounted) return;
    final content = _Panel(title, lib, builder,
        page: page, tabs: tabs, anchor: anchor, footer: footer);
    if (page) {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => content));
    } else if (tabs.isNotEmpty && footer != null) {
      final console = XboxGamepadService.instance.console.value;
      await showAppMotionDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: console ? .32 : .19),
        originAlignment: console ? Alignment.center : Alignment.topRight,
        beginScale: 0.95,
        useSafeArea: false,
        builder: (_) => content,
      );
    } else {
      await showAppMotionDialog<void>(context: context, builder: (_) => content);
    }
    refreshView();
  }

  Future<void> _openExternalUrl(String url, {_PanelState? state}) async {
    try {
      final uri = Uri.tryParse(url.trim());
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        final msg = '无效的外部链接：$url';
        if (state != null) {
          state.message = msg;
          state.update();
        } else {
          notice(msg);
        }
        return;
      }
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        final msg = '无法打开外部链接：$url';
        if (state != null) {
          state.message = msg;
          state.update();
        } else {
          notice(msg);
        }
      }
    } catch (e) {
      final msg = '打开链接失败：$e';
      if (state != null) {
        state.message = msg;
        state.update();
      } else {
        notice(msg);
      }
    }
  }

  Future<String?> prompt(String name,
      {String initial = '', String? help, bool obscure = false}) async {
    if (XboxGamepadService.instance.console.value && !obscure) {
      final res = await showPadTextInputDialog(
        context: context,
        title: name,
        subtitle: help,
        initialValue: initial,
      );
      return res?.trim();
    }
    var value = initial;
    return showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(name),
                content: TextFormField(
                    autofocus: true,
                    obscureText: obscure,
                    initialValue: initial,
                    decoration:
                        InputDecoration(helperText: help, helperMaxLines: 4),
                    onChanged: (v) => value = v,
                    onFieldSubmitted: (s) => Navigator.pop(ctx, s.trim())),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, value.trim()),
                      child: const Text('确定'))
                ]));
  }

  Future<void> duplicatesPanel() => panel('重复漫画检测', (s) {
        final groups = lib.findDuplicateBooks();
        if (groups.isEmpty) {
          return const [
            Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('未发现重复漫画')))
          ];
        }
        final isConsole = XboxGamepadService.instance.console.value;
        return [
          for (var i = 0; i < groups.length; i++) ...[
            _heading('疑似重复 #${i + 1} · ${groups[i].length} 本'),
            for (final b in groups[i])
              if (isConsole)
                PadActionRow(
                  icon: b['source'] == 'local'
                      ? Icons.folder_outlined
                      : Icons.public_outlined,
                  title: b['title']?.toString() ?? '',
                  subtitle:
                      '${b['source'] == 'local' ? '本地漫画' : '在线图源 (${b['source']})'} · ${lib.chapters(b['id'] as int).length} 章',
                  onTap: () => detail(b),
                )
              else
                ListTile(
                    leading: Icon(b['source'] == 'local'
                        ? Icons.folder_outlined
                        : Icons.public_outlined),
                    title: Text(b['title']?.toString() ?? ''),
                    subtitle: Text(
                        '${b['source'] == 'local' ? '本地漫画' : '在线图源 (${b['source']})'} · ${lib.chapters(b['id'] as int).length} 章'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => detail(b)),
          ],
        ];
      });

  Future<void> categories([int? id]) =>
      panel(id == null ? '管理分类' : '本书分类', (s) {
        final ordered = lib.orderedCategories;
        final defCat = lib.defaultCategory;
        final unlocked = lib.hiddenCategoriesUnlocked;
        final pinInfo = _readCategoryPin();
        final pin = pinInfo.pin;
        final hasPin = pin.isNotEmpty || pinInfo.corrupt;
        final hiddenCount = ordered
            .where((name) => lib.categoryMeta(name)['isHidden'] == true)
            .length;
        final visible = [
          for (final name in ordered)
            if (unlocked || lib.categoryMeta(name)['isHidden'] != true) name,
        ];
        return [
          ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新建分类'),
              onTap: () => s.work(() async {
                    final name = await prompt('分类名称');
                    if (name != null) {
                      lib.createCategory(name);
                      if (id != null) lib.assign(id, name, true);
                    }
                    return null;
                  })),
          ListTile(
            leading:
                Icon(unlocked ? Icons.lock_open_outlined : Icons.lock_outlined),
            title: Text(unlocked ? '隐藏分类已解锁（点击锁定）' : '解锁隐藏分类'),
            subtitle: Text([
              if (hiddenCount > 0) '当前有 $hiddenCount 个隐藏分类' else '暂无隐藏分类',
              hasPin ? '已设置 PIN 锁' : '未设置 PIN',
            ].join(' · ')),
            onTap: () => s.work(() async {
              if (unlocked) {
                lib.setHiddenCategoriesUnlocked(false);
                _clearHiddenCategoryFilters();
                return '已锁定隐藏分类';
              }
              if (pinInfo.corrupt) {
                return '分类 PIN 数据已损坏，请先通过「管理 PIN」重置';
              }
              if (pin.isNotEmpty) {
                final input = await prompt('输入分类 PIN',
                    obscure: true, help: '验证通过后将显示隐藏分类');
                if (input == null) return null;
                if (input != pin) return 'PIN 不正确';
                if (pinInfo.legacy) {
                  try {
                    lib.setSecret('cat.pin', pin);
                    lib.setOption('cat.pin', '');
                  } catch (_) {}
                }
              }
              lib.setHiddenCategoriesUnlocked(true);
              return '已解锁隐藏分类';
            }),
            trailing: TextButton(
              onPressed: () => s.work(() async {
                if (pinInfo.corrupt) {
                  final reset = await confirm(
                      '分类 PIN 数据已损坏', '无法解密已保存的 PIN，是否重置并设置新 PIN？');
                  if (!reset) return null;
                } else if (pin.isNotEmpty) {
                  final verify = await prompt('验证原 PIN',
                      obscure: true, help: '输入当前 PIN 以修改或清除');
                  if (verify == null) return null;
                  if (verify != pin) return '原 PIN 不正确';
                }
                final next = await prompt('设置分类 PIN',
                    obscure: true, help: '留空将清除 PIN 锁');
                if (next == null) return null;
                lib.setSecret('cat.pin', next);
                if (lib.option('cat.pin').isNotEmpty) {
                  lib.setOption('cat.pin', '');
                }
                return next.isEmpty ? '已清除分类 PIN' : '已保存分类 PIN';
              }),
              child: Text(hasPin ? '管理 PIN' : '设置 PIN'),
            ),
          ),
          for (var i = 0; i < visible.length; i++)
            Builder(builder: (_) {
              final name = visible[i];
              final isDefault = defCat == name;
              final meta = lib.categoryMeta(name);
              final isHidden = meta['isHidden'] == true;
              final includeInUpdate = meta['includeInUpdate'] != false;
              final fullIndex = ordered.indexOf(name);
              if (XboxGamepadService.instance.console.value) {
                final cs = Theme.of(context).colorScheme;
                final assigned = id != null && lib.labels(id).contains(name);
                Future<void> openCategoryMenu() async {
                  final actions = <PadMenuItem>[
                    (
                      label: isDefault ? '取消默认' : '设为默认',
                      icon: isDefault
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      run: () => lib.setDefaultCategory(isDefault ? '' : name),
                    ),
                    (
                      label: isHidden ? '取消隐藏' : '隐藏',
                      icon: isHidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      run: () {
                        final nextHidden = !isHidden;
                        lib.setCategoryMeta(name, isHidden: nextHidden);
                        if (nextHidden && !lib.hiddenCategoriesUnlocked) {
                          _clearHiddenCategoryFilters();
                        }
                      },
                    ),
                    (
                      label: includeInUpdate ? '跳过自动更新' : '纳入自动更新',
                      icon: includeInUpdate
                          ? Icons.update_disabled_rounded
                          : Icons.update_rounded,
                      run: () => lib.setCategoryMeta(name,
                          includeInUpdate: !includeInUpdate),
                    ),
                    if (fullIndex > 0)
                      (
                        label: '上移',
                        icon: Icons.arrow_upward_rounded,
                        run: () => lib.reorderCategory(name, -1),
                      ),
                    if (fullIndex < ordered.length - 1)
                      (
                        label: '下移',
                        icon: Icons.arrow_downward_rounded,
                        run: () => lib.reorderCategory(name, 1),
                      ),
                    (
                      label: '重命名',
                      icon: Icons.edit_rounded,
                      run: () => s.work(() async {
                            final newName =
                                await prompt('修改分类', initial: name);
                            if (newName != null && newName != name) {
                              lib.renameCategory(name, newName);
                              if (category == name) category = newName;
                              if (includeCategories.remove(name)) {
                                includeCategories.add(newName);
                              }
                              if (excludeCategories.remove(name)) {
                                excludeCategories.add(newName);
                              }
                            }
                            return null;
                          }),
                    ),
                    (
                      label: '移除',
                      icon: Icons.remove_circle_outline_rounded,
                      run: () => s.work(() async {
                            if (await confirm('移除 $name？', '保留所有书籍、下载和进度。')) {
                              lib.removeCategory(name);
                              if (category == name) category = null;
                              includeCategories.remove(name);
                              excludeCategories.remove(name);
                            }
                            return null;
                          }),
                    ),
                  ];
                  final picked =
                      await showPadMenu(context, actions, active: '');
                  picked?.run();
                }

                Widget statusPill(String text, Color bg, Color fg) => Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        text,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: fg,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    );

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: PadTile(
                    preferred: i == 0,
                    onTap: id != null
                        ? () => lib.assign(id, name, !assigned)
                        : openCategoryMenu,
                    onHold: openCategoryMenu,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: assigned
                            ? cs.primaryContainer.withValues(alpha: 0.45)
                            : cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          if (id != null) ...[
                            Icon(
                              assigned
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              color: assigned
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                              size: 24,
                            ),
                            const SizedBox(width: 14),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                      ),
                                ),
                                if (isDefault ||
                                    isHidden ||
                                    !includeInUpdate) ...[
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (isDefault)
                                        statusPill(
                                          '默认',
                                          cs.primaryContainer,
                                          cs.primary,
                                        ),
                                      if (isHidden)
                                        statusPill(
                                          '隐藏',
                                          cs.secondaryContainer,
                                          cs.onSecondaryContainer,
                                        ),
                                      if (!includeInUpdate)
                                        statusPill(
                                          '跳过更新',
                                          cs.surfaceContainerHighest,
                                          cs.onSurfaceVariant,
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              id != null ? 'X 菜单' : 'A / X 操作',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }
              return ListTile(
                  title: Text(name),
                  subtitle: (isHidden || !includeInUpdate)
                      ? Text([
                          if (isHidden) '已隐藏',
                          if (!includeInUpdate) '跳过自动更新',
                        ].join(' · '))
                      : null,
                  leading: id == null
                      ? null
                      : Checkbox(
                          value: lib.labels(id).contains(name),
                          onChanged: (v) => lib.assign(id, name, v!)),
                  trailing: Wrap(spacing: 0, children: [
                    IconButton(
                        tooltip: isHidden ? '取消隐藏分类' : '设为隐藏分类',
                        icon: Icon(isHidden
                            ? Icons.visibility_off
                            : Icons.visibility_outlined),
                        onPressed: () {
                          final nextHidden = !isHidden;
                          lib.setCategoryMeta(name, isHidden: nextHidden);
                          if (nextHidden && !lib.hiddenCategoriesUnlocked) {
                            _clearHiddenCategoryFilters();
                          }
                        }),
                    IconButton(
                        tooltip: includeInUpdate ? '自动更新时跳过' : '纳入自动更新',
                        icon: Icon(includeInUpdate
                            ? Icons.update
                            : Icons.update_disabled_outlined),
                        onPressed: () => lib.setCategoryMeta(name,
                            includeInUpdate: !includeInUpdate)),
                    IconButton(
                        tooltip: isDefault ? '取消默认分类' : '设为默认分类',
                        icon: Icon(isDefault ? Icons.star : Icons.star_border),
                        onPressed: () =>
                            lib.setDefaultCategory(isDefault ? '' : name)),
                    IconButton(
                        tooltip: '上移分类',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: fullIndex <= 0
                            ? null
                            : () => lib.reorderCategory(name, -1)),
                    IconButton(
                        tooltip: '下移分类',
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: fullIndex >= ordered.length - 1
                            ? null
                            : () => lib.reorderCategory(name, 1)),
                    IconButton(
                        tooltip: '重命名',
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => s.work(() async {
                              final newName =
                                  await prompt('修改分类', initial: name);
                              if (newName != null && newName != name) {
                                lib.renameCategory(name, newName);
                                if (category == name) category = newName;
                                if (includeCategories.remove(name)) {
                                  includeCategories.add(newName);
                                }
                                if (excludeCategories.remove(name)) {
                                  excludeCategories.add(newName);
                                }
                              }
                              return null;
                            })),
                    IconButton(
                        tooltip: '移除分类',
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: () => s.work(() async {
                              if (await confirm('移除 $name？', '保留所有书籍、下载和进度。')) {
                                lib.removeCategory(name);
                                if (category == name) category = null;
                                includeCategories.remove(name);
                                excludeCategories.remove(name);
                              }
                              return null;
                            })),
                  ]));
            }),
        ];
      });

  Future<void> libraryFilters() => panel('书架筛选与排序', (s) {
        final orderedCats = lib.orderedCategories;
        final visibleCats = [
          for (final name in orderedCats)
            if (lib.hiddenCategoriesUnlocked ||
                lib.categoryMeta(name)['isHidden'] != true ||
                category == name ||
                includeCategories.contains(name) ||
                excludeCategories.contains(name))
              name,
        ];
        final currentOrder = _normalizeShelfOrder(order);
        void syncSingleCategory() {
          if (includeCategories.length == 1 && excludeCategories.isEmpty) {
            category = includeCategories.first;
            final saved = prefs.libraryPerCategorySort
                ? lib.categorySort(category!)
                : null;
            if (saved != null) {
              order = _normalizeShelfOrder(saved.order);
              sortAscending = saved.ascending;
            }
          } else if (includeCategories.isEmpty && excludeCategories.isEmpty) {
            if (category != '') category = null;
          } else {
            category = null;
          }
        }

        void saveSortIfSingleCategory() {
          if (prefs.libraryPerCategorySort &&
              category != null &&
              category!.isNotEmpty) {
            lib.setCategorySort(category!, order, sortAscending);
          }
        }

        return [
          if (s.tab == 0) ...[
            Row(children: [
              const Expanded(child: Text('分类',style: TextStyle(fontSize:16,fontWeight:FontWeight.w600))),
              TextButton(onPressed: () => categories(),child: const Text('管理分类')),
            ]),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('重复选择可切换为包含、排除或不限',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ),
            Wrap(spacing: 8, runSpacing: 6, children: [
              ChoiceChip(
                label: const Text('全部分类'),
                selected: category == null &&
                    includeCategories.isEmpty &&
                    excludeCategories.isEmpty,
                onSelected: (_) {
                  category = null;
                  includeCategories.clear();
                  excludeCategories.clear();
                  s.update();
                },
              ),
              ChoiceChip(
                label: const Text('未分类'),
                selected: category == '' &&
                    includeCategories.isEmpty &&
                    excludeCategories.isEmpty,
                onSelected: (v) {
                  includeCategories.clear();
                  excludeCategories.clear();
                  category = v ? '' : null;
                  s.update();
                },
              ),
              for (final name in visibleCats)
                Builder(builder: (_) {
                  final inc = includeCategories.contains(name);
                  final exc = excludeCategories.contains(name);
                  final scheme = Theme.of(context).colorScheme;
                  return ActionChip(
                    avatar: Icon(
                      inc
                          ? Icons.check_circle
                          : exc
                              ? Icons.cancel
                              : Icons.label_outline,
                      size: 16,
                      color: inc
                          ? scheme.primary
                          : exc
                              ? scheme.error
                              : null,
                    ),
                    label: Text(
                      inc
                          ? '✓ $name'
                          : exc
                              ? '✕ $name'
                              : name,
                      overflow: TextOverflow.ellipsis,
                    ),
                    backgroundColor: inc
                        ? scheme.primaryContainer
                        : exc
                            ? scheme.errorContainer
                            : null,
                    onPressed: () {
                      if (!inc && !exc) {
                        includeCategories.add(name);
                      } else if (inc) {
                        includeCategories.remove(name);
                        excludeCategories.add(name);
                      } else {
                        excludeCategories.remove(name);
                      }
                      if (category == '') category = null;
                      syncSingleCategory();
                      s.update();
                    },
                  );
                }),
            ]),
          ],
          if (s.tab == 3) ...[
            _heading('分组'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final opt in _groupByChoices)
                ChoiceChip(
                  label: Text(opt.$2),
                  selected: groupBy == opt.$1,
                  onSelected: (_) {
                    groupBy = opt.$1;
                    s.update();
                  },
                ),
            ]),
          ],
          if (s.tab == 0) ...[
            _heading('图源'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final x in [
                {'name': '全部', 'id': null},
                {'name': '本地', 'id': 'local'},
                ...lib.sources
              ])
                ChoiceChip(
                    label: Text(x['name']),
                    selected: origin == x['id'],
                    onSelected: (v) {
                      origin = v ? x['id'] : null;
                      s.update();
                    })
            ]),
            _heading('同时符合'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final flag in _shelfFilterFlags)
                FilterChip(
                    label: Text(flag),
                    selected: flags.contains(flag),
                    onSelected: (v) {
                      v ? flags.add(flag) : flags.remove(flag);
                      s.update();
                    })
            ]),
          ],
          if (s.tab == 1) ...[
            _heading('排序'),
            Row(children: [
              Expanded(
                child: _choice('排序方式', _shelfSortChoices, currentOrder, (v) {
                  order = v;
                  saveSortIfSingleCategory();
                  s.update();
                }),
              ),
              const SizedBox(width: 10),
              IconButton.filledTonal(
                tooltip: sortAscending ? '当前：升序（点击切换降序）' : '当前：降序（点击切换升序）',
                icon: Icon(
                    sortAscending ? Icons.arrow_upward : Icons.arrow_downward),
                onPressed: () {
                  sortAscending = !sortAscending;
                  saveSortIfSingleCategory();
                  s.update();
                },
              ),
            ]),
            if (prefs.libraryPerCategorySort &&
                category != null &&
                category!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '已为分类「$category」自动记住当前排序规则',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
          if (s.tab == 2) ...[
            _heading('显示设置'),
            Wrap(spacing: 8, children: [
              for (final mode in const [
                ('compact', '紧凑'),
                ('comfortable', '舒适'),
                ('list', '列表'),
                ('cover', '纯封面'),
                ('panorama', '全景')
              ])
                ChoiceChip(
                    label: Text(mode.$2),
                    selected: mode.$1 ==
                        (lib.option('ui.viewMode') == 'list'
                            ? 'list'
                            : panoramaCover
                                ? 'panorama'
                                : lib.option('ui.display') == 'cover'
                                    ? 'cover'
                                    : lib.option('ui.density') == 'compact'
                                        ? 'compact'
                                        : 'comfortable'),
                    onSelected: (_) {
                      lib.setOption(
                          'ui.viewMode', mode.$1 == 'list' ? 'list' : 'grid');
                      lib.setOption(
                          'ui.display', mode.$1 == 'cover' ? 'cover' : 'grid');
                      panoramaCover = mode.$1 == 'panorama';
                      if (mode.$1 == 'compact' || mode.$1 == 'comfortable') {
                        lib.setOption('ui.density', mode.$1);
                      }
                      s.update();
                    }),
            ]),
            for (final (key, label, fallback) in const [
              ('local', '显示本地角标', true),
              ('lang', '显示语言角标', false),
              ('categoryTags', '显示分类标签', false),
              ('quickRead', '显示快捷阅读按钮', true),
              ('itemCount', '显示分类数量', true)
            ])
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label),
                  value: _displayFlag(key, fallback),
                  onChanged: (v) {
                    lib.setOption('ui.$key', v ? '1' : '0');
                    s.update();
                  }),
            SwitchListTile(
                title: const Text('纯封面模式'),
                value: lib.option('ui.display') == 'cover',
                onChanged: (v) {
                  lib.setOption('ui.display', v ? 'cover' : 'grid');
                  s.update();
                }),
            if (XboxGamepadService.instance.console.value)
              PadStepperRow(
                title: '网格列数',
                valueLabel: gridColumns == 0 ? '自动' : '$gridColumns 列',
                progress: gridColumns.clamp(0, 10) / 10.0,
                onDecrement: gridColumns > 0
                    ? () {
                        gridColumns = (gridColumns - 1).clamp(0, 10);
                        s.update();
                      }
                    : null,
                onIncrement: gridColumns < 10
                    ? () {
                        gridColumns = (gridColumns + 1).clamp(0, 10);
                        s.update();
                      }
                    : null,
              )
            else
              Row(children: [
                const Text('网格列数'),
                Expanded(
                  child: Slider(
                    value: gridColumns.clamp(0, 10).toDouble(),
                    min: 0,
                    max: 10,
                    divisions: 10,
                    label: gridColumns == 0 ? '自动' : '$gridColumns 列',
                    onChanged: (v) {
                      gridColumns = v.round();
                      s.update();
                    },
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    gridColumns == 0 ? '自动' : '$gridColumns 列',
                    textAlign: TextAlign.end,
                  ),
                ),
              ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('全景封面'),
              subtitle: const Text('使用更宽的封面比例展示书架卡片'),
              value: panoramaCover,
              onChanged: (v) {
                panoramaCover = v;
                s.update();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('显示未读角标'),
              value: showUnreadBadge,
              onChanged: (v) {
                showUnreadBadge = v;
                s.update();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('显示已下载角标'),
              value: showDownloadedBadge,
              onChanged: (v) {
                showDownloadedBadge = v;
                s.update();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('显示图源角标'),
              value: showSourceBadge,
              onChanged: (v) {
                showSourceBadge = v;
                s.update();
              },
            ),
          ],
        ];
      },
      anchor: _filterAnchor,
      tabs: const ['筛选', '排序', '显示', '分组'],
      footer: (s) {
        void reset() {
          category = null;
          includeCategories.clear();
          excludeCategories.clear();
          groupBy = 'none';
          origin = null;
          flags.clear();
          order = '新增';
          sortAscending = false;
          for (final key in [
            'local',
            'lang',
            'categoryTags',
            'quickRead',
            'itemCount',
            'viewMode',
            'density'
          ]) {
            lib.setOption(
                'ui.$key',
                switch (key) {
                  'viewMode' => 'grid',
                  'density' => 'standard',
                  'lang' || 'categoryTags' => '0',
                  _ => '1'
                });
          }
          gridColumns = 0;
          lib.setOption('ui.display', 'grid');
          panoramaCover = false;
          showUnreadBadge = true;
          showDownloadedBadge = true;
          showSourceBadge = false;
          s.update();
        }
        final console = XboxGamepadService.instance.console.value;
        final cs = Theme.of(context).colorScheme;
        Widget action(String label, VoidCallback onTap, bool primary) =>
            AppInteractiveButton(
              onPressed: onTap,
              radius: 13,
              child: Container(
                constraints: BoxConstraints(minHeight: console ? 48 : 42),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: primary ? cs.primary : cs.onSurface.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Text(label, style: TextStyle(
                  fontSize: console ? 16 : 14, fontWeight: FontWeight.w600,
                  color: primary ? cs.onPrimary : cs.onSurface,
                )),
              ),
            );
        return Row(children: [
          Expanded(flex: 2, child: action('重置', reset, false)),
          const SizedBox(width: 12),
          Expanded(flex: 3, child: action('查看书架', s.close, true)),
        ]);
      });

  Future<void> account(String key, String name) async {
    var address = lib.option(key),
        user = lib.option('${key}User'),
        folder = key == 'dav' ? lib.davFolder : '',
        pass = '';
    var obscurePassword = true;
    await panel(name, (s) {
      String? previewTarget;
      if (key == 'dav' && address.trim().isNotEmpty) {
        try {
          previewTarget = lib
              .resolveDavFolderUri(baseUrl: address.trim(), folder: folder)
              .toString();
        } catch (e) {
          previewTarget = '路径无效：$e';
        }
      }
      return [
        Text(key == 'dav'
            ? '填写 WebDAV 服务器 HTTPS 根地址，并可选填写相对数据文件夹。同步在线收藏、分类、书签和进度。同步文件为明文，仅使用可信的私有目录。'
            : '使用 KOReader 进度同步服务，按本地 CBZ / ZIP 的文件名或文件内容 MD5 匹配章节。'),
        TextFormField(
            initialValue: address,
            decoration: InputDecoration(
                labelText: '服务地址',
                hintText: key == 'dav' ? 'https://dav.example.com/dav' : null),
            onChanged: (v) {
              address = v.trim();
              s.update();
            }),
        if (key == 'dav') ...[
          TextFormField(
              initialValue: folder,
              decoration: const InputDecoration(
                labelText: '数据文件夹（可选相对路径）',
                hintText: '例如 Yomihime（留空直接使用服务器地址）',
              ),
              onChanged: (v) {
                folder = v;
                s.update();
              }),
          if (previewTarget != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '目标目录：$previewTarget',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
        TextFormField(
            initialValue: user,
            decoration: const InputDecoration(labelText: '用户名'),
            onChanged: (v) => user = v.trim()),
        TextFormField(
            obscureText: obscurePassword,
            decoration: InputDecoration(
              labelText: '密码',
              helperText: '地址和用户名未变时，留空保留原密码',
              suffixIcon: IconButton(
                tooltip: obscurePassword ? '显示密码' : '隐藏密码',
                icon: Icon(
                  obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
                onPressed: () {
                  obscurePassword = !obscurePassword;
                  s.update();
                },
              ),
            ),
            onChanged: (v) => pass = v),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: () => s.work(() async {
                  lib.configure(
                    key,
                    address,
                    user,
                    pass,
                    folder: key == 'dav' ? folder : null,
                  );
                  s.close();
                  return null;
                }),
            child: const Text('保存')),
        TextButton(
            onPressed: () => s.work(() async {
                  lib.configure(
                    key,
                    '',
                    '',
                    '',
                    folder: key == 'dav' ? '' : null,
                  );
                  s.close();
                  return null;
                }),
            child: const Text('移除配置'))
      ];
    });
  }

  Future<({bool mergeExisting, bool importNotes, bool importTracks})?>
      _showLegacyDavPreviewDialog(JsonMap preview) async {
    if (!mounted) return null;
    final total = (preview['total'] as num?)?.toInt() ?? 0;
    final newBooks = (preview['newBooks'] as num?)?.toInt() ?? 0;
    final existingBooks = (preview['existingBooks'] as num?)?.toInt() ?? 0;
    final notesCount = (preview['notesCount'] as num?)?.toInt() ?? 0;
    final tracksCount = (preview['tracksCount'] as num?)?.toInt() ?? 0;
    final conflicts = (preview['conflicts'] as List? ?? const [])
        .whereType<JsonMap>()
        .toList();
    final skippedFields = (preview['skippedFields'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final skippedReasons = (preview['skippedReasons'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final scheme = Theme.of(context).colorScheme;
    var mergeExisting = false;
    var importNotes = true;
    var importTracks = true;
    return showDialog<
        ({bool mergeExisting, bool importNotes, bool importTracks})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('预览旧版 WebDAV 迁移'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '迁移前会自动创建本地备份，且不会修改或删除远端 yomihime_sync.tachibk',
                      style: TextStyle(color: scheme.onSecondaryContainer),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(label: Text('总计：$total')),
                      Chip(label: Text('将新增：$newBooks')),
                      Chip(label: Text('本地已存在：$existingBooks')),
                      Chip(label: Text('含备注：$notesCount')),
                      Chip(label: Text('含追踪：$tracksCount')),
                      if (conflicts.isNotEmpty)
                        Chip(
                          label: Text(
                            mergeExisting
                                ? '将合并：${conflicts.length}'
                                : '冲突跳过：${conflicts.length}',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (XboxGamepadService.instance.console.value) ...[
                    PadSwitchRow(
                      title: '合并已有作品（不覆盖现有备注/追踪）',
                      value: mergeExisting,
                      onChanged: (v) =>
                          setDialogState(() => mergeExisting = v),
                    ),
                    PadSwitchRow(
                      title: '导入备注',
                      value: importNotes,
                      onChanged: (v) => setDialogState(() => importNotes = v),
                    ),
                    PadSwitchRow(
                      title: '导入追踪绑定',
                      value: importTracks,
                      onChanged: (v) => setDialogState(() => importTracks = v),
                    ),
                  ] else ...[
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
                  ],
                  if (skippedFields.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text('不迁移 / 跳过字段',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final field in skippedFields)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(_syncFieldLabel(field)),
                          ),
                      ],
                    ),
                  ],
                  if (skippedReasons.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('预计跳过说明（${skippedReasons.length}）',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final reason in skippedReasons)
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
                  if (conflicts.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('冲突列表（共 ${conflicts.length} 项）',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    for (final c in conflicts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '• ${c['title'] ?? ''}（图源 ${c['source'] ?? ''}）：${c['reason'] ?? '本地已存在，可选择合并或跳过'}',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: XboxGamepadService.instance.console.value
              ? [
                  _padDialogBtn(
                    ctx,
                    label: '取消',
                    onTap: () => Navigator.pop(ctx),
                  ),
                  _padDialogBtn(
                    ctx,
                    label: '确认迁移',
                    primary: true,
                    preferred: true,
                    onTap: () => Navigator.pop(ctx, (
                      mergeExisting: mergeExisting,
                      importNotes: importNotes,
                      importTracks: importTracks,
                    )),
                  ),
                ]
              : [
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
                    child: const Text('确认迁移'),
                  ),
                ],
        ),
      ),
    );
  }

  Future<void> _showLegacyDavResultDialog(JsonMap result) async {
    if (!mounted) return;
    final backupPath = (result['backupPath'] ?? '').toString();
    final added = (result['added'] as num?)?.toInt() ?? 0;
    final merged = (result['merged'] as num?)?.toInt() ?? 0;
    final skipped = (result['skipped'] as num?)?.toInt() ?? 0;
    final notesRestored = (result['notesRestored'] as num?)?.toInt() ?? 0;
    final tracksRestored = (result['tracksRestored'] as num?)?.toInt() ?? 0;
    final skippedReasons = (result['skippedReasons'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('旧版 WebDAV 迁移结果'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('新增：$added')),
                    Chip(label: Text('合并：$merged')),
                    Chip(label: Text('跳过：$skipped')),
                    Chip(label: Text('恢复备注：$notesRestored')),
                    Chip(label: Text('恢复追踪：$tracksRestored')),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('迁移前本地备份路径',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                SelectableText(
                  backupPath.isEmpty ? '无' : backupPath,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                if (skippedReasons.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('跳过 / 保留说明（${skippedReasons.length}）',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final reason in skippedReasons)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text('• $reason',
                                  style: Theme.of(ctx).textTheme.bodySmall),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: XboxGamepadService.instance.console.value
            ? [
                _padDialogBtn(
                  ctx,
                  label: '确定',
                  primary: true,
                  preferred: true,
                  onTap: () => Navigator.pop(ctx),
                ),
              ]
            : [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('确定'),
                ),
              ],
      ),
    );
  }

  Future<void> _showMergeReportDialog(MergeReport report) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('JSON 备份合并摘要'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(label: Text('新增：${report.added}')),
                    Chip(label: Text('更新：${report.updated}')),
                    Chip(label: Text('恢复收藏：${report.restoredFavorites}')),
                    Chip(label: Text('跳过：${report.skipped}')),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('已恢复 / 合并字段',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                if (report.restoredFields.isEmpty)
                  Text('无字段变更', style: Theme.of(ctx).textTheme.bodySmall)
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final field in report.restoredFields)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(_syncFieldLabel(field)),
                        ),
                    ],
                  ),
                if (report.skippedReasons.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('跳过与保留原因（${report.skippedReasons.length}）',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final reason in report.skippedReasons)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $reason',
                          style: Theme.of(ctx).textTheme.bodySmall),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: XboxGamepadService.instance.console.value
            ? [
                _padDialogBtn(
                  ctx,
                  label: '确定',
                  primary: true,
                  preferred: true,
                  onTap: () => Navigator.pop(ctx),
                ),
              ]
            : [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('确定'),
                ),
              ],
      ),
    );
  }

  Future<void> services([String? section]) {
    var davPushing = false;
    var davProgress = 0.0;
    var davStage = '';
    JsonMap? legacyDavInfo;
    var restoreFavorites = false;
    var manualRestore = false;
    Future<int> runDavWithProgress(
      _PanelState s, {
      bool forceOverwrite = false,
      bool restoreOnly = false,
    }) async {
      davPushing = true;
      davProgress = 0.0;
      davStage = '准备中';
      s.update();
      try {
        return await lib.syncDav(
          forceOverwrite: forceOverwrite,
          restoreOnly: restoreOnly,
          onProgress: (progress, stage) {
            davProgress = progress.clamp(0.0, 1.0);
            davStage = switch (stage) {
              'backing up' => '正在备份本机数据…',
              'downloading' =>
                forceOverwrite ? '正在检查远端文件…' : '正在读取远端文件…',
              'merging' => forceOverwrite
                  ? '正在准备覆盖载荷…'
                  : restoreOnly
                      ? '正在合并远端数据（只读恢复）…'
                      : '正在合并书架数据…',
              'uploading' =>
                forceOverwrite ? '正在上传覆盖远端…' : '正在上传同步文件…',
              'done' => '已完成',
              _ => stage,
            };
            s.update();
          },
        );
      } finally {
        davPushing = false;
        davProgress = 0.0;
        davStage = '';
        s.update();
      }
    }

    String davSubtitle() {
      if (lib.option('dav').isEmpty) return '未配置';
      try {
        return lib.resolveDavFolderUri().toString();
      } catch (_) {
        return lib.option('dav');
      }
    }

    return panel(
        section ?? '同步、备份与定时任务',
        (s) {
          final isConsole = XboxGamepadService.instance.console.value;
          Widget actionRow({
            required String title,
            String? subtitle,
            IconData? icon,
            String? trailingText,
            Widget? pcTrailing,
            bool destructive = false,
            required VoidCallback onTap,
          }) {
            if (isConsole) {
              return PadActionRow(
                title: title,
                subtitle: subtitle,
                icon: icon,
                trailingText: trailingText,
                destructive: destructive,
                onTap: onTap,
              );
            }
            return ListTile(
              leading: icon != null ? Icon(icon) : null,
              title: Text(title),
              subtitle: subtitle != null ? Text(subtitle) : null,
              trailing: pcTrailing ??
                  (trailingText != null ? Text(trailingText) : null),
              onTap: onTap,
            );
          }

          Widget switchRow({
            required String title,
            String? subtitle,
            IconData? icon,
            required bool value,
            required ValueChanged<bool> onChanged,
            bool checkbox = false,
          }) {
            if (isConsole) {
              return PadSwitchRow(
                title: title,
                subtitle: subtitle,
                icon: icon,
                value: value,
                onChanged: onChanged,
              );
            }
            if (checkbox) {
              return CheckboxListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(title),
                value: value,
                onChanged: (v) => onChanged(v ?? false),
              );
            }
            return SwitchListTile(
              title: Text(title),
              subtitle: subtitle != null ? Text(subtitle) : null,
              value: value,
              onChanged: onChanged,
            );
          }

          return [
              if (section == null || section == 'WebDAV') ...[
                _heading('在线书架'),
                actionRow(
                    title: 'WebDAV 设置',
                    subtitle: davSubtitle(),
                    onTap: () => account('dav', 'WebDAV')),
                actionRow(
                    title: '测试 WebDAV 连接',
                    subtitle: '检查服务连通性与远端目录权限（缺失时自动创建相对数据目录）',
                    icon: Icons.network_check_outlined,
                    onTap: () =>
                        s.work(() async => await lib.testDavConnection())),
                actionRow(
                    title: '合并并同步',
                    subtitle: [
                      '上次成功 · ${lib.option("lastDav", "暂无")}',
                      if (lib.option("lastDavAttempt").isNotEmpty)
                        '最近尝试 · ${lib.option("lastDavAttempt")}',
                      if (lib.option("lastDavError").isNotEmpty)
                        '最近失败 · ${lib.option("lastDavError")}',
                      if (lib.option("lastDavSkew").isNotEmpty)
                        lib.option("lastDavSkew"),
                    ].join('\n'),
                    icon: Icons.cloud_sync_outlined,
                    onTap: () => s.work(() async {
                          if (!await confirm('同步在线书架？',
                              '先备份本机资料，再合并远端书籍和分类，保留较新的阅读进度。不会上传插件、账号或下载文件。')) {
                            return null;
                          }
                          final count = await runDavWithProgress(s);
                          return '同步完成，读取远端 $count 本';
                        })),
                actionRow(
                    title: '从云端恢复',
                    subtitle: '先备份本机书架，再合并远端数据，不上传本机内容',
                    icon: Icons.cloud_download_outlined,
                    onTap: () => s.work(() async {
                          if (!await confirm(
                              '从云端恢复？', '将远端在线书架与本地合并，保留较新的进度。')) {
                            return null;
                          }
                          final count =
                              await runDavWithProgress(s, restoreOnly: true);
                          return '已从远端恢复 $count 本';
                        })),
                actionRow(
                    title: '强制覆盖远端',
                    subtitle: '跳过合并，直接使用本机在线书架覆盖 WebDAV 远端文件',
                    icon: Icons.cloud_upload_outlined,
                    destructive: true,
                    onTap: () => s.work(() async {
                          if (!await confirm(
                            '强制覆盖远端 WebDAV？',
                            '将忽略远端记录并用本机当前在线书架直接覆盖远端文件，此操作不可撤销。',
                          )) {
                            return null;
                          }
                          await runDavWithProgress(s, forceOverwrite: true);
                          return '已强制覆盖远端 WebDAV 文件';
                        })),
                switchRow(
                  title: '显示同步进度',
                  subtitle: '关闭后仅隐藏进度条显示，不影响同步与备份',
                  value: lib.showDavProgress,
                  onChanged: (v) {
                    lib.setShowDavProgress(v);
                    s.update();
                  },
                ),
                if (davPushing && lib.showDavProgress)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('$davStage ${(davProgress * 100).round()}%',
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(value: davProgress),
                      ],
                    ),
                  ),
              ],
              if (section == null || section == '旧版同步迁移') ...[
                actionRow(
                    title: '检测旧版 WebDAV 同步文件',
                    subtitle: '检查远端是否存在旧版 yomihime_sync.tachibk',
                    icon: Icons.find_in_page_outlined,
                    onTap: () => s.work(() async {
                          final info = await lib.detectLegacyDavSync();
                          legacyDavInfo = info;
                          s.update();
                          if (info == null) {
                            return '未检测到旧版 WebDAV 同步文件 yomihime_sync.tachibk';
                          }
                          return '已检测到旧版同步文件 yomihime_sync.tachibk';
                        })),
                if (legacyDavInfo != null)
                  Builder(builder: (ctx) {
                    final info = legacyDavInfo!;
                    final scheme = Theme.of(ctx).colorScheme;
                    final sizeText =
                        _formatByteSize((info['size'] as num?)?.toInt());
                    final etagText = (info['etag'] as String?)?.trim();
                    final lastModText =
                        (info['lastModified'] as String?)?.trim();
                    void openPreview() => s.work(() async {
                          final preview = await lib.previewLegacyDavMigration();
                          final plan = preview['plan'] as BackupImportPlan?;
                          try {
                            final opts =
                                await _showLegacyDavPreviewDialog(preview);
                            if (opts == null) return null;
                            final result = await lib.migrateLegacyDavSync(
                              confirmed: true,
                              plan: plan,
                              mergeExisting: opts.mergeExisting,
                              importNotes: opts.importNotes,
                              importTracks: opts.importTracks,
                            );
                            await _showLegacyDavResultDialog(result);
                            final added =
                                (result['added'] as num?)?.toInt() ?? 0;
                            final merged =
                                (result['merged'] as num?)?.toInt() ?? 0;
                            final skipped =
                                (result['skipped'] as num?)?.toInt() ?? 0;
                            final notesRestored =
                                (result['notesRestored'] as num?)?.toInt() ?? 0;
                            final tracksRestored =
                                (result['tracksRestored'] as num?)?.toInt() ??
                                    0;
                            return '旧版迁移完成：新增 $added 本，合并 $merged 本，跳过 $skipped 项（恢复备注 $notesRestored 条，追踪 $tracksRestored 条）';
                          } finally {
                            await plan?.dispose();
                          }
                        });
                    return Container(
                      margin: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.info_outline,
                                  size: 18, color: scheme.primary),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  '检测到旧版同步文件 yomihime_sync.tachibk',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '大小：$sizeText · ETag：${(etagText == null || etagText.isEmpty) ? '无' : etagText}\n最后修改：${(lastModText == null || lastModText.isEmpty) ? '未知' : lastModText}',
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: isConsole
                                ? _padDialogBtn(
                                    ctx,
                                    label: '预览旧版迁移',
                                    icon: Icons.preview_outlined,
                                    primary: true,
                                    onTap: openPreview,
                                  )
                                : FilledButton.tonalIcon(
                                    icon: const Icon(Icons.preview_outlined),
                                    label: const Text('预览旧版迁移'),
                                    onPressed: openPreview,
                                  ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
              if (section == null || section == '备份与还原') ...[
                actionRow(
                    title: '备份在线书架',
                    subtitle: p.join(lib.home.path, 'backups'),
                    icon: Icons.save_alt,
                    onTap: () => s
                        .work(() async => '已保存到 ${(await lib.backup()).path}')),
                actionRow(
                    title: '导出旧版兼容备份 (.tachibk)',
                    subtitle: p.join(lib.home.path, 'backups'),
                    icon: Icons.archive_outlined,
                    onTap: () => s.work(() async {
                          final path = p.join(lib.home.path, 'backups',
                              'yomihime-${DateTime.now().microsecondsSinceEpoch}.tachibk');
                          await Directory(p.dirname(path))
                              .create(recursive: true);
                          final count = await lib.exportTachibk(path);
                          return '已导出 $count 本到 $path';
                        })),
                actionRow(
                    title: '导出书架列表 (CSV)',
                    subtitle: '原版 8 字段，另存为 CSV，自动排除锁定隐藏分类',
                    icon: Icons.table_chart_outlined,
                    onTap: () => s.work(() async {
                          final exported = await _exportLibraryList(
                            'csv',
                            showNotice: false,
                          );
                          return exported == null ? null : '已导出到 $exported';
                        })),
                actionRow(
                    title: '导出书架列表 (JSON)',
                    subtitle: '原版 8 字段 JSON 数组，另存为 JSON，自动排除锁定隐藏分类',
                    icon: Icons.data_object_outlined,
                    onTap: () => s.work(() async {
                          final exported = await _exportLibraryList(
                            'json',
                            showNotice: false,
                          );
                          return exported == null ? null : '已导出到 $exported';
                        })),
                actionRow(
                    title: '合并内置版 JSON 备份',
                    subtitle: '选择 JSON 快照并按下方恢复选项合并',
                    icon: Icons.restore,
                    onTap: () => s.work(() async {
                          final path = await pickFileAdaptive(
                            context,
                            title: '选择内置版 JSON 备份',
                          );
                          if (path == null ||
                              !mounted ||
                              !await confirm('合并所选备份？', '会先保存现有在线书架快照。')) {
                            return null;
                          }
                          final file = File(path);
                          if (await file.length() > 48 * 1024 * 1024) {
                            throw const FormatException('文件过大');
                          }
                          final data =
                              jsonDecode(await file.readAsString()) as JsonMap;
                          await lib.backup();
                          final report = lib.mergeDetailed(
                            data,
                            restoreFavorites: restoreFavorites,
                            manualRestore: manualRestore,
                          );
                          await _showMergeReportDialog(report);
                          return '已合并：新增 ${report.added}、更新 ${report.updated}、恢复收藏 ${report.restoredFavorites}、跳过 ${report.skipped}';
                        })),
                switchRow(
                    title: '恢复已取消收藏的作品',
                    value: restoreFavorites,
                    checkbox: true,
                    onChanged: (v) {
                      restoreFavorites = v;
                      s.update();
                    }),
                switchRow(
                    title: '手动恢复已清空的旧历史',
                    value: manualRestore,
                    checkbox: true,
                    onChanged: (v) {
                      manualRestore = v;
                      s.update();
                    }),
              ],
              if (section == null || section == 'KOReader') ...[
                _heading('进度服务'),
                actionRow(
                    title: 'KOReader 同步设置',
                    subtitle:
                        '本地压缩包 · ${lib.koChecksumMode == 'content' ? '文件内容 MD5' : '文件名'}模式',
                    onTap: () => account('ko', 'KOReader')),
                for (final forward in [true, false])
                  _choice(
                      forward ? '远端进度较新时' : '远端进度较旧时',
                      const ['每次询问', '保留本地', '使用远端', '关闭'],
                      switch (forward ? lib.koPolicy : lib.koBackwardPolicy) {
                        'keep_local' => '保留本地',
                        'use_remote' => '使用远端',
                        'disabled' => '关闭',
                        _ => '每次询问'
                      }, (value) {
                    final mode = switch (value) {
                      '保留本地' => 'keep_local',
                      '使用远端' => 'use_remote',
                      '关闭' => 'disabled',
                      _ => 'ask'
                    };
                    if (forward) {
                      lib.setKoPolicy(mode);
                    } else {
                      lib.setKoBackwardPolicy(mode);
                    }
                    s.update();
                  }),
                _choice(
                  'KOReader 校验模式',
                  const ['文件名', '文件内容 (MD5)'],
                  lib.koChecksumMode == 'content' ? '文件内容 (MD5)' : '文件名',
                  (v) {
                    lib.setKoChecksumMode(
                        v == '文件内容 (MD5)' ? 'content' : 'filename');
                    s.update();
                  },
                ),
                switchRow(
                    title: '按阅读比例计算容差',
                    subtitle: '当前容差 ${lib.koToleranceLabel}',
                    value: lib.koPercentageTolerance != null,
                    onChanged: (v) {
                      lib.setKoPercentageTolerance(v ? 0.05 : null);
                      s.update();
                    }),
                if (lib.koPercentageTolerance != null)
                  actionRow(
                      title: '进度容差比例（0–1）',
                      trailingText: lib.koToleranceLabel,
                      onTap: () => s.work(() async {
                            final input = await prompt('进度容差比例',
                                initial: '${lib.koPercentageTolerance}',
                                help: '例如 0.05 表示 5%');
                            if (input == null) return null;
                            final value = double.tryParse(input.trim());
                            if (value == null ||
                                !value.isFinite ||
                                value < 0 ||
                                value > 1) {
                              return '容差须在 0 到 1 之间';
                            }
                            lib.setKoPercentageTolerance(value);
                            return null;
                          }))
                else if (isConsole)
                  PadStepperRow(
                    title: 'KOReader 容差页数',
                    valueLabel: '${lib.koTolerance} 页',
                    progress: lib.koTolerance.clamp(0, 50) / 50.0,
                    onDecrement: lib.koTolerance > 0
                        ? () {
                            lib.setKoTolerance(lib.koTolerance - 1);
                            s.update();
                          }
                        : null,
                    onIncrement: lib.koTolerance < 50
                        ? () {
                            lib.setKoTolerance(lib.koTolerance + 1);
                            s.update();
                          }
                        : null,
                  )
                else
                  Row(children: [
                    const Text('KOReader 容差页数'),
                    Expanded(
                      child: Slider(
                        value: lib.koTolerance.toDouble(),
                        min: 0,
                        max: 50,
                        divisions: 50,
                        label: '${lib.koTolerance} 页',
                        onChanged: (v) {
                          lib.setKoTolerance(v.round());
                          s.update();
                        },
                      ),
                    ),
                    SizedBox(
                      width: 52,
                      child: Text('${lib.koTolerance} 页',
                          textAlign: TextAlign.end),
                    ),
                  ]),
              ],
              if (section == null || section == '追踪器') ...[
                _heading('追踪器账号配置（共 ${kTrackerServices.length} 项）'),
                for (final svc in kTrackerServices)
                  Builder(builder: (_) {
                    final st = lib.trackerAccountStatus(svc);
                    final state = st['state'] as String? ?? 'unconfigured';
                    final user = (st['username'] as String? ?? '').trim();
                    final err = (st['error'] as String? ?? '').trim();
                    final statusText = switch (state) {
                      'loggedIn' =>
                        user.isEmpty ? '已登录' : '已登录 · $user',
                      'unverified' => '已配置凭据（待验证）',
                      'expired' => '令牌已过期，请重新登录',
                      'networkError' =>
                        err.isEmpty ? '网络错误，暂无法验证' : '网络错误 · $err',
                      _ => '未配置',
                    };
                    if (isConsole) {
                      return PadActionRow(
                        title: trackerLabel(svc),
                        subtitle: statusText,
                        icon: Icons.sync_rounded,
                        onTap: () => _openTrackerAccountPanel(s, svc),
                      );
                    }
                    return ListTile(
                      title: Text(trackerLabel(svc)),
                      subtitle: Text(statusText),
                      trailing: IconButton(
                        tooltip: '打开 ${trackerLabel(svc)} 授权页',
                        icon: const Icon(Icons.open_in_new),
                        onPressed: () =>
                            _openExternalUrl(lib.trackerOAuthUrl(svc), state: s),
                      ),
                      onTap: () => _openTrackerAccountPanel(s, svc),
                    );
                  }),
              ],
              if (section == null || section == '下载与更新') ...[
                _heading('网络与图源请求'),
                actionRow(
                    title: '自定义全局 User-Agent',
                    subtitle: lib.customUserAgent.isEmpty
                        ? '使用图源默认 UA'
                        : lib.customUserAgent,
                    icon: Icons.language_outlined,
                    onTap: () => s.work(() async {
                          final val = await prompt('自定义全局 User-Agent',
                              initial: lib.customUserAgent,
                              help: '留空将恢复使用图源默认 UA');
                          if (val != null) {
                            lib.setCustomUserAgent(val,
                                force: lib.forceUserAgent);
                            await prefs.setCustomUserAgent(lib.customUserAgent);
                            return val.isEmpty
                                ? '已恢复使用图源默认 UA'
                                : '已保存自定义 User-Agent';
                          }
                          return null;
                        })),
                switchRow(
                    title: '强制覆盖插件自带 UA',
                    subtitle: '忽略图源插件自定义请求头中的 User-Agent',
                    value: lib.forceUserAgent,
                    onChanged: (v) {
                      lib.setCustomUserAgent(lib.customUserAgent, force: v);
                      prefs.setForceOverrideUserAgent(v);
                      s.update();
                    }),
                switchRow(
                    title: '保守请求限速',
                    subtitle: '降低对在线图源的并发与频率以减少限流或封禁风险',
                    value: lib.conservativeRequests,
                    onChanged: (v) {
                      lib.setConservativeRequests(v);
                      prefs.setCloudflarePolicy(conservativeMode: v);
                      s.update();
                    }),
                _heading('更新策略'),
                for (final (key, label) in const [
                  ('excludeUnread', '更新时排除有未读章节的漫画'),
                  ('excludeNotStarted', '更新时排除尚未开始阅读的漫画'),
                  ('excludeCompleted', '更新时排除已完结的漫画'),
                  ('autoDownload', '自动下载新章节'),
                  ('skipUnread', '自动下载时跳过已有未读章节的漫画'),
                  ('ignoreReuploads', '自动下载时忽略重新上传的章节')
                ])
                  switchRow(
                      title: label,
                      value: lib.updatePreference(key),
                      onChanged: (v) {
                        lib.setOption('updates.$key', v ? '1' : '0');
                        s.update();
                      }),
                _choice(
                    '每次自动下载的新章节上限（每部，0 为不限）',
                    const ['0', '1', '2', '3', '5', '10', '20', '50'],
                    lib.option('updates.limit', '0'), (v) {
                  lib.setOption('updates.limit', v);
                  s.update();
                }),
                actionRow(
                    title: '定时任务',
                    onTap: () => services('定时任务'),
                    pcTrailing: const Icon(Icons.chevron_right)),
                _heading('离线下载、存储与通知'),
                actionRow(
                    title: '打开下载目录',
                    icon: Icons.folder_open,
                    onTap: () => s.work(() async {
                          final dir = Directory(lib.customDownloadDir.isEmpty
                              ? p.join(lib.home.path, 'offline')
                              : lib.customDownloadDir);
                          if (!await dir.exists()) return '下载目录尚未创建';
                          return await openClassicDirectory(dir);
                        })),
                actionRow(
                  icon: Icons.folder_outlined,
                  title: '自定义下载目录',
                  subtitle: lib.customDownloadDir.isEmpty
                      ? '默认目录：${p.join(lib.home.path, 'offline')}'
                      : lib.customDownloadDir,
                  pcTrailing: lib.customDownloadDir.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '恢复默认目录',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            lib.setCustomDownloadDir('');
                            s.update();
                          },
                        ),
                  onTap: () => s.work(() async {
                    final dir = await pickDirectoryAdaptive(
                      context,
                      title: '选择自定义下载目录',
                      initialDirectory: lib.customDownloadDir.isEmpty
                          ? null
                          : lib.customDownloadDir,
                    );
                    if (dir == null || dir.trim().isEmpty) return null;
                    final trimmed = dir.trim();
                    lib.setCustomDownloadDir(trimmed);
                    return '下载目录已更新为 $trimmed';
                  }),
                ),
                if (isConsole && lib.customDownloadDir.isNotEmpty)
                  PadActionRow(
                    icon: Icons.restart_alt_rounded,
                    title: '恢复默认下载目录',
                    onTap: () {
                      lib.setCustomDownloadDir('');
                      s.update();
                    },
                  ),
                actionRow(
                  title: '下载路径模板',
                  subtitle: prefs.downloadPathTemplate.isEmpty
                      ? '使用下方文件夹规则'
                      : prefs.downloadPathTemplate,
                  onTap: () => s.work(() async {
                    final template = await prompt('下载路径模板',
                        initial: prefs.downloadPathTemplate,
                        help:
                            '例如 {source}/{manga}/{scanlatorPrefix}{chapter}，留空恢复默认');
                    if (template == null) return null;
                    await prefs.setDownloadPathPolicy(
                        pathTemplate: template.trim());
                    return '已更新路径规则，现有章节保持原位';
                  }),
                ),
                if (prefs.downloadPathTemplate.isEmpty) ...[
                  switchRow(
                      title: '按图源创建子文件夹',
                      value: prefs.downloadCreateSourceFolder,
                      onChanged: (v) async {
                        await prefs.setDownloadPathPolicy(
                            createSourceFolder: v);
                        s.update();
                      }),
                  switchRow(
                      title: '按漫画名创建子文件夹',
                      value: prefs.downloadCreateMangaFolder,
                      onChanged: (v) async {
                        await prefs.setDownloadPathPolicy(createMangaFolder: v);
                        s.update();
                      }),
                ],
                switchRow(
                    title: '下载保存为 CBZ 压缩包',
                    subtitle: '新下载的离线章节打包为单个 CBZ 文件',
                    value: lib.downloadAsCbz,
                    onChanged: (v) {
                      lib.setDownloadAsCbz(v);
                      s.update();
                    }),
                switchRow(
                    title: '嵌入 ComicInfo.xml 元数据',
                    subtitle: '在 CBZ 压缩包中写入作品标题、作者、简介与页数',
                    value: lib.embedComicInfo,
                    onChanged: (v) {
                      lib.setEmbedComicInfo(v);
                      s.update();
                    }),
                if (isConsole)
                  PadActionRow(
                    title: '同时下载的章节数',
                    subtitle: '图源请求按插件顺序执行，解码和写盘可以并行',
                    trailingText: '${lib.downloadConcurrency}',
                    onTap: () async {
                      final picked = await showPadChoiceDialog<int>(
                        context: context,
                        title: '同时下载的章节数',
                        options: [
                          for (var i = 1; i <= 4; i++)
                            (value: i, label: '$i', subtitle: null),
                        ],
                        current: lib.downloadConcurrency,
                      );
                      if (picked != null) {
                        lib.setDownloadConcurrency(picked);
                        s.update();
                      }
                    },
                  )
                else
                  ListTile(
                      title: const Text('同时下载的章节数'),
                      subtitle: const Text('图源请求按插件顺序执行，解码和写盘可以并行'),
                      trailing: DropdownButton<int>(
                        value: lib.downloadConcurrency,
                        items: [
                          for (var i = 1; i <= 4; i++)
                            DropdownMenuItem(value: i, child: Text('$i'))
                        ],
                        onChanged: (n) {
                          if (n != null) lib.setDownloadConcurrency(n);
                          s.update();
                        },
                      )),
                if (isConsole)
                  PadActionRow(
                    title: '每章并发图片线程',
                    subtitle: lib.conservativeRequests
                        ? '保守请求限速已开启，当前生效图片线程将固定限制为 1'
                        : '单章内并发下载图片的线程数（开启保守请求限速时生效线程会限制为 1）',
                    trailingText: '${lib.downloadImageThreads}',
                    onTap: () async {
                      final picked = await showPadChoiceDialog<int>(
                        context: context,
                        title: '每章并发图片线程',
                        options: [
                          for (var i = 1; i <= 8; i++)
                            (value: i, label: '$i', subtitle: null),
                        ],
                        current: lib.downloadImageThreads,
                      );
                      if (picked != null) {
                        lib.setDownloadImageThreads(picked);
                        s.update();
                      }
                    },
                  )
                else
                  ListTile(
                      title: const Text('每章并发图片线程'),
                      subtitle: Text(lib.conservativeRequests
                          ? '保守请求限速已开启，当前生效图片线程将固定限制为 1'
                          : '单章内并发下载图片的线程数（开启保守请求限速时生效线程会限制为 1）'),
                      trailing: DropdownButton<int>(
                        value: lib.downloadImageThreads,
                        items: [
                          for (var i = 1; i <= 8; i++)
                            DropdownMenuItem(value: i, child: Text('$i'))
                        ],
                        onChanged: (n) {
                          if (n != null) lib.setDownloadImageThreads(n);
                          s.update();
                        },
                      )),
                if (LabsConfig.instance.unlocked &&
                    (lib.labsDownloadEnabled ||
                        lib.externalDownloader != null))
                  ListTile(
                    key: const ValueKey('labs-download-active-summary'),
                    dense: true,
                    leading: Icon(
                      lib.externalDownloader != null
                          ? Icons.open_in_new_outlined
                          : Icons.science_outlined,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: const Text('实验性下载配置生效中'),
                    subtitle: Text(
                      [
                        if (lib.labsDownloadEnabled)
                          lib.conservativeRequests
                              ? '当前并发受保守请求限制为 1/1'
                              : '实验性并发：${lib.chapterWorkerLimit} 章节 / ${lib.effectiveGlobalImageConcurrency} 全局图片并发',
                        if (lib.externalDownloader != null)
                          '自定义下载器：${lib.externalDownloader?.label}',
                      ].join(' · '),
                    ),
                  ),
                if (lib.autoDeleteReadOffline ||
                    lib.option('dl.deleteManual') == '1')
                  switchRow(
                      title: '允许自动删除有书签的离线章节',
                      value: lib.option('dl.deleteBookmarked') == '1',
                      onChanged: (v) {
                        lib.setOption('dl.deleteBookmarked', v ? '1' : '0');
                        s.update();
                      }),
                _choice('读完自动删除已下载章节', _retentionLabels,
                    _retentionLabels[lib.retentionMode], (label) {
                  lib.setRetentionMode(_retentionLabels.indexOf(label));
                  s.update();
                }),
                switchRow(
                    title: '手动标记为已读后删除',
                    value: lib.option('dl.deleteManual') == '1',
                    onChanged: (v) {
                      lib.setOption('dl.deleteManual', v ? '1' : '0');
                      s.update();
                    }),
                _choice(
                  '阅读预下载章数',
                  const ['0 章', '1 章', '2 章', '3 章', '5 章'],
                  '${lib.readAheadCount} 章',
                  (v) {
                    final count = int.tryParse(v.split(' ').first) ?? 0;
                    lib.setReadAheadCount(count);
                    s.update();
                  },
                ),
                switchRow(
                    title: '启用 Windows 系统通知',
                    subtitle: '章节更新或下载完成时发送系统通知',
                    value: lib.notifyEnabled,
                    onChanged: (v) {
                      lib.setNotifyEnabled(v);
                      s.update();
                    }),
                switchRow(
                    title: '隐藏通知内容',
                    subtitle: '不在系统通知中显示漫画标题与章节详情',
                    value: SuwayomiService.instance.hideNotificationContent,
                    onChanged: (v) async {
                      await SuwayomiService.instance
                          .setHideNotificationContent(v);
                      s.update();
                    }),
              ],
              if (section == null || section == '定时任务') ...[
                _heading('应用运行期间定时执行'),
                const Text('自动任务默认关闭。开启联网任务后，会按设定频率读写已配置的服务。'),
                for (final task in {
                  'refresh': '刷新收藏',
                  'backup': '本地备份',
                  'plugins': '自动更新已授权仓库的插件',
                  'dav': 'WebDAV 合并与上传',
                  'track': '上报已绑定漫画到追踪服务'
                }.entries)
                  _choice(
                      task.value,
                      (task.key == 'backup' || task.key == 'dav')
                          ? const [
                              '关闭',
                              '1 小时',
                              '6 小时',
                              '12 小时',
                              '24 小时',
                              '72 小时',
                              '168 小时（每周）',
                            ]
                          : const [
                              '关闭',
                              '1 小时',
                              '6 小时',
                              '12 小时',
                              '24 小时',
                              '72 小时',
                            ],
                      switch (lib.option('interval.${task.key}', '0')) {
                        '0' => '关闭',
                        '168' =>
                          (task.key == 'backup' || task.key == 'dav')
                              ? '168 小时（每周）'
                              : '168 小时',
                        final other => '$other 小时',
                      }, (v) {
                    lib.setOption('interval.${task.key}',
                        v == '关闭' ? '0' : v.split(' ').first);
                    s.update();
                  }),
                actionRow(
                    title: '执行已启用的任务',
                    subtitle: lib.option('taskStatus', '尚未运行'),
                    icon: Icons.play_arrow_rounded,
                    onTap: () => s.work(() async {
                          await lib.runTasks(force: true);
                          return lib.option('taskStatus', '请先启用任务');
                        }))
              ]
            ];
        },
        page: section != null);
  }

  Future<void> _openTrackerAccountPanel(_PanelState parent, String svc) async {
    final caps = trackerCapabilities(svc);
    final redirectUri = Uri.parse('http://127.0.0.1:43821/oauth/$svc/callback');
    var clientId = lib.trackerClientId(svc);

    bool active(_PanelState s) =>
        mounted && s.mounted && (!prefs.appLockEnabled || prefs.appUnlocked);

    Future<String?> authorize(_PanelState s, {bool external = false}) async {
      if (!active(s)) return null;
      final previous = lib.option('secret.${trackerSecretKey(svc)}');
      bool current() =>
          active(s) &&
          lib.option('secret.${trackerSecretKey(svc)}') == previous;

      final useImplicit =
          caps.supportsImplicitOAuth && clientId.trim().isNotEmpty;
      final pkce =
          caps.supportsPkce && !useImplicit ? generatePkcePair() : null;
      final oauthState = generateOAuthState();
      final authUri = lib.buildTrackerAuthorizeUri(
        svc,
        clientId: clientId,
        redirectUri: redirectUri,
        state: oauthState,
        codeChallenge: svc == 'mal' ? pkce?.verifier : pkce?.challenge,
        useImplicit: useImplicit,
      );
      if (authUri == null) {
        throw UnsupportedError('${caps.label} 不支持应用内 OAuth 授权');
      }
      Future<String?> inAppCallback() async {
        if (!await isWindowsWebViewAvailable()) {
          throw UnsupportedError('未检测到 WebView2 运行时，请改用系统浏览器或手动令牌');
        }
        final completer = Completer<String?>();
        var handled = false;
        WindowsWebViewWindow? win;
        final timer = Timer(const Duration(minutes: 3), () {
          if (!completer.isCompleted) completer.complete(null);
          if (win != null) unawaited(win.closeWindow());
        });
        try {
          win = await WindowsWebViewWindow.open(
            url: authUri.toString(),
            userDataFolder: p.join(lib.home.path, 'webview', 'tracker_$svc'),
            title: '登录 ${caps.label}',
            onUrlChanged: (url) {
              if (handled || completer.isCompleted) return;
              if (!isTrackerOAuthCallback(url, redirectUri)) return;
              handled = true;
              if (!completer.isCompleted) completer.complete(url);
              if (win != null) unawaited(win.closeWindow());
            },
          );
          unawaited(win.onClose.then((_) {
            if (!completer.isCompleted) completer.complete(null);
          }));
          return await completer.future;
        } finally {
          timer.cancel();
          if (win != null && !win.isClosed) {
            await win.closeWindow();
          }
        }
      }

      final String? callbackUrl;
      if (external) {
        if (!await launchUrl(authUri, mode: LaunchMode.externalApplication)) {
          throw StateError('无法打开系统浏览器');
        }
        if (!current()) return null;
        callbackUrl = await prompt('粘贴本次授权回调地址',
            obscure: true, help: '授权后复制浏览器地址栏中的完整回调地址。回调页可能显示无法连接。');
      } else {
        callbackUrl = await inAppCallback();
      }
      if (callbackUrl == null) return '授权已取消或超时，账号未变更';
      if (!current()) {
        return '授权页面、账号或锁定状态已变化，已放弃回调';
      }
      final parsed = parseOAuthCallback(
        callbackUrl,
        expectedRedirect: redirectUri,
        expectedState: oauthState,
      );
      if (parsed.error != null) {
        throw StateError('${caps.label} 授权被拒绝：${parsed.error}');
      }
      if ((parsed.accessToken != null) != useImplicit) {
        throw const FormatException('回调与本次授权方式不符');
      }
      if (parsed.accessToken != null) {
        lib.setSecret(trackerSecretKey(svc), parsed.accessToken!);
        final status = await lib.verifyTrackerAccount(svc);
        return status['state'] == 'loggedIn'
            ? '${caps.label} 登录成功'
            : '${caps.label} 已保存令牌，但验证未通过';
      }
      await lib.exchangeTrackerAuthCode(
        svc,
        code: parsed.code!,
        clientId: clientId,
        redirectUri: redirectUri,
        codeVerifier: pkce?.verifier,
        stillAuthorized: current,
      );
      final status = await lib.verifyTrackerAccount(svc);
      return status['state'] == 'loggedIn'
          ? '${caps.label} 登录成功'
          : '${caps.label} 令牌已保存（待验证）';
    }

    await panel('${caps.label} 账号与授权', (s) {
      final isConsole = XboxGamepadService.instance.console.value;
      final st = lib.trackerAccountStatus(svc);
      final state = st['state'] as String? ?? 'unconfigured';
      final user = (st['username'] as String? ?? '').trim();
      final err = (st['error'] as String? ?? '').trim();
      final statusDesc = switch (state) {
        'loggedIn' => user.isEmpty ? '已登录' : '已登录（$user）',
        'unverified' => '已保存凭据（未验证）',
        'expired' => '令牌已过期',
        'networkError' => err.isEmpty ? '网络错误' : '网络错误：$err',
        _ => '未配置',
      };
      void doInAppOAuth() => s.work(() async {
            lib.setTrackerClientId(svc, clientId);
            return authorize(s);
          });
      void doExternalOAuth() => s.work(() async {
            lib.setTrackerClientId(svc, clientId);
            return authorize(s, external: true);
          });
      void doPasswordLogin() => s.work(() async {
            final username = await prompt('${caps.label} 用户名 / 邮箱');
            if (username == null || username.trim().isEmpty) return null;
            final password = await prompt(
              '${caps.label} 密码',
              obscure: true,
              help: '仅用于当次换取令牌，绝不保存明文密码',
            );
            if (password == null || password.isEmpty || !active(s)) {
              return null;
            }
            final loggedInUser = await lib.loginTrackerWithPassword(
              svc,
              username: username,
              password: password,
              stillAuthorized: () => active(s),
            );
            return '${caps.label} 登录成功：$loggedInUser';
          });
      void doManualToken() => s.work(() async {
            final token = await prompt(
              '${caps.label} Access Token',
              obscure: true,
              help: '输入访问令牌或含 access_token 的回调地址，留空可取消。',
            );
            if (token == null || token.trim().isEmpty || !active(s)) {
              return null;
            }
            lib.setSecret(trackerSecretKey(svc), trackerTokenFromInput(token));
            final verify = await lib.verifyTrackerAccount(svc);
            return verify['state'] == 'loggedIn'
                ? '令牌已保存并验证通过'
                : '令牌已保存（状态：${verify['state']}）';
          });
      void doVerify() => s.work(() async {
            final res = await lib.verifyTrackerAccount(svc);
            return switch (res['state']) {
              'loggedIn' =>
                '已登录${(res['username'] as String? ?? '').isEmpty ? '' : '：${res['username']}'}',
              'expired' => '令牌已过期，请重新登录',
              'networkError' => '网络错误：${res['error']}',
              'unconfigured' => '未配置凭据',
              _ => '凭据尚未完成验证',
            };
          });
      void doLogout() => s.work(() async {
            final ok = await confirm(
              '退出 ${caps.label}？',
              '将清除本机保存的访问令牌与账号状态，但保留所有漫画追踪绑定。',
            );
            if (!ok) return null;
            lib.logoutTracker(svc);
            return '已退出 ${caps.label}（已保留作品绑定）';
          });
      return [
        Text('当前状态：$statusDesc'),
        const SizedBox(height: 6),
        Text(
          caps.authSetupNote,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 6),
        Text(
          '平台能力：${caps.scoreLabel} · ${caps.supportsDecimalChapters ? '支持小数章节' : '仅整数章节'} · ${caps.supportsReadingDates ? '支持阅读日期' : '无阅读日期'} · ${caps.supportsPrivateTracking ? '支持私密' : '无私密'} · ${caps.remoteDeletionNote}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (caps.supportsAuthCodeExchange || caps.supportsImplicitOAuth) ...[
          const SizedBox(height: 10),
          SelectableText('授权回调地址：$redirectUri'),
          TextFormField(
            initialValue: clientId,
            decoration: const InputDecoration(
              labelText: 'Client ID（自建桌面应用）',
              helperText: '仅保存公开 Client ID，不内置任何私钥',
            ),
            onChanged: (v) => clientId = v.trim(),
          ),
          const SizedBox(height: 8),
          if (isConsole) ...[
            PadActionRow(
              icon: Icons.login,
              title: '应用内 OAuth 登录',
              onTap: doInAppOAuth,
            ),
            PadActionRow(
              icon: Icons.open_in_new,
              title: '打开系统浏览器授权',
              onTap: doExternalOAuth,
            ),
          ] else
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                icon: const Icon(Icons.login),
                label: const Text('应用内 OAuth 登录'),
                onPressed: doInAppOAuth,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new),
                label: const Text('打开系统浏览器授权'),
                onPressed: doExternalOAuth,
              ),
            ]),
        ],
        if (caps.supportsPasswordLogin) ...[
          const SizedBox(height: 10),
          if (isConsole)
            PadActionRow(
              icon: Icons.password_outlined,
              title: '账号密码登录',
              onTap: doPasswordLogin,
            )
          else
            FilledButton.icon(
              icon: const Icon(Icons.password_outlined),
              label: const Text('账号密码登录'),
              onPressed: doPasswordLogin,
            ),
        ],
        const SizedBox(height: 10),
        if (isConsole) ...[
          PadActionRow(
            icon: Icons.key_outlined,
            title: '手动输入访问令牌 / 回调地址',
            subtitle: '输入本人授权的 Access Token 或含 access_token 的回调 URL',
            onTap: doManualToken,
          ),
          PadActionRow(
            icon: Icons.verified_user_outlined,
            title: '验证账号状态',
            onTap: doVerify,
          ),
          if (state != 'unconfigured')
            PadActionRow(
              icon: Icons.logout_outlined,
              title: '退出登录',
              destructive: true,
              onTap: doLogout,
            ),
        ] else ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.key_outlined),
            title: const Text('手动输入访问令牌 / 回调地址'),
            subtitle: const Text('输入本人授权的 Access Token 或含 access_token 的回调 URL'),
            onTap: doManualToken,
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('验证账号状态'),
              onPressed: doVerify,
            ),
            if (state != 'unconfigured')
              TextButton.icon(
                icon: const Icon(Icons.logout_outlined),
                label: const Text('退出登录'),
                onPressed: doLogout,
              ),
          ]),
        ],
      ];
    });
    parent.update();
  }

  Future<String?> _confirmUnbind(
      _PanelState panel, int id, String svc, JsonMap binding) async {
    final media = binding['media'] as int;
    final key = trackerSecretKey(svc);
    final caps = trackerCapabilities(svc);
    final account = lib.option('secret.$key');
    final supportsDeletion =
        remoteTrackDeletionServices.contains(svc) && account.isNotEmpty;
    var deleteRemote = false;
    bool authorized() =>
        mounted &&
        panel.mounted &&
        (!prefs.appLockEnabled || prefs.appUnlocked) &&
        lib.option('secret.$key') == account;
    final confirmed = await showDialog<bool>(
        context: panel.context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) {
              final isConsole = XboxGamepadService.instance.console.value;
              return AlertDialog(
                  title: const Text('解除绑定'),
                  content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '${trackerLabel(svc)} · ${binding["title"]} (#$media)'),
                        if (supportsDeletion)
                          isConsole
                              ? PadSwitchRow(
                                  title: '同时删除远程追踪记录',
                                  subtitle: '会从当前账号中删除这部作品的追踪记录，无法撤销。',
                                  value: deleteRemote,
                                  onChanged: (v) =>
                                      update(() => deleteRemote = v),
                                )
                              : CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: deleteRemote,
                                  title: const Text('同时删除远程追踪记录'),
                                  subtitle: const Text(
                                      '会从当前账号中删除这部作品的追踪记录，无法撤销。'),
                                  onChanged: (v) =>
                                      update(() => deleteRemote = v ?? false))
                        else
                          Text('仅解除本地绑定，保留远程记录。（${caps.remoteDeletionNote}）')
                      ]),
                  actions: isConsole
                      ? [
                          _padDialogBtn(
                            ctx,
                            label: '取消',
                            onTap: () => Navigator.pop(ctx),
                          ),
                          _padDialogBtn(
                            ctx,
                            label: deleteRemote ? '删除远程记录并解绑' : '仅本地解绑',
                            destructive: true,
                            preferred: true,
                            onTap: () => Navigator.pop(ctx, true),
                          ),
                        ]
                      : [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('取消')),
                          FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: Text(
                                  deleteRemote ? '删除远程记录并解绑' : '仅本地解绑'))
                        ]);
            }));
    if (confirmed != true || !authorized() || lib.isBookHidden(id)) return null;
    if (lib.serviceTrack(id, svc)?['media'] != media) return '绑定已变化，请重新确认';
    if (deleteRemote) {
      await lib.deleteRemoteTrackAndUnbind(id, svc,
          expectedMedia: media, authorized: authorized);
    } else {
      lib.unbindServiceTrack(id, svc);
    }
    return deleteRemote ? '已删除远程记录并解绑' : '已解除本地绑定';
  }

  Future<void> tracking(JsonMap book) async {
    final int id = book['id'];
    final matchesByService = <String, List<JsonMap>>{};
    String matchTitle(JsonMap x) {
      final raw = x['title'];
      if (raw is String && raw.trim().isNotEmpty) return raw.trim();
      if (raw is Map) {
        for (final k in const ['native', 'romaji', 'english']) {
          final v = raw[k];
          if (v is String && v.trim().isNotEmpty) return v.trim();
        }
      }
      return '${x['id']}';
    }

    await panel('追踪与同步', (s) {
      final isConsole = XboxGamepadService.instance.console.value;
      final cbz = book['source'] == 'local'
          ? lib.chapters(id).where((e) =>
              ['.cbz', '.zip'].contains(p.extension(e['url']).toLowerCase()))
          : <JsonMap>[];
      return [
        const Text('在「同步、备份与定时任务」中配置令牌。上传进度只会向前推进，不会降低已有记录。'),
        for (final svc in kTrackerServices) ...[
          _heading(trackerLabel(svc)),
          Builder(builder: (_) {
            final t = lib.serviceTrack(id, svc);
            final matches = matchesByService[svc] ?? const <JsonMap>[];
            if (t == null) {
              void doSearch() => s.work(() async {
                    final term = await prompt('搜索漫画', initial: book['title']);
                    if (term != null && term.isNotEmpty) {
                      final found = await lib.searchTracker(svc, term);
                      matchesByService[svc] = found;
                      return '找到 ${found.length} 条结果';
                    }
                    return null;
                  });
              void doBindById() => s.work(() async {
                    final value = await prompt('${trackerLabel(svc)} 漫画编号');
                    if (value != null && value.isNotEmpty) {
                      lib.bindServiceTrack(id, svc, int.parse(value));
                    }
                    return null;
                  });
              void doOAuth() =>
                  _openExternalUrl(lib.trackerOAuthUrl(svc), state: s);
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isConsole) ...[
                      PadActionRow(
                        icon: Icons.search_rounded,
                        title: '搜索 ${trackerLabel(svc)}',
                        onTap: doSearch,
                      ),
                      PadActionRow(
                        icon: Icons.tag_rounded,
                        title: '按漫画编号绑定',
                        onTap: doBindById,
                      ),
                      PadActionRow(
                        icon: Icons.open_in_new,
                        title: 'OAuth 授权页',
                        onTap: doOAuth,
                      ),
                      for (final x in matches)
                        PadActionRow(
                          title: matchTitle(x),
                          subtitle: '#${x["id"]}',
                          icon: Icons.link_rounded,
                          onTap: () {
                            final mid = x['id'] is num
                                ? (x['id'] as num).toInt()
                                : int.parse('${x['id']}');
                            lib.bindServiceTrack(id, svc, mid,
                                title: matchTitle(x));
                          },
                        ),
                    ] else ...[
                      ListTile(
                          title: Text('搜索 ${trackerLabel(svc)}'),
                          onTap: doSearch),
                      ListTile(
                          title: const Text('按漫画编号绑定'),
                          onTap: doBindById),
                      ListTile(
                        leading: const Icon(Icons.open_in_new),
                        title: const Text('OAuth 授权页'),
                        onTap: doOAuth,
                      ),
                      for (final x in matches)
                        ListTile(
                            title: Text(matchTitle(x)),
                            subtitle: Text('#${x["id"]}'),
                            onTap: () {
                              final mid = x['id'] is num
                                  ? (x['id'] as num).toInt()
                                  : int.parse('${x['id']}');
                              lib.bindServiceTrack(id, svc, mid,
                                  title: matchTitle(x));
                            }),
                    ],
                  ]);
            }
            final bindTitle = (t['title'] as String? ?? '').trim();
            final progressValue = lib.serviceTrackProgress(id, svc);
            final syncedText =
                (progressValue - progressValue.roundToDouble()).abs() < 1e-9
                    ? progressValue.round().toString()
                    : progressValue.toString();
            final caps = trackerCapabilities(svc);
            final boundSummary = bindTitle.isEmpty
                ? '已绑定 #${t["media"]} · 已同步 $syncedText 章'
                : '已绑定 $bindTitle (#${t["media"]}) · 已同步 $syncedText 章';
            void doPush() => s.work(() async {
                  final value = await prompt(
                    caps.supportsDecimalChapters
                        ? '已读至第几章（支持小数，如 12.5）'
                        : '已读至第几章（仅支持整数）',
                    initial: '${lib.completed(id)}',
                  );
                  if (value == null) return null;
                  final parsedProgress =
                      parseTrackerChapterProgress(svc, value);
                  final pushed = await lib.pushServiceTrack(id, svc,
                      progress: parsedProgress);
                  final shown = caps.supportsDecimalChapters
                      ? lib.serviceTrackProgress(id, svc)
                      : pushed.toDouble();
                  final shownText =
                      (shown - shown.roundToDouble()).abs() < 1e-9
                          ? shown.round().toString()
                          : shown.toString();
                  return '${trackerLabel(svc)} 进度为 $shownText 章';
                });
            void doPull() => s.work(() async {
                  final updated = await lib.pullServiceTrack(id, svc);
                  if (updated == null) return '尚未绑定';
                  final pVal = lib.serviceTrackProgress(id, svc);
                  final pText = (pVal - pVal.roundToDouble()).abs() < 1e-9
                      ? pVal.round().toString()
                      : pVal.toString();
                  return '已拉取 ${trackerLabel(svc)}：进度 $pText 章';
                });
            void doUnbind() => s.work(() => _confirmUnbind(s, id, svc, t));
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isConsole) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        boundSummary,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    PadActionRow(
                      icon: Icons.cloud_upload_outlined,
                      title: '上传阅读进度',
                      onTap: doPush,
                    ),
                    PadActionRow(
                      icon: Icons.cloud_download_outlined,
                      title: '拉取远端',
                      onTap: doPull,
                    ),
                    PadActionRow(
                      icon: Icons.open_in_new,
                      title: 'OAuth 授权页',
                      onTap: () =>
                          _openExternalUrl(lib.trackerOAuthUrl(svc), state: s),
                    ),
                    PadActionRow(
                      icon: Icons.link_off_rounded,
                      title: '解除绑定',
                      destructive: true,
                      onTap: doUnbind,
                    ),
                  ] else ...[
                    ListTile(
                        title: Text(boundSummary),
                        trailing: TextButton(
                            onPressed: doUnbind,
                            child: const Text('解除绑定'))),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('上传阅读进度'),
                        onPressed: doPush,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.cloud_download_outlined),
                        label: const Text('拉取远端'),
                        onPressed: doPull,
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('OAuth 授权页'),
                        onPressed: () =>
                            _openExternalUrl(lib.trackerOAuthUrl(svc), state: s),
                      ),
                    ]),
                  ],
                  _TrackerMetaEditor(
                    key: ValueKey(
                        '$id|$svc|$syncedText|${t['status']}|${(t['score'] as num?)?.toDouble() ?? 0.0}|${t['startDate']}|${t['finishDate']}|${t['private']}'),
                    library: lib,
                    bookId: id,
                    service: svc,
                    track: t,
                    panelState: s,
                  ),
                ]);
          }),
        ],
        if (cbz.isNotEmpty)
          _heading('KOReader · 支持文件名或内容哈希匹配（文件名模式需压缩包唯一）'),
        for (final c in cbz)
          if (isConsole)
            PadActionRow(
              icon: Icons.sync_rounded,
              title: '${c['name'] ?? ''}',
              subtitle: '第 ${c["page"]} 页',
              onTap: () async {
                final picked = await showPadMenu(
                  context,
                  [
                    (
                      label: '拉取远端进度',
                      icon: Icons.cloud_download_outlined,
                      run: () => s.work(() => lib.koSync(
                            c,
                            push: false,
                            confirmOverwrite: (localPage, remotePage) =>
                                confirm(
                              '使用远端进度？',
                              '本机第 $localPage 页，远端第 $remotePage 页。是否覆盖本机进度？',
                            ),
                          )),
                    ),
                    (
                      label: '上传进度',
                      icon: Icons.cloud_upload_outlined,
                      run: () => s.work(() async {
                            if (!await confirm(
                                '上传当前页码？', '将覆盖 KOReader 同名文件的远端进度。')) {
                              return null;
                            }
                            return lib.koSync(
                              c,
                              push: true,
                              confirmOverwrite: (localPage, remotePage) =>
                                  confirm(
                                '使用远端进度？',
                                '本机第 $localPage 页，远端第 $remotePage 页。是否覆盖本机进度？',
                              ),
                            );
                          }),
                    ),
                  ],
                  active: '拉取远端进度',
                );
                picked?.run();
              },
            )
          else
            ListTile(
                title: Text(c['name']),
                subtitle: Text('第 ${c["page"]} 页'),
                trailing: Wrap(children: [
                  for (final push in [false, true])
                    IconButton(
                        tooltip: push ? '上传进度' : '拉取远端进度',
                        icon: Icon(push
                            ? Icons.cloud_upload_outlined
                            : Icons.cloud_download_outlined),
                        onPressed: () => s.work(() async {
                              if (push &&
                                  !await confirm(
                                      '上传当前页码？', '将覆盖 KOReader 同名文件的远端进度。')) {
                                return null;
                              }
                              return lib.koSync(
                                c,
                                push: push,
                                confirmOverwrite: (localPage, remotePage) =>
                                    confirm(
                                  '使用远端进度？',
                                  '本机第 $localPage 页，远端第 $remotePage 页。是否覆盖本机进度？',
                                ),
                              );
                            }))
                ]))
      ];
    });
  }
}
