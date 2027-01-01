import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../components/input_mode.dart';
import '../components/motion.dart';
import '../suwayomi/gamepad_console.dart';
import '../suwayomi/xbox_gamepad_service.dart';
import 'extension_host.dart';
import 'library.dart';

Future<void> showConsoleQuickPreview({
  required BuildContext context,
  required Library lib,
  required JsonMap book,
  VoidCallback? onRead,
  VoidCallback? onDetail,
}) {
  return showAppMotionDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.72),
    beginScale: 0.94,
    builder: (dialogContext) => _ConsoleQuickPreviewDialog(
      lib: lib,
      book: book,
      onRead: onRead,
      onDetail: onDetail,
    ),
  );
}

class _ConsoleQuickPreviewDialog extends StatefulWidget {
  const _ConsoleQuickPreviewDialog({
    required this.lib,
    required this.book,
    this.onRead,
    this.onDetail,
  });

  final Library lib;
  final JsonMap book;
  final VoidCallback? onRead;
  final VoidCallback? onDetail;

  @override
  State<_ConsoleQuickPreviewDialog> createState() =>
      _ConsoleQuickPreviewDialogState();
}

class _ConsoleQuickPreviewDialogState
    extends State<_ConsoleQuickPreviewDialog> {
  static const String _kNoChaptersNote =
      '暂无可试读章节，按 A 直接阅读或按 X 打开详情';

  late JsonMap _book;
  JsonMap? _chapter;
  List<JsonMap> _pages = const <JsonMap>[];
  int _pageIndex = 0;

  bool _loadingChapter = true;
  bool _loadingPage = false;
  bool _coverFallback = false;
  bool _closing = false;
  String? _statusNote;
  String? _pageError;

  Uint8List? _coverBytes;
  final Map<int, Uint8List> _pageCache = <int, Uint8List>{};
  int _pageLoadToken = 0;

  @override
  void initState() {
    super.initState();
    _book = Map<String, dynamic>.from(widget.book);
    final pad = XboxGamepadService.instance;
    pad.previewLocked.value = true;
    pad.previewPageSteps.add(_stepPage);
    pad.previewCloseHandlers.add(_close);
    pad.previewReadHandlers.add(_triggerRead);
    pad.previewDetailHandlers.add(_triggerDetail);
    _loadPreview();
  }

  @override
  void dispose() {
    final pad = XboxGamepadService.instance;
    pad.previewPageSteps.remove(_stepPage);
    pad.previewCloseHandlers.remove(_close);
    pad.previewReadHandlers.remove(_triggerRead);
    pad.previewDetailHandlers.remove(_triggerDetail);
    if (pad.previewCloseHandlers.isEmpty) {
      pad.previewLocked.value = false;
    }
    _pageCache.clear();
    super.dispose();
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  static JsonMap? _pickPreviewChapter(List<JsonMap> chapters) {
    if (chapters.isEmpty) return null;
    final unfinished = chapters.where((c) => _asInt(c['finished']) != 1);
    JsonMap? latestVisited;
    for (final c in unfinished) {
      final visited = _asInt(c['visited']);
      if (visited > 0 && visited > _asInt(latestVisited?['visited'])) {
        latestVisited = c;
      }
    }
    if (latestVisited != null) return latestVisited;
    if (unfinished.isNotEmpty) return unfinished.first;
    return chapters.first;
  }

  Future<void> _loadPreview() async {
    int? bookId = _book['id'] is int && (_book['id'] as int) > 0
        ? _book['id'] as int
        : null;
    final source = (_book['source'] as String?) ?? '';
    final url = (_book['url'] as String?) ?? '';

    if (bookId != null) {
      try {
        _book = widget.lib.book(bookId);
      } catch (_) {}
    } else if (source.isNotEmpty && url.isNotEmpty) {
      final existing = widget.lib.rows(
        'SELECT * FROM books WHERE source=? AND url=?',
        [source, url],
      ).firstOrNull;
      if (existing != null && existing['id'] is int) {
        bookId = existing['id'] as int;
        _book = existing;
      }
    }

    List<JsonMap> chapters =
        bookId != null ? widget.lib.chapters(bookId) : <JsonMap>[];

    if (chapters.isEmpty && source.isNotEmpty && source != 'local') {
      if (bookId != null) {
        try {
          await widget.lib.fetchDetails(_book);
        } catch (_) {}
        if (!mounted) return;
        chapters = widget.lib.chapters(bookId);
      }
      if (chapters.isEmpty && url.isNotEmpty) {
        try {
          final addedId = await widget.lib.add(_book, favorite: false);
          if (!mounted) return;
          bookId = addedId;
          _book = widget.lib.book(addedId);
          chapters = widget.lib.chapters(addedId);
        } catch (_) {}
      }
    }

    if (!mounted) return;

    final chosen = _pickPreviewChapter(chapters);
    if (chosen == null) {
      await _enterCoverFallback(_kNoChaptersNote);
      return;
    }

    try {
      final pages = await widget.lib.pages(_book, chosen);
      if (!mounted) return;
      if (pages.isEmpty) {
        await _enterCoverFallback(_kNoChaptersNote);
        return;
      }

      int startIndex = 0;
      if (_asInt(chosen['visited']) > 0 && _asInt(chosen['finished']) != 1) {
        final savedPage = _asInt(chosen['page']);
        if (savedPage > 1) {
          startIndex = (savedPage - 1).clamp(0, pages.length - 1);
        }
      }

      setState(() {
        _chapter = chosen;
        _pages = pages;
        _pageIndex = startIndex;
        _loadingChapter = false;
        _coverFallback = false;
        _statusNote = null;
      });
      await _loadPage(startIndex);
    } catch (_) {
      if (!mounted) return;
      await _enterCoverFallback(_kNoChaptersNote);
    }
  }

  Future<void> _enterCoverFallback(String note) async {
    Uint8List? bytes = widget.lib.cachedCoverBytes(_book);
    if (bytes == null) {
      try {
        bytes = await widget.lib.coverBytes(_book);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _loadingChapter = false;
      _loadingPage = false;
      _coverFallback = true;
      _coverBytes = bytes;
      _statusNote = note;
    });
  }

  Future<void> _loadPage(int index) async {
    final chapter = _chapter;
    if (chapter == null || index < 0 || index >= _pages.length) return;

    final token = ++_pageLoadToken;
    if (_pageCache.containsKey(index)) {
      if (!mounted) return;
      setState(() {
        _loadingPage = false;
        _pageError = null;
      });
      _prefetchPage(index + 1);
      return;
    }

    setState(() {
      _loadingPage = true;
      _pageError = null;
    });

    try {
      final bytes = await widget.lib.image(
        _book,
        chapter,
        _pages[index],
        index,
      );
      if (!mounted || token != _pageLoadToken) return;
      _putPageCache(index, bytes);
      setState(() {
        _loadingPage = false;
        _pageError = null;
      });
      _prefetchPage(index + 1);
    } catch (e) {
      if (!mounted || token != _pageLoadToken) return;
      setState(() {
        _loadingPage = false;
        _pageError = '页面加载失败，可翻页或重试';
      });
    }
  }

  void _putPageCache(int index, Uint8List bytes) {
    _pageCache[index] = bytes;
    if (_pageCache.length > 8) {
      int? farthestKey;
      int maxDist = -1;
      for (final k in _pageCache.keys) {
        final dist = (k - _pageIndex).abs();
        if (dist > maxDist) {
          maxDist = dist;
          farthestKey = k;
        }
      }
      if (farthestKey != null && farthestKey != index) {
        _pageCache.remove(farthestKey);
      }
    }
  }

  void _prefetchPage(int index) {
    final chapter = _chapter;
    if (chapter == null ||
        index < 0 ||
        index >= _pages.length ||
        _pageCache.containsKey(index)) {
      return;
    }
    widget.lib.image(_book, chapter, _pages[index], index).then((bytes) {
      if (mounted) _putPageCache(index, bytes);
    }).catchError((_) {});
  }

  bool _stepPage(int delta) {
    if (!mounted || delta == 0) return false;
    if (_pages.isEmpty) return true;
    final next = (_pageIndex + delta).clamp(0, _pages.length - 1);
    if (next == _pageIndex) return true;
    setState(() => _pageIndex = next);
    _loadPage(next);
    return true;
  }

  void _close() {
    if (!mounted || _closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _triggerRead() {
    if (!mounted || _closing) return;
    _closing = true;
    Navigator.of(context).pop();
    final cb = widget.onRead ?? widget.onDetail;
    cb?.call();
  }

  void _triggerDetail() {
    if (!mounted || _closing) return;
    _closing = true;
    Navigator.of(context).pop();
    widget.onDetail?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final dialogWidth = (size.width * 0.74).clamp(360.0, 980.0);
    final dialogHeight = (size.height * 0.82).clamp(360.0, 760.0);

    final title = (_book['title'] as String?)?.trim().isNotEmpty == true
        ? (_book['title'] as String).trim()
        : '快速预览';
    final chapterName = (_chapter?['name'] as String?)?.trim() ?? '';
    final currentBytes = _pageCache[_pageIndex];

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        width: dialogWidth,
        height: dialogHeight,
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.45),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.36),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // Top bar
            Container(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                border: Border(
                  bottom: BorderSide(
                    color: cs.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: cs.onSurface,
                          ),
                        ),
                        if (chapterName.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            chapterName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (_pages.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '第 ${_pageIndex + 1} / ${_pages.length} 页',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                    onPressed: _close,
                    tooltip: '关闭',
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),

            // Center preview stage
            Expanded(
              child: Container(
                width: double.infinity,
                color: cs.surfaceContainerLowest,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: _buildCenterContent(cs, currentBytes),
                    ),
                    if (_pages.length > 1) ...[
                      Positioned(
                        left: 12,
                        child: _PreviewEdgeButton(
                          icon: Icons.chevron_left_rounded,
                          enabled: _pageIndex > 0,
                          tooltip: '上一页',
                          onTap: () => _stepPage(-1),
                        ),
                      ),
                      Positioned(
                        right: 12,
                        child: _PreviewEdgeButton(
                          icon: Icons.chevron_right_rounded,
                          enabled: _pageIndex < _pages.length - 1,
                          tooltip: '下一页',
                          onTap: () => _stepPage(1),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Bottom hint bar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                border: Border(
                  top: BorderSide(
                    color: cs.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Center(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    PadKeyHint('RS', '翻页', cs.onSurface),
                    PadKeyHint('LB / RB', '翻页', cs.onSurface),
                    PadKeyHint('A', '开始阅读', cs.primary),
                    const PadKeyHint('X', '作品详情', Color(0xff92c3ff)),
                    const PadKeyHint('B', '关闭', Color(0xffff9a99)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCenterContent(ColorScheme cs, Uint8List? currentBytes) {
    if (_loadingChapter) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_coverFallback) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: _coverBytes != null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _coverBytes!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    )
                  : Icon(
                      Icons.menu_book_rounded,
                      size: 64,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                    ),
            ),
            if (_statusNote != null) ...[
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  _statusNote!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (_loadingPage && currentBytes == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_pageError != null && currentBytes == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, size: 48, color: cs.error),
            const SizedBox(height: 10),
            Text(
              _pageError!,
              style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _loadPage(_pageIndex),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      );
    }

    if (currentBytes != null) {
      final reduced = InteractionTheme.reduced(context);
      return Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 56, vertical: 10),
            child: AnimatedSwitcher(
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              switchInCurve: AppMotion.morphIn,
              switchOutCurve: AppMotion.morphOut,
              child: Image.memory(
                currentBytes,
                key: ValueKey(_pageIndex),
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
          if (_loadingPage)
            const Positioned(
              bottom: 14,
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            ),
        ],
      );
    }

    return const Center(child: CircularProgressIndicator());
  }
}

class _PreviewEdgeButton extends StatelessWidget {
  const _PreviewEdgeButton({
    required this.icon,
    required this.enabled,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 0.92 : 0.28,
      child: Material(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.84),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          onPressed: enabled ? onTap : null,
          tooltip: tooltip,
          iconSize: 28,
          icon: Icon(icon, color: cs.onSurface),
        ),
      ),
    );
  }
}
