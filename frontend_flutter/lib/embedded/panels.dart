part of 'bookshelf.dart';

typedef _Content = List<Widget> Function(_PanelState state);

const _trackerStatusChoices = <(String, String)>[
  ('reading', '阅读中'),
  ('completed', '已读完'),
  ('on_hold', '搁置'),
  ('dropped', '弃坑'),
  ('plan_to_read', '计划阅读'),
];

const _groupByChoices = <(String, String)>[
  ('none', '不分组'),
  ('category', '按分类'),
  ('source', '按图源'),
  ('status', '按阅读状态'),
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

String _panelDayKey(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

String _formatErrorTime(dynamic raw) {
  final text = (raw ?? '').toString().trim();
  if (text.isEmpty) return '';
  final normalized = text.replaceFirst('T', ' ');
  final dot = normalized.indexOf('.');
  return dot > 0 ? normalized.substring(0, dot) : normalized;
}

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
      _ => field,
    };

class _Panel extends StatefulWidget {
  const _Panel(this.title, this.library, this.content);
  final String title;
  final Library library;
  final _Content content;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> {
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

  @override
  Widget build(BuildContext context) => Dialog(
      insetPadding: const EdgeInsets.all(18),
      child: SizedBox(
          width: 610,
          height: 680,
          child: Column(children: [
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
                  title: Text(message,
                      maxLines: 3, overflow: TextOverflow.ellipsis),
                  leading: const Icon(Icons.info_outline)),
            Expanded(
                child: AbsorbPointer(
                    absorbing: working,
                    child: ListenableBuilder(
                        listenable: widget.library,
                        builder: (_, __) => ListView(
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                            children: widget.content(this)))))
          ])));
}

Widget _choice(String label, List<String> choices, String value,
        ValueChanged<String> change) =>
    Padding(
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

Widget _heading(String s) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(s,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)));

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
  late final TextEditingController _scoreCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _finishCtrl;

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
    final scoreText = scoreNum == 0
        ? ''
        : (scoreNum == scoreNum.truncateToDouble()
            ? scoreNum.toInt().toString()
            : scoreNum.toStringAsFixed(1));
    _scoreCtrl = TextEditingController(text: scoreText);
    _startCtrl =
        TextEditingController(text: (widget.track['startDate'] as String?) ?? '');
    _finishCtrl = TextEditingController(
        text: (widget.track['finishDate'] as String?) ?? '');
  }

  @override
  void dispose() {
    _scoreCtrl.dispose();
    _startCtrl.dispose();
    _finishCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() => widget.panelState.work(() async {
        final rawScore = _scoreCtrl.text.trim();
        double score = 0.0;
        if (rawScore.isNotEmpty) {
          final parsed = double.tryParse(rawScore);
          if (parsed == null || !parsed.isFinite || parsed < 0 || parsed > 10) {
            throw const FormatException('评分须在 0 到 10 之间');
          }
          score = parsed;
        }
        widget.library.updateServiceTrackMeta(
          widget.bookId,
          widget.service,
          status: _status,
          score: score,
          startDate: _startCtrl.text.trim(),
          finishDate: _finishCtrl.text.trim(),
          private: _private,
        );
        return '已保存 ${trackerLabel(widget.service)} 元数据';
      });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
              width: 120,
              child: TextField(
                controller: _scoreCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: '评分 (0-10)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
          ]),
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
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('私密记录'),
                value: _private,
                onChanged: (v) => setState(() => _private = v),
              ),
            ),
            FilledButton.tonal(
              onPressed: _save,
              child: const Text('保存元数据'),
            ),
          ]),
        ],
      ),
    );
  }
}

extension _Controls on _Shelf {
  Future<void> panel(String title, _Content builder) async {
    if (!mounted) return;
    await showDialog<void>(
        context: context, builder: (_) => _Panel(title, lib, builder));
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

  Future<void> statsPanel() => panel('阅读统计', (s) {
        final stats = lib.readingStats();
        int pickInt(List<String> keys) {
          for (final k in keys) {
            final v = stats[k];
            if (v is num) return v.toInt();
          }
          return 0;
        }

        final totalBooks = pickInt(['totalBooks']);
        final localBooks = pickInt(['localBooks']);
        final onlineBooks = pickInt(['onlineBooks']);
        final totalChapters = pickInt(['totalChapters']);
        final readChapters = pickInt(['readChapters']);
        final bookmarks = pickInt(['bookmarkedChapters']);
        final offlineChapters = pickInt(['offlineChapters']);
        final categoriesCount = pickInt(['categoriesCount']);
        final sourcesCount = pickInt(['sourcesCount']);

        final rawDaily = stats['dailyReads'];
        final dailyEntries = <(String, int)>[];
        if (rawDaily is List) {
          for (final item in rawDaily) {
            if (item is Map) {
              final label =
                  (item['date'] ?? item['day'] ?? item['label'] ?? '')
                      .toString();
              final countRaw =
                  item['count'] ?? item['reads'] ?? item['value'] ?? 0;
              final count = countRaw is num ? countRaw.toInt() : 0;
              dailyEntries.add((label, count));
            }
          }
        } else if (rawDaily is Map) {
          for (final e in rawDaily.entries) {
            final count = e.value is num ? (e.value as num).toInt() : 0;
            dailyEntries.add((e.key.toString(), count));
          }
        }
        final maxDaily = dailyEntries.fold<int>(
            1, (prev, e) => e.$2 > prev ? e.$2 : prev);

        // 12-week (84-day) reading heatmap
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final heatmapStart = DateTime(today.year, today.month, today.day - 83);
        final heatmapCounts = <String, int>{};
        for (var i = 0; i < 84; i++) {
          final d =
              DateTime(heatmapStart.year, heatmapStart.month, heatmapStart.day + i);
          heatmapCounts[_panelDayKey(d)] = 0;
        }
        final cutoffUs = heatmapStart.microsecondsSinceEpoch;
        final cutoffMs = heatmapStart.millisecondsSinceEpoch;
        final cutoffSec = heatmapStart.millisecondsSinceEpoch ~/ 1000;
        for (final row in lib.rows(
            'SELECT visited FROM chapters WHERE book IN (${lib.visibleBookIdsSql}) AND (visited >= ? OR (visited >= ? AND visited < 1000000000000000) OR (visited >= ? AND visited < 1000000000000))',
            [cutoffUs, cutoffMs, cutoffSec])) {
          final rawVisited = row['visited'];
          if (rawVisited is! int || rawVisited <= 0) continue;
          final dt = _parseTimestamp(rawVisited);
          if (dt == null) continue;
          final key = _panelDayKey(dt);
          if (heatmapCounts.containsKey(key)) {
            heatmapCounts[key] = heatmapCounts[key]! + 1;
          }
        }
        for (final e in dailyEntries) {
          if (heatmapCounts.containsKey(e.$1) && heatmapCounts[e.$1]! < e.$2) {
            heatmapCounts[e.$1] = e.$2;
          }
        }
        final maxHeat = heatmapCounts.values
            .fold<int>(1, (prev, v) => v > prev ? v : prev);
        final totalHeatReads =
            heatmapCounts.values.fold<int>(0, (prev, v) => prev + v);

        // Status breakdown
        final statusRows = lib.rows('''
          SELECT coalesce(bm.status, 0) AS status, COUNT(*) AS n
          FROM books b
          LEFT JOIN book_meta bm ON bm.book = b.id
          WHERE b.favorite = 1 AND b.id IN (${lib.visibleBookIdsSql})
          GROUP BY coalesce(bm.status, 0)
          ORDER BY n DESC
        ''');

        // Category breakdown
        final catRows = lib.rows('''
          SELECT m.category AS name, COUNT(*) AS n
          FROM membership m
          JOIN books b ON m.book = b.id
          WHERE b.favorite = 1 AND b.id IN (${lib.visibleBookIdsSql})
          GROUP BY m.category
          ORDER BY n DESC
        ''').where((r) {
          if (lib.hiddenCategoriesUnlocked) return true;
          final name = (r['name'] as String?) ?? '';
          return lib.categoryMeta(name)['isHidden'] != true;
        }).toList();
        final uncatCount = (lib.rows('''
          SELECT COUNT(*) AS n
          FROM books b
          WHERE b.favorite = 1
            AND NOT EXISTS (SELECT 1 FROM membership m WHERE m.book = b.id)
        ''').firstOrNull?['n'] as int?) ??
            0;

        final scheme = Theme.of(context).colorScheme;

        Color heatColor(int count) {
          if (count <= 0) return scheme.surfaceContainerHighest;
          final ratio = count / maxHeat;
          if (ratio < 0.25) return scheme.primary.withValues(alpha: 0.28);
          if (ratio < 0.5) return scheme.primary.withValues(alpha: 0.50);
          if (ratio < 0.75) return scheme.primary.withValues(alpha: 0.74);
          return scheme.primary;
        }

        Widget statCard(String title, String value, [String? detail]) =>
            Container(
                width: 174,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Text(value,
                          style: Theme.of(context).textTheme.headlineSmall),
                      if (detail != null && detail.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(detail,
                            style: Theme.of(context).textTheme.labelSmall),
                      ],
                    ]));

        return [
          _heading('藏书概览'),
          Wrap(spacing: 10, runSpacing: 10, children: [
            statCard('总藏书', '$totalBooks', '本地 $localBooks · 在线 $onlineBooks'),
            statCard('章节进度', '$readChapters / $totalChapters',
                '书签 $bookmarks · 离线 $offlineChapters'),
            statCard('分类 / 图源', '$categoriesCount / $sourcesCount',
                '已建分类 · 已装图源'),
          ]),
          _heading('近 12 周阅读热力图（共 $totalHeatReads 次）'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var week = 0; week < 12; week++)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Column(
                            children: [
                              for (var day = 0; day < 7; day++)
                                Builder(builder: (_) {
                                  final idx = week * 7 + day;
                                  final dt = DateTime(heatmapStart.year,
                                      heatmapStart.month, heatmapStart.day + idx);
                                  final key = _panelDayKey(dt);
                                  final count = heatmapCounts[key] ?? 0;
                                  return Tooltip(
                                    message: '$key：$count 次阅读',
                                    child: Container(
                                      width: 16,
                                      height: 16,
                                      margin: const EdgeInsets.only(bottom: 4),
                                      decoration: BoxDecoration(
                                        color: heatColor(count),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text('12 周前', style: Theme.of(context).textTheme.labelSmall),
                    const Spacer(),
                    Text('少 ', style: Theme.of(context).textTheme.labelSmall),
                    for (final level in [0.0, 0.28, 0.50, 0.74, 1.0])
                      Container(
                        width: 10,
                        height: 10,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: level == 0.0
                              ? scheme.surfaceContainerHighest
                              : scheme.primary.withValues(alpha: level),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    Text(' 多', style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              ],
            ),
          ),
          _heading('近 14 天阅读趋势'),
          if (dailyEntries.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('暂无近 14 天阅读记录'))
          else
            for (final e in dailyEntries)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    SizedBox(
                        width: 96,
                        child: Text(e.$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                                minHeight: 10,
                                value: (e.$2 / maxDaily).clamp(0.0, 1.0)))),
                    const SizedBox(width: 10),
                    SizedBox(
                        width: 36,
                        child: Text('${e.$2}',
                            textAlign: TextAlign.end,
                            style: Theme.of(context).textTheme.bodySmall)),
                  ])),
          if (statusRows.isNotEmpty) ...[
            _heading('作品状态分布'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final row in statusRows)
                Chip(
                  label: Text(
                      '${_statusLabel((row['status'] as int?) ?? 0).isEmpty ? '未知状态' : _statusLabel((row['status'] as int?) ?? 0)}：${row['n']}'),
                ),
            ]),
          ],
          if (catRows.isNotEmpty || uncatCount > 0) ...[
            _heading('分类藏书分布'),
            for (final row in [
              ...catRows,
              if (uncatCount > 0) {'name': '未分类', 'n': uncatCount},
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  SizedBox(
                    width: 120,
                    child: Text(
                      (row['name'] as String?) ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        minHeight: 8,
                        value: totalBooks <= 0
                            ? 0.0
                            : (((row['n'] as int?) ?? 0) / totalBooks)
                                .clamp(0.0, 1.0),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 36,
                    child: Text(
                      '${row['n']}',
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ]),
              ),
          ],
        ];
      });

  Future<void> updateCalendarPanel() => panel('更新日历（近 14 天）', (s) {
        final entries = lib.updateCalendar(days: 14).where((entry) {
          final bookMap =
              entry['book'] is JsonMap ? entry['book'] as JsonMap : null;
          return bookMap == null || !_isBookHidden(bookMap);
        }).toList();
        if (entries.isEmpty) {
          return const [
            Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: Text('近 14 天暂无章节更新')),
            ),
          ];
        }
        final grouped = <String, List<JsonMap>>{};
        for (final entry in entries) {
          final rawDate = (entry['date'] ?? entry['day'] ?? '').toString().trim();
          final dateKey = rawDate.isNotEmpty ? rawDate : '未知日期';
          grouped.putIfAbsent(dateKey, () => <JsonMap>[]).add(entry);
        }
        return [
          for (final group in grouped.entries) ...[
            _heading('${group.key} · ${group.value.length} 部作品'),
            for (final entry in group.value)
              Builder(builder: (_) {
                final bookMap = entry['book'] is JsonMap
                    ? entry['book'] as JsonMap
                    : null;
                final title = (entry['title'] ??
                        bookMap?['title'] ??
                        '未命名作品')
                    .toString();
                final chaptersCount = entry['chapters'];
                final source =
                    (entry['source'] ?? bookMap?['source'] ?? '').toString();
                final subtitleParts = <String>[
                  if (chaptersCount is num) '更新 ${chaptersCount.toInt()} 章',
                  if (source.isNotEmpty)
                    source == 'local' ? '本地漫画' : '图源 $source',
                ];
                return _actions({
                  if (bookMap != null) '作品详情': () => detail(bookMap),
                  '复制标题': () => Clipboard.setData(ClipboardData(text: title)),
                }, ListTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  leading: bookMap == null
                      ? const SizedBox(
                          width: 44,
                          height: 60,
                          child: Icon(Icons.menu_book_outlined))
                      : SizedBox(
                          width: 44,
                          height: 60,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: _Cover(
                              key: ValueKey(
                                  'cal|${bookMap['source']}|${bookMap['url']}|${bookMap['cover']}'),
                              library: lib,
                              book: bookMap,
                            ),
                          ),
                        ),
                  title: Text(title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: subtitleParts.isEmpty
                      ? null
                      : Text(subtitleParts.join(' · '),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: bookMap == null ? null : () => detail(bookMap),
                ));
              }),
          ],
        ];
      });

  Future<void> recommendationsPanel(JsonMap book) {
    final future = lib.recommendations(book);
    return panel('相似推荐 · ${book['title'] ?? ''}', (s) {
      return [
        FutureBuilder<List<JsonMap>>(
          future: future,
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('加载推荐失败：${snap.error}')),
              );
            }
            final items = (snap.data ?? const <JsonMap>[]).where((item) {
              final recBook =
                  item['book'] is JsonMap ? item['book'] as JsonMap : null;
              return recBook == null || !_isBookHidden(recBook);
            }).toList();
            if (items.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('暂无相似推荐')),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items)
                  Builder(builder: (_) {
                    final recBook = item['book'] is JsonMap
                        ? item['book'] as JsonMap
                        : null;
                    final title = (item['title'] ??
                            recBook?['title'] ??
                            '未命名作品')
                        .toString();
                    final rawScore = item['score'];
                    final scoreStr = rawScore is num
                        ? (rawScore == rawScore.truncateToDouble()
                            ? rawScore.toInt().toString()
                            : rawScore.toStringAsFixed(1))
                        : '';
                    final reason = (item['reason'] ?? '').toString().trim();
                    final metaLine = [
                      if (scoreStr.isNotEmpty) '匹配度 $scoreStr',
                      if (reason.isNotEmpty) reason,
                    ].join(' · ');
                    return _actions({
                      if (recBook != null) '作品详情': () => detail(recBook),
                      '复制标题': () => Clipboard.setData(ClipboardData(text: item['title']?.toString() ?? '')),
                    }, ListTile(
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      leading: recBook == null
                          ? const SizedBox(
                              width: 44,
                              height: 60,
                              child: Icon(Icons.menu_book_outlined))
                          : SizedBox(
                              width: 44,
                              height: 60,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: _Cover(
                                  key: ValueKey(
                                      'rec|${recBook['source']}|${recBook['url']}|${recBook['cover']}'),
                                  library: lib,
                                  book: recBook,
                                ),
                              ),
                            ),
                      title: Text(title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: metaLine.isEmpty
                          ? null
                          : Text(metaLine,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: recBook == null ? null : () => detail(recBook),
                    ));
                  }),
              ],
            );
          },
        ),
      ];
    });
  }

  Future<void> updateErrorsPanel() => panel('更新错误记录', (s) {
        final errors = lib.updateErrors;
        return [
          Row(
            children: [
              Text('共 ${errors.length} 条记录',
                  style: Theme.of(context).textTheme.bodySmall),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: errors.isEmpty ? null : lib.clearUpdateErrors,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('清空错误记录'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (errors.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: Text('暂无更新错误记录')),
            )
          else
            for (final err in errors)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.error_outline,
                    color: Theme.of(context).colorScheme.error),
                title: Text(
                  (err['book'] ?? '未知作品').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    _formatErrorTime(err['time']),
                    (err['message'] ?? '').toString(),
                  ].where((e) => e.isNotEmpty).join('\n'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                    tooltip: '重试更新',
                    onPressed: () => s.work(() async {
                          await lib.retryUpdateError(err);
                          return '更新成功';
                        }),
                    icon: const Icon(Icons.refresh)),
                isThreeLine: true,
              ),
        ];
      });

  Future<void> duplicatesPanel() => panel('重复漫画检测', (s) {
        final groups = lib.findDuplicateBooks();
        if (groups.isEmpty) {
          return const [
            Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('未发现重复漫画')))
          ];
        }
        return [
          for (var i = 0; i < groups.length; i++) ...[
            _heading('疑似重复 #${i + 1} · ${groups[i].length} 本'),
            for (final b in groups[i])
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

  Future<void> categories([int? id]) => panel(
      id == null ? '管理分类' : '本书分类',
      (s) {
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
            leading: Icon(unlocked
                ? Icons.lock_open_outlined
                : Icons.lock_outlined),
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
                final input =
                    await prompt('输入分类 PIN', obscure: true, help: '验证通过后将显示隐藏分类');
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
                        icon: Icon(
                            isDefault ? Icons.star : Icons.star_border),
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
                              if (await confirm(
                                  '移除 $name？', '保留所有书籍、下载和进度。')) {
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

  Future<void> libraryFilters() => panel(
      '书架筛选与排序',
      (s) {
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
            final saved = lib.categorySort(category!);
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
          if (category != null && category!.isNotEmpty) {
            lib.setCategorySort(category!, order, sortAscending);
          }
        }

        return [
          ListTile(
              title: const Text('管理分类'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => categories()),
          _heading('分类（点击切换：默认 → 包含 ✓ → 排除 ✕）'),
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
          if (category != null && category!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '已为分类「$category」自动记住当前排序规则',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          _heading('显示设置'),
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
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(
                onPressed: () {
                  category = null;
                  includeCategories.clear();
                  excludeCategories.clear();
                  groupBy = 'none';
                  origin = null;
                  flags.clear();
                  order = '新增';
                  sortAscending = false;
                  gridColumns = 0;
                  panoramaCover = false;
                  showUnreadBadge = true;
                  showDownloadedBadge = true;
                  showSourceBadge = false;
                  s.update();
                },
                child: const Text('重置')),
            FilledButton(onPressed: s.close, child: const Text('查看书架'))
          ])
        ];
      });

  Future<void> account(String key, String name) async {
    var address = lib.option(key), user = lib.option('${key}User'), pass = '';
    await panel(
        name,
        (s) => [
              Text(key == 'dav'
                  ? '填写已有 WebDAV 文件夹的 HTTPS 地址。同步在线收藏、分类、书签和进度。同步文件为明文，仅使用可信的私有目录。'
                  : '使用 KOReader 进度同步服务，按本地 CBZ / ZIP 的文件名或文件内容 MD5 匹配章节。'),
              TextFormField(
                  initialValue: address,
                  decoration: const InputDecoration(labelText: '服务地址'),
                  onChanged: (v) => address = v.trim()),
              TextFormField(
                  initialValue: user,
                  decoration: const InputDecoration(labelText: '用户名'),
                  onChanged: (v) => user = v.trim()),
              TextFormField(
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: '密码', helperText: '地址和用户名未变时，留空保留原密码'),
                  onChanged: (v) => pass = v),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: () => s.work(() async {
                        lib.configure(key, address, user, pass);
                        s.close();
                        return null;
                      }),
                  child: const Text('保存')),
              TextButton(
                  onPressed: () => s.work(() async {
                        lib.configure(key, '', '', '');
                        s.close();
                        return null;
                      }),
                  child: const Text('移除配置'))
            ]);
  }

  Future<void> downloadQueuePanel() => panel('下载队列', (s) {
        final queue = lib.downloadQueue;
        final paused = lib.downloadsPaused;
        final minMovable =
            queue.lastIndexWhere((t) => t.status == 'downloading') + 1;
        return [
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonalIcon(
                onPressed: paused ? lib.resumeDownloads : lib.pauseDownloads,
                icon: Icon(
                    paused ? Icons.play_arrow_outlined : Icons.pause_outlined),
                label: Text(paused ? '继续' : '暂停')),
            OutlinedButton.icon(
                onPressed: lib.retryFailedDownloads,
                icon: const Icon(Icons.refresh),
                label: const Text('重试失败')),
            OutlinedButton.icon(
                onPressed: () => s.work(() async {
                      if (!await confirm(
                        '重建全库下载？',
                        '将所有已收藏且允许更新分类中的未读在线章节重新加入下载队列。',
                      )) {
                        return null;
                      }
                      final added = lib.rebuildDownloadAll();
                      return '已加入 $added 个未读章节到下载队列';
                    }),
                icon: const Icon(Icons.playlist_add_outlined),
                label: const Text('重建全库下载')),
            OutlinedButton.icon(
                onPressed: lib.clearDownloadQueue,
                icon: const Icon(Icons.clear_all),
                label: const Text('清空队列')),
          ]),
          const SizedBox(height: 8),
          if (queue.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('当前下载队列为空')))
          else
            for (var i = 0; i < queue.length; i++)
              Builder(builder: (_) {
                final t = queue[i];
                final isDownloading = t.status == 'downloading';
                return _actions({
                  if (!isDownloading) '置顶': () => lib.moveDownloadToTop(t.chapterId),
                  if (!isDownloading) '上移': () => lib.reorderDownloadVisible(t.chapterId, -1),
                  if (!isDownloading) '下移': () => lib.reorderDownloadVisible(t.chapterId, 1),
                  '取消下载': () => lib.cancelDownload(t.chapterId),
                }, ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${t.bookTitle} · ${t.chapterName}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 4),
                          Row(children: [
                            Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                    color: t.status == 'failed'
                                        ? Theme.of(context)
                                            .colorScheme
                                            .errorContainer
                                        : Theme.of(context)
                                            .colorScheme
                                            .secondaryContainer,
                                    borderRadius: BorderRadius.circular(4)),
                                child: Text(
                                    switch (t.status) {
                                      'downloading' => '下载中',
                                      'queued' => '排队中',
                                      'paused' => '已暂停',
                                      'failed' => '失败',
                                      _ => t.status,
                                    },
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall)),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(
                                    t.status == 'failed' &&
                                            (t.error ?? '').isNotEmpty
                                        ? t.error!
                                        : '${(t.progress.clamp(0.0, 1.0) * 100).round()}%',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.status == 'failed'
                                        ? TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error,
                                            fontSize: 12)
                                        : Theme.of(context)
                                            .textTheme
                                            .bodySmall)),
                          ]),
                          if (isDownloading) ...[
                            const SizedBox(height: 6),
                            LinearProgressIndicator(
                                value: t.progress.clamp(0.0, 1.0).toDouble()),
                          ],
                        ]),
                    trailing: Wrap(spacing: 0, children: [
                      IconButton(
                        tooltip: '置顶',
                        icon: const Icon(Icons.vertical_align_top),
                        onPressed: (isDownloading || i <= minMovable)
                            ? null
                            : () => lib.moveDownloadToTop(t.chapterId),
                      ),
                      IconButton(
                        tooltip: '上移',
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: (isDownloading || i <= minMovable)
                            ? null
                            : () => lib.reorderDownloadVisible(t.chapterId, -1),
                      ),
                      IconButton(
                        tooltip: '下移',
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: (isDownloading || i >= queue.length - 1)
                            ? null
                            : () => lib.reorderDownloadVisible(t.chapterId, 1),
                      ),
                      IconButton(
                          tooltip: '取消下载',
                          icon: const Icon(Icons.close),
                          onPressed: () => lib.cancelDownload(t.chapterId)),
                    ])));
              }),
        ];
      });

  Future<bool> _showLegacyDavPreviewDialog(JsonMap preview) async {
    if (!mounted) return false;
    final total = (preview['total'] as num?)?.toInt() ?? 0;
    final newBooks = (preview['newBooks'] as num?)?.toInt() ?? 0;
    final existingBooks = (preview['existingBooks'] as num?)?.toInt() ?? 0;
    final conflicts = (preview['conflicts'] as List? ?? const [])
        .whereType<JsonMap>()
        .toList();
    final skippedFields = (preview['skippedFields'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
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
                    Chip(label: Text('冲突跳过：${conflicts.length}')),
                  ],
                ),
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
                if (conflicts.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('冲突列表（共 ${conflicts.length} 项）',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final c in conflicts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '• ${c['title'] ?? ''}（图源 ${c['source'] ?? ''}）：${c['reason'] ?? '本地已存在，将跳过'}',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认迁移'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _showLegacyDavResultDialog(JsonMap result) async {
    if (!mounted) return;
    final backupPath = (result['backupPath'] ?? '').toString();
    final added = (result['added'] as num?)?.toInt() ?? 0;
    final skipped = (result['skipped'] as num?)?.toInt() ?? 0;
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
                    Chip(label: Text('跳过：$skipped')),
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
                  Text('跳过原因（${skippedReasons.length}）',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final reason in skippedReasons)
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
        actions: [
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
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> services() {
    var davPushing = false;
    var davProgress = 0.0;
    var davStage = '';
    JsonMap? legacyDavInfo;
    var restoreFavorites = false;
    var manualRestore = false;
    return panel(
        '同步、备份与定时任务',
        (s) => [
              _heading('在线书架'),
              ListTile(
                  title: const Text('WebDAV 设置'),
                  subtitle: Text(
                      lib.option('dav').isEmpty ? '未配置' : lib.option('dav')),
                  onTap: () => account('dav', 'WebDAV')),
              ListTile(
                  title: const Text('测试 WebDAV 连接'),
                  subtitle: const Text('检查服务连通性与远端目录权限'),
                  leading: const Icon(Icons.network_check_outlined),
                  onTap: () =>
                      s.work(() async => await lib.testDavConnection())),
              ListTile(
                  title: const Text('合并并同步'),
                  subtitle: Text([
                    '上次成功 · ${lib.option("lastDav", "暂无")}',
                    if (lib.option("lastDavError").isNotEmpty)
                      '最近失败 · ${lib.option("lastDavError")}',
                    if (lib.option("lastDavSkew").isNotEmpty)
                      lib.option("lastDavSkew"),
                  ].join('\n')),
                  leading: const Icon(Icons.cloud_sync_outlined),
                  onTap: () => s.work(() async {
                        if (!await confirm('同步在线书架？',
                            '先备份本机资料，再合并远端书籍和分类，保留较新的阅读进度。不会上传插件、账号或下载文件。')) {
                          return null;
                        }
                        return '同步完成，读取远端 ${await lib.syncDav()} 本';
                      })),
              ListTile(
                  title: const Text('强制覆盖远端'),
                  subtitle: const Text('跳过合并，直接使用本机在线书架覆盖 WebDAV 远端文件'),
                  leading: const Icon(Icons.cloud_upload_outlined),
                  onTap: () => s.work(() async {
                        if (!await confirm(
                          '强制覆盖远端 WebDAV？',
                          '将忽略远端记录并用本机当前在线书架直接覆盖远端文件，此操作不可撤销。',
                        )) {
                          return null;
                        }
                        davPushing = true;
                        davProgress = 0.0;
                        davStage = '准备中';
                        s.update();
                        try {
                          await lib.syncDav(
                            forceOverwrite: true,
                            onProgress: (progress, stage) {
                              davProgress = progress.clamp(0.0, 1.0);
                              davStage = switch (stage) {
                                'backing up' => '正在备份本机数据…',
                                'downloading' => '正在检查远端文件…',
                                'merging' => '正在准备覆盖载荷…',
                                'uploading' => '正在上传覆盖远端…',
                                'done' => '已完成',
                                _ => stage,
                              };
                              s.update();
                            },
                          );
                          return '已强制覆盖远端 WebDAV 文件';
                        } finally {
                          davPushing = false;
                          s.update();
                        }
                      })),
              if (davPushing)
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
              ListTile(
                  title: const Text('检测旧版 WebDAV 同步文件'),
                  subtitle: const Text('检查远端是否存在旧版 yomihime_sync.tachibk'),
                  leading: const Icon(Icons.find_in_page_outlined),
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
                  final lastModText = (info['lastModified'] as String?)?.trim();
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
                          child: FilledButton.tonalIcon(
                            icon: const Icon(Icons.preview_outlined),
                            label: const Text('预览旧版迁移'),
                            onPressed: () => s.work(() async {
                              final preview =
                                  await lib.previewLegacyDavMigration();
                              final confirmed =
                                  await _showLegacyDavPreviewDialog(preview);
                              if (!confirmed) return null;
                              final result = await lib.migrateLegacyDavSync(
                                  confirmed: true);
                              await _showLegacyDavResultDialog(result);
                              final added =
                                  (result['added'] as num?)?.toInt() ?? 0;
                              final skipped =
                                  (result['skipped'] as num?)?.toInt() ?? 0;
                              return '旧版迁移完成：新增 $added 本，跳过 $skipped 项';
                            }),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ListTile(
                  title: const Text('备份在线书架'),
                  subtitle: Text(p.join(lib.home.path, 'backups')),
                  leading: const Icon(Icons.save_alt),
                  onTap: () => s.work(
                      () async => '已保存到 ${(await lib.backup()).path}')),
              ListTile(
                  title: const Text('导出旧版兼容备份 (.tachibk)'),
                  subtitle: Text(p.join(lib.home.path, 'backups')),
                  leading: const Icon(Icons.archive_outlined),
                  onTap: () => s.work(() async {
                        final path = p.join(lib.home.path, 'backups',
                            'yomihime-${DateTime.now().microsecondsSinceEpoch}.tachibk');
                        await Directory(p.dirname(path))
                            .create(recursive: true);
                        final count = await lib.exportTachibk(path);
                        return '已导出 $count 本到 $path';
                      })),
              ListTile(
                  title: const Text('导出书架列表 (CSV)'),
                  subtitle: Text(p.join(lib.home.path, 'exports')),
                  leading: const Icon(Icons.table_chart_outlined),
                  onTap: () => s.work(() async {
                        final file = await lib.exportLibraryCsv();
                        return '已导出到 ${file.path}';
                      })),
              ListTile(
                  title: const Text('合并内置版 JSON 备份'),
                  subtitle: const Text('选择 JSON 快照并按下方恢复选项合并'),
                  leading: const Icon(Icons.restore),
                  onTap: () => s.work(() async {
                        final path = (await FilePicker.platform.pickFiles())
                            ?.files
                            .firstOrNull
                            ?.path;
                        if (path == null ||
                            !mounted ||
                            !await confirm(
                                '合并所选备份？', '会先保存现有在线书架快照。')) {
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
              CheckboxListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: const Text('恢复已取消收藏的作品'),
                  value: restoreFavorites,
                  onChanged: (v) {
                    restoreFavorites = v ?? false;
                    s.update();
                  }),
              CheckboxListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: const Text('手动恢复已清空的旧历史'),
                  value: manualRestore,
                  onChanged: (v) {
                    manualRestore = v ?? false;
                    s.update();
                  }),
              _heading('进度服务'),
              ListTile(
                  title: const Text('KOReader 同步设置'),
                  subtitle: Text(
                      '本地压缩包 · ${lib.koChecksumMode == 'content' ? '文件内容 MD5' : '文件名'}模式'),
                  onTap: () => account('ko', 'KOReader')),
              _choice(
                'KOReader 冲突策略',
                const ['每次询问', '保留本地', '使用远端'],
                switch (lib.koPolicy) {
                  'keep_local' => '保留本地',
                  'use_remote' => '使用远端',
                  _ => '每次询问',
                },
                (v) {
                  final policy = switch (v) {
                    '保留本地' => 'keep_local',
                    '使用远端' => 'use_remote',
                    _ => 'ask',
                  };
                  lib.setKoPolicy(policy);
                  s.update();
                },
              ),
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
              _heading('追踪器令牌配置（共 ${kTrackerServices.length} 项）'),
              for (final svc in kTrackerServices)
                ListTile(
                    title: Text('${trackerLabel(svc)} 访问令牌'),
                    subtitle: Text(
                        (svc == 'anilist'
                                ? lib.option('secret.ani')
                                : lib.option('secret.tracker.$svc'))
                            .isEmpty
                            ? '未配置'
                            : '已保存到当前 Windows 用户，留空可移除'),
                    trailing: IconButton(
                      tooltip: '打开 ${trackerLabel(svc)} OAuth 授权页',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () =>
                          _openExternalUrl(lib.trackerOAuthUrl(svc), state: s),
                    ),
                    onTap: () => s.work(() async {
                          final token = await prompt(
                              '${trackerLabel(svc)} Access Token',
                              obscure: true,
                              help: svc == 'anilist'
                                  ? '输入本人授权的访问令牌。绑定漫画后可上报章节进度。'
                                  : '输入本人授权的访问令牌，留空可移除。');
                          if (token != null) {
                            lib.setSecret(
                                svc == 'anilist' ? 'ani' : 'tracker.$svc',
                                token);
                          }
                          return null;
                        })),
              _heading('网络与图源请求'),
              ListTile(
                  title: const Text('自定义全局 User-Agent'),
                  subtitle: Text(lib.customUserAgent.isEmpty
                      ? '使用图源默认 UA'
                      : lib.customUserAgent),
                  leading: const Icon(Icons.language_outlined),
                  onTap: () => s.work(() async {
                        final val = await prompt('自定义全局 User-Agent',
                            initial: lib.customUserAgent,
                            help: '留空将恢复使用图源默认 UA');
                        if (val != null) {
                          lib.setCustomUserAgent(val,
                              force: lib.forceUserAgent);
                          return val.isEmpty
                              ? '已恢复使用图源默认 UA'
                              : '已保存自定义 User-Agent';
                        }
                        return null;
                      })),
              SwitchListTile(
                  title: const Text('强制覆盖插件自带 UA'),
                  subtitle: const Text('忽略图源插件自定义请求头中的 User-Agent'),
                  value: lib.forceUserAgent,
                  onChanged: (v) =>
                      lib.setCustomUserAgent(lib.customUserAgent, force: v)),
              SwitchListTile(
                  title: const Text('保守请求限速'),
                  subtitle: const Text('降低对在线图源的并发与频率以减少限流或封禁风险'),
                  value: lib.conservativeRequests,
                  onChanged: (v) {
                    lib.setConservativeRequests(v);
                    s.update();
                  }),
              _heading('离线下载、存储与通知'),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('自定义下载目录'),
                subtitle: Text(lib.customDownloadDir.isEmpty
                    ? '默认目录：${p.join(lib.home.path, 'offline')}'
                    : lib.customDownloadDir),
                trailing: lib.customDownloadDir.isEmpty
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
                  final dir = await FilePicker.platform.getDirectoryPath();
                  if (dir == null || dir.trim().isEmpty) return null;
                  final trimmed = dir.trim();
                  lib.setCustomDownloadDir(trimmed);
                  return '下载目录已更新为 $trimmed';
                }),
              ),
              ListTile(
                title: const Text('下载路径模板'),
                subtitle: Text(prefs.downloadPathTemplate.isEmpty
                    ? '使用下方文件夹规则'
                    : prefs.downloadPathTemplate),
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
                SwitchListTile(
                    title: const Text('按图源创建子文件夹'),
                    value: prefs.downloadCreateSourceFolder,
                    onChanged: (v) async {
                      await prefs.setDownloadPathPolicy(createSourceFolder: v);
                      s.update();
                    }),
                SwitchListTile(
                    title: const Text('按漫画名创建子文件夹'),
                    value: prefs.downloadCreateMangaFolder,
                    onChanged: (v) async {
                      await prefs.setDownloadPathPolicy(createMangaFolder: v);
                      s.update();
                    }),
              ],
              SwitchListTile(
                  title: const Text('下载保存为 CBZ 压缩包'),
                  subtitle: const Text('新下载的离线章节打包为单个 CBZ 文件'),
                  value: lib.downloadAsCbz,
                  onChanged: (v) {
                    lib.setDownloadAsCbz(v);
                    s.update();
                  }),
              SwitchListTile(
                  title: const Text('嵌入 ComicInfo.xml 元数据'),
                  subtitle: const Text('在 CBZ 压缩包中写入作品标题、作者、简介与页数'),
                  value: lib.embedComicInfo,
                  onChanged: (v) {
                    lib.setEmbedComicInfo(v);
                    s.update();
                  }),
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
              if (lib.autoDeleteReadOffline)
                SwitchListTile(
                    title: const Text('允许自动删除有书签的离线章节'),
                    value: lib.option('dl.deleteBookmarked') == '1',
                    onChanged: (v) {
                      lib.setOption('dl.deleteBookmarked', v ? '1' : '0');
                    s.update();
                  }),
              SwitchListTile(
                  title: const Text('读完自动删除离线章节'),
                  subtitle: const Text('章节标记为已读后自动清理对应本地离线文件'),
                  value: lib.autoDeleteReadOffline,
                  onChanged: (v) {
                    lib.setAutoDeleteReadOffline(v);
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
              SwitchListTile(
                  title: const Text('启用 Windows 系统通知'),
                  subtitle: const Text('章节更新或下载完成时发送系统通知'),
                  value: lib.notifyEnabled,
                  onChanged: (v) {
                    lib.setNotifyEnabled(v);
                    s.update();
                  }),
              SwitchListTile(
                  title: const Text('隐藏通知内容'),
                  subtitle: const Text('不在系统通知中显示漫画标题与章节详情'),
                  value: SuwayomiService.instance.hideNotificationContent,
                  onChanged: (v) async {
                    await SuwayomiService.instance
                        .setHideNotificationContent(v);
                    s.update();
                  }),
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
                    ['关闭', '1 小时', '6 小时', '12 小时', '24 小时', '72 小时'],
                    lib.option('interval.${task.key}', '0') == '0'
                        ? '关闭'
                        : '${lib.option("interval.${task.key}")} 小时', (v) {
                  lib.setOption('interval.${task.key}',
                      v == '关闭' ? '0' : v.split(' ').first);
                  s.update();
                }),
              ListTile(
                  title: const Text('执行已启用的任务'),
                  subtitle: Text(lib.option('taskStatus', '尚未运行')),
                  onTap: () => s.work(() async {
                        await lib.runTasks(force: true);
                        return lib.option('taskStatus', '请先启用任务');
                      }))
            ]);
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
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                        title: Text('搜索 ${trackerLabel(svc)}'),
                        onTap: () => s.work(() async {
                              final term = await prompt('搜索漫画',
                                  initial: book['title']);
                              if (term != null && term.isNotEmpty) {
                                final found =
                                    await lib.searchTracker(svc, term);
                                matchesByService[svc] = found;
                                return '找到 ${found.length} 条结果';
                              }
                              return null;
                            })),
                    ListTile(
                        title: const Text('按漫画编号绑定'),
                        onTap: () => s.work(() async {
                              final value =
                                  await prompt('${trackerLabel(svc)} 漫画编号');
                              if (value != null && value.isNotEmpty) {
                                lib.bindServiceTrack(
                                    id, svc, int.parse(value));
                              }
                              return null;
                            })),
                    ListTile(
                      leading: const Icon(Icons.open_in_new),
                      title: const Text('OAuth 授权页'),
                      onTap: () => _openExternalUrl(
                          lib.trackerOAuthUrl(svc),
                          state: s),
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
                  ]);
            }
            final bindTitle = (t['title'] as String? ?? '').trim();
            final synced = t['synced'] ?? 0;
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                      title: Text(bindTitle.isEmpty
                          ? '已绑定 #${t["media"]} · 已同步 $synced 章'
                          : '已绑定 $bindTitle (#${t["media"]}) · 已同步 $synced 章'),
                      trailing: TextButton(
                          onPressed: () => lib.unbindServiceTrack(id, svc),
                          child: const Text('解除绑定'))),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('上传阅读进度'),
                      onPressed: () => s.work(() async {
                        final value = await prompt('已读至第几章',
                            initial: '${lib.completed(id)}');
                        if (value == null) return null;
                        final pushed = await lib.pushServiceTrack(id, svc,
                            progress: int.parse(value));
                        return '${trackerLabel(svc)} 进度为 $pushed 章';
                      }),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: const Text('拉取远端'),
                      onPressed: () => s.work(() async {
                        final updated = await lib.pullServiceTrack(id, svc);
                        if (updated == null) return '尚未绑定';
                        return '已拉取 ${trackerLabel(svc)}：进度 ${updated['synced']} 章';
                      }),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('OAuth 授权页'),
                      onPressed: () => _openExternalUrl(
                          lib.trackerOAuthUrl(svc),
                          state: s),
                    ),
                  ]),
                  _TrackerMetaEditor(
                    key: ValueKey(
                        '$id|$svc|${t['status']}|${(t['score'] as num?)?.toDouble() ?? 0.0}|${t['startDate']}|${t['finishDate']}|${t['private']}'),
                    library: lib,
                    bookId: id,
                    service: svc,
                    track: t,
                    panelState: s,
                  ),
                ]);
          }),
        ],
        if (cbz.isNotEmpty) _heading('KOReader · 请确保压缩包文件名唯一'),
        for (final c in cbz)
          ListTile(
              title: Text(c['name']),
              subtitle: Text('第 ${c["page"]} 页'),
              trailing: Wrap(children: [
                for (final push in [false, true])
                  IconButton(
                      tooltip: push ? '上传进度' : '拉取较新页码',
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
