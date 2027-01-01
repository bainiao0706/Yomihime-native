import 'package:material_ui/material_ui.dart';
import '../components/expandable_selector.dart';
import '../components/interactive.dart';
import '../components/input_mode.dart';
import '../components/motion.dart';
import '../foundation/bangumi.dart';

class BangumiCard extends StatefulWidget {
  BangumiCard({required Map book, required Bangumi service})
      : api = service,
        title = book['title'] ?? '',
        identity = Bangumi.cacheKey(book['source'] ?? '', book['url'] ?? ''),
        super(
            key: ValueKey(
                (service, book['source'], book['url'], book['title'])));
  final Bangumi api;
  final String title, identity;
  @override
  State<BangumiCard> createState() => _CardState();
}

class _CardState extends State<BangumiCard> {
  final trigger = FocusNode(), other = FocusNode();
  bool retryAni = false;
  BgmRating? rating;
  bool loading = true, failed = false, expanded = false;
  int? retryId;
  @override
  void initState() {
    super.initState();
    fetch();
  }

  @override
  void dispose() {
    trigger.dispose();
    other.dispose();
    super.dispose();
  }

  Future<void> fetch(
      {int? bind, bool anilist = false, bool refresh = false}) async {
    retryId = bind;
    retryAni = anilist;
    if (!loading) {
      setState(() {
        expanded = false;
        loading = true;
        failed = false;
      });
    }
    try {
      final result = await widget.api.load(widget.identity, widget.title,
          bind: bind, anilist: anilist, refresh: refresh);
      if (mounted) {
        setState(() {
          rating = result;
          failed = false;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          failed = true;
          loading = false;
        });
      }
    }
  }

  Future<void> bind({bool ani = false}) async {
    final id = await showAppOptions(context,
        trigger: ani ? other : trigger,
        title: ani ? '绑定 AniList 漫画' : '绑定 Bangumi 书籍',
        options: widget.api.suggestions(widget.identity, anilist: ani),
        searchHint: ani ? '书名或关键词' : '书名、条目链接或 #编号',
        query: cleanBgmTitle(widget.title),
        search: ani ? widget.api.ani.search : widget.api.search);
    if (mounted && id != null) fetch(bind: int.parse(id), anilist: ani);
  }

  Widget _actions(ColorScheme c) {
    Widget source(bool ani) {
      final count =
          widget.api.suggestions(widget.identity, anilist: ani).length;
      final name = ani ? 'AniList' : 'Bangumi';
      return AppInteractiveButton(
          focusNode: ani ? other : trigger,
          onPressed: () => bind(ani: ani),
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(count == 0 ? name : '$name ($count)',
                  style: TextStyle(
                      color: c.primary, fontWeight: FontWeight.w600))));
    }

    return Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (failed)
            AppInteractiveButton(
                onPressed: () =>
                    fetch(bind: retryId, anilist: retryAni, refresh: true),
                child: const Padding(
                    padding: EdgeInsets.all(10), child: Text('重试'))),
          source(false),
          source(true)
        ]);
  }

  Widget _summary(BgmRating r, ThemeData theme, Duration duration) {
    final c = theme.colorScheme;
    final fraction = (r.score / (r.anilist ? 100 : 10)).clamp(0.0, 1.0);
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: c.onSurfaceVariant);
    final tags = Wrap(spacing: 6, runSpacing: 5, children: [
      for (final tag in r.tags.take(3))
        Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
                color: c.primary.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(9)),
            child: Text(tag,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: c.primary, fontWeight: FontWeight.w600)))
    ]);
    return AppInteractiveButton(
        onPressed: () => setState(() => expanded = !expanded),
        radius: 14,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth >=
                  570 * MediaQuery.textScalerOf(context).scale(1);
              final stats = Row(mainAxisSize: MainAxisSize.min, children: [
                if (r.score > 0) ...[
                  Text(
                      r.anilist
                          ? r.score.toStringAsFixed(0)
                          : r.score.toStringAsFixed(1),
                      style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1,
                          height: 1.1,
                          color: c.onSurface)),
                  const SizedBox(width: 10),
                ],
                Flexible(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      if (r.score > 0)
                        Semantics(
                            label: '${r.score} / ${r.anilist ? 100 : 10}',
                            child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (int i = 0; i < 5; i++)
                                            Stack(children: [
                                              Icon(Icons.star_rounded,
                                                  size: 17,
                                                  color: c.onSurface
                                                      .withValues(alpha: .14)),
                                              ClipRect(
                                                  child: Align(
                                                      alignment:
                                                          Alignment.centerLeft,
                                                      widthFactor:
                                                          (fraction * 5 - i)
                                                              .clamp(0.0, 1.0),
                                                      child: Icon(
                                                          Icons.star_rounded,
                                                          size: 17,
                                                          color: c.primary)))
                                            ])
                                        ])))),
                      Text(
                          r.score == 0
                              ? '暂无评分'
                              : '${r.total} 人评分${r.rank > 0 ? " · #${r.rank}" : ""}',
                          style: muted,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis)
                    ]))
              ]);
              final brand = Text('${r.platform}${r.adult ? " · 18+" : ""}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700));
              final arrow = AnimatedRotation(
                  turns:
                      expanded && !InteractionTheme.reduced(context) ? .5 : 0,
                  duration: expanded ? duration : AppMotion.quick(context),
                  curve: expanded ? AppMotion.morphIn : AppMotion.morphOut,
                  child: Icon(
                      expanded && InteractionTheme.reduced(context)
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 21,
                      color: c.onSurfaceVariant));
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      if (wide) ...[
                        brand,
                        Container(
                            width: 1,
                            height: 28,
                            margin: const EdgeInsets.symmetric(horizontal: 18),
                            color: c.outlineVariant)
                      ],
                      if (wide) stats else Expanded(flex: 3, child: stats),
                      if (wide) ...[
                        const SizedBox(width: 20),
                        Expanded(
                            child: Align(
                                alignment: Alignment.centerLeft, child: tags)),
                        if (box.maxWidth >= 850 &&
                            r.name != widget.title &&
                            !expanded) ...[
                          const SizedBox(width: 12),
                          Expanded(
                              flex: 2,
                              child: Text(r.name,
                                  style: muted,
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 1,
                                  textAlign: TextAlign.end)),
                        ],
                        if (box.maxWidth >= 710) ...[
                          const SizedBox(width: 18),
                          Text(expanded ? '收起' : '评分分布',
                              style: theme.textTheme.labelMedium
                                  ?.copyWith(color: c.primary))
                        ]
                      ] else ...[
                        const SizedBox(width: 8),
                        Flexible(
                            flex: 2,
                            child: Align(
                                alignment: Alignment.centerRight, child: brand))
                      ],
                      const SizedBox(width: 8),
                      arrow
                    ]),
                    if (!wide && r.tags.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      tags
                    ]
                  ]);
            })));
  }

  Widget _details(BgmRating r, ThemeData theme) {
    final c = theme.colorScheme;
    return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Divider(height: 16, color: c.outlineVariant.withValues(alpha: .6)),
          Text(r.name, style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          for (int i = 10; i >= 1; i--)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  SizedBox(
                      width: 34,
                      child: Text(r.anilist ? '${i * 10}' : '$i',
                          style: theme.textTheme.labelMedium)),
                  Expanded(
                      child: LinearProgressIndicator(
                          borderRadius: BorderRadius.circular(6),
                          minHeight: 6,
                          backgroundColor: c.onSurface.withValues(alpha: .08),
                          value: r.total == 0 ? 0 : r.count[i - 1] / r.total)),
                  SizedBox(
                      width: 62,
                      child: Text('${r.count[i - 1]}',
                          textAlign: TextAlign.end,
                          style: theme.textTheme.labelMedium))
                ])),
          const SizedBox(height: 8),
          Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text('更换绑定', style: theme.textTheme.bodySmall),
                _actions(c)
              ])
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), c = theme.colorScheme;
    final duration = AppMotion.standard(context);
    final reverseDuration = AppMotion.quick(context);
    final reduced = InteractionTheme.reduced(context);
    final r = rating;
    final suggestions = widget.api.suggestions(widget.identity).isNotEmpty ||
        widget.api.suggestions(widget.identity, anilist: true).isNotEmpty;
    return FocusTraversalGroup(
        child: Container(
            margin: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(
                color: Color.alphaBlend(
                    c.primary.withValues(
                        alpha:
                            theme.brightness == Brightness.dark ? .075 : .035),
                    c.surface),
                borderRadius: BorderRadius.circular(15),
                border:
                    Border.all(color: c.outlineVariant.withValues(alpha: .45))),
            child: AnimatedSize(
                duration: reduced ? Duration.zero : duration,
                reverseDuration: reduced ? Duration.zero : reverseDuration,
                curve: AppMotion.morphIn,
                alignment: Alignment.topCenter,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (r != null) _summary(r, theme, duration),
                      if (loading || failed || r == null)
                        Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      child: Text(
                                          loading
                                              ? '正在查询评分…'
                                              : failed
                                                  ? '暂时无法获取评分'
                                                  : suggestions
                                                      ? '找到相近作品，选择平台绑定'
                                                      : '未匹配评分，选择平台搜索',
                                          style: theme.textTheme.bodyMedium)),
                                  if (!loading) _actions(c)
                                ])),
                      AnimatedSwitcher(
                          duration: duration,
                          reverseDuration: reverseDuration,
                          switchInCurve: AppMotion.morphIn,
                          switchOutCurve: AppMotion.morphOut,
                          layoutBuilder: (current, previous) =>
                              Stack(alignment: Alignment.topLeft, children: [
                                for (final child in previous)
                                  Positioned.fill(
                                      child: IgnorePointer(
                                          child: ExcludeFocus(
                                              child: ClipRect(
                                                  child: OverflowBox(
                                                      alignment:
                                                          Alignment.topCenter,
                                                      minHeight: 0,
                                                      maxHeight:
                                                          double.infinity,
                                                      child: child))))),
                                if (current != null) current
                              ]),
                          child: expanded && r != null && !failed && !loading
                              ? _details(r, theme)
                              : const SizedBox.shrink())
                    ]))));
  }
}
