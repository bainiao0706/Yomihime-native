import 'dart:io' as io;
import 'package:path/path.dart' as path;
import 'package:pica_comic/suwayomi/suwayomi_models.dart' show SuwayomiChapter;
import 'package:pica_comic/suwayomi/suwayomi_calendar_page.dart'
    show estimateUploadDates, MangaUpdateEstimate;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/image_loader/avif_decoder.dart';
import 'package:pica_comic/foundation/image_loader/stream_image_provider.dart';
import 'package:pica_comic/foundation/image_manager.dart' show DownloadProgress;
import 'package:pica_comic/suwayomi/suwayomi_context_menu.dart';

import 'package:url_launcher/url_launcher.dart';
import 'extension_host.dart';
import 'lang_flag.dart';
import 'library.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

export 'package:pica_comic/suwayomi/suwayomi_context_menu.dart'
    show SuwayomiMenuItem, copyMangaTitle;

/// Pass a native directory path to Explorer. File URIs can be dispatched
/// to the wrong handler and may contain percent-encoded folder names.
Future<String?> openClassicDirectory(io.Directory? dir) async {
  if (dir == null) return '找不到下载目录，文件可能已被移动或删除';
  try {
    if (!await dir.exists()) return '下载目录不存在：${dir.path}';
    if (io.Platform.isWindows) {
      final windows = io.Platform.environment['SystemRoot'] ?? r'C:\Windows';
      await io.Process.start(
        path.join(windows, 'explorer.exe'),
        [path.normalize(dir.absolute.path)],
        mode: io.ProcessStartMode.detached,
        runInShell: false,
      );
      return null;
    }
    if (await launchUrl(dir.uri)) return null;
  } on Exception {
    // Report the actual local directory so it can still be found manually.
  }
  return '无法打开文件目录：${dir.path}';
}

Uri? classicBookUri(String raw, {String? base}) {
  if (raw.trim().isEmpty) return null;
  final ref = Uri.tryParse(raw.trim());
  if (ref == null) return null;
  final uri = ref.hasScheme ? ref : Uri.tryParse(base ?? '')?.resolveUri(ref);
  if (uri == null ||
      !const ['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

Future<void> openClassicBookWebsite(
    BuildContext context, Library lib, JsonMap book) async {
  final prefs = SuwayomiService.instance;
  bool blocked() =>
      !context.mounted || (prefs.appLockEnabled && !prefs.appUnlocked);
  if (blocked() || book['source'] == 'local') return;
  try {
    final raw = book['url']?.toString() ?? '';
    var uri = classicBookUri(raw);
    if (uri == null && Uri.tryParse(raw)?.hasScheme == false) {
      final site = await lib.site(book['source']);
      uri = classicBookUri(raw, base: site['url']?.toString());
    }
    if (blocked()) return;
    if (uri != null &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {
    // The source may not publish a web address.
  }
  if (context.mounted && !blocked()) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('无法打开作品网页')));
  }
}

int _coverGeneration = 0;
const int _maxClassicCoverCacheEntries = 160;
final Map<String, Uint8List> _classicCoverCache = <String, Uint8List>{};
final Map<String, Future<Uint8List?>> _classicCoverInFlight =
    <String, Future<Uint8List?>>{};

/// Clears the in-memory decoded cover cache used by classic embedded widgets.
Future<void> clearClassicCoverThumbCache() async {
  _coverGeneration++;
  _classicCoverCache.clear();
  _classicCoverInFlight.clear();
}

String _classicCoverKey(Library lib, JsonMap book) {
  final source = (book['source'] as String?) ?? '';
  final cover = (book['cover'] as String?) ?? '';
  final id = book['id'] ?? book['url'] ?? '';
  return '$_coverGeneration|${identityHashCode(lib)}|$id|$source|$cover';
}

Uint8List? _getClassicCachedCover(String key) {
  final hit = _classicCoverCache.remove(key);
  if (hit != null) {
    _classicCoverCache[key] = hit;
  }
  return hit;
}

void _putClassicCachedCover(String key, Uint8List bytes) {
  _classicCoverCache.remove(key);
  _classicCoverCache[key] = bytes;
  while (_classicCoverCache.length > _maxClassicCoverCacheEntries) {
    _classicCoverCache.remove(_classicCoverCache.keys.first);
  }
}

Future<Uint8List?> _loadClassicCoverBytes(
  Library lib,
  JsonMap book,
  String key,
) {
  final cached = _getClassicCachedCover(key) ?? lib.cachedCoverBytes(book);
  if (cached != null) return Future<Uint8List?>.value(cached);
  final generation = _coverGeneration;
  return _classicCoverInFlight.putIfAbsent(
      key,
      () => Future<Uint8List?>.microtask(() async {
            try {
              Uint8List? decoded;
              final coverUrl = (book['cover'] as String?) ?? '';
              final source = (book['source'] as String?) ?? '';
              if (coverUrl.isNotEmpty) {
                decoded = await lib.coverBytes(book);
              } else if (source == 'local' && book['id'] is int) {
                final chapters = lib.chapters(book['id'] as int);
                if (chapters.isNotEmpty) {
                  final firstChapter = chapters.first;
                  final pages = await lib.pages(book, firstChapter);
                  if (pages.isNotEmpty) {
                    decoded =
                        await lib.image(book, firstChapter, pages.first, 0);
                  }
                }
              }
              if (decoded != null && decoded.isNotEmpty) {
                if (generation == _coverGeneration) {
                  _putClassicCachedCover(key, decoded);
                }
                return decoded;
              }
              return null;
            } catch (_) {
              return null;
            } finally {
              _classicCoverInFlight.remove(key);
            }
          }));
}

bool _isAmoledSurface(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark &&
      (theme.scaffoldBackgroundColor == Colors.black ||
          theme.colorScheme.surface == Colors.black);
}

/// Centers a page body horizontally and constrains its maximum width.
Widget classicCenteredBody({
  required Widget child,
  double maxWidth = 1040,
}) {
  return Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );
}

/// Shared card surface color matching the classic Suwayomi UI palette.
Color classicCardSurface(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  if (_isAmoledSurface(context)) return const Color(0xFF0E0E12);
  return isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest;
}

/// Shared subtle hairline border color adapted to light, dark, and AMOLED themes.
Color classicSubtleBorder(BuildContext context, {double alpha = 1.0}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  if (_isAmoledSurface(context)) {
    return Colors.white.withValues(alpha: 0.10 * alpha);
  }
  return isDark
      ? Colors.white.withValues(alpha: 0.08 * alpha)
      : cs.outlineVariant.withValues(alpha: 0.55 * alpha);
}

/// Compact rounded pill badge used for metadata labels and status tags.
Widget classicMetaPill(
  BuildContext context,
  String text, {
  Color? bg,
  Color? fg,
  IconData? icon,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final effectiveFg = fg ?? cs.onSurfaceVariant;
  final effectiveBg = bg ??
      (isDark
          ? Colors.white.withValues(alpha: 0.08)
          : cs.surfaceContainerHighest.withValues(alpha: 0.72));
  return Container(
    padding: padding,
    decoration: BoxDecoration(
      color: effectiveBg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: fg != null
            ? fg.withValues(alpha: 0.25)
            : classicSubtleBorder(context, alpha: 0.8),
        width: 0.6,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 11.5, color: effectiveFg),
          const SizedBox(width: 3),
        ],
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              height: 1.15,
              color: effectiveFg,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Framed square container for source/extension icons.
Widget classicSourceIconFrame(
  BuildContext context, {
  Widget? child,
  IconData fallback = Icons.public_rounded,
  double size = 40,
}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Container(
    width: size,
    height: size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : cs.surfaceContainerHighest.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(size * 0.25),
      border: Border.all(color: classicSubtleBorder(context), width: 0.7),
    ),
    child: child != null
        ? Padding(
            padding: const EdgeInsets.all(3),
            child: child,
          )
        : Icon(fallback, size: size * 0.5, color: cs.primary),
  );
}

/// Rounded cover thumbnail backed by the shared in-memory cover cache.
Widget classicCoverThumb(
  BuildContext context,
  Library lib,
  JsonMap book, {
  double width = 44,
  double height = 60,
  double radius = 8,
}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final cacheWidth = (width * dpr).round().clamp(120, 720);
  return Container(
    width: width,
    height: height,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : cs.surfaceContainerHighest.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: classicSubtleBorder(context), width: 0.6),
    ),
    child: _ClassicCoverImage(
      library: lib,
      book: book,
      cacheWidth: cacheWidth,
      fallback: Center(
        child: Icon(Icons.menu_book_outlined, size: 18, color: cs.outline),
      ),
    ),
  );
}

/// Blurred full-width cover backdrop fading cleanly into the page scaffold background.
Widget classicCoverBackdrop(
  BuildContext context,
  Library lib,
  JsonMap book, {
  double height = 340,
}) {
  final theme = Theme.of(context);
  final bg = theme.scaffoldBackgroundColor;
  final isDark = theme.brightness == Brightness.dark;
  return SizedBox(
    height: height,
    width: double.infinity,
    child: ClipRect(
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.0, 0.35, 0.72, 1.0],
            colors: [
              bg.withValues(alpha: isDark ? 0.42 : 0.46),
              bg.withValues(alpha: isDark ? 0.62 : 0.68),
              bg.withValues(alpha: 0.90),
              bg,
            ],
          ),
        ),
        child: RepaintBoundary(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: 26,
              sigmaY: 26,
              tileMode: TileMode.clamp,
            ),
            child: _ClassicCoverImage(
              library: lib,
              book: book,
              cacheWidth: 160,
              fallback: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Centered empty-state panel matching the classic Suwayomi visual style.
Widget classicEmptyState(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
  String? actionLabel,
  IconData? actionIcon,
  VoidCallback? onAction,
}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: isDark ? 0.12 : 0.08),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: cs.primary.withValues(alpha: isDark ? 0.22 : 0.14),
                width: 1,
              ),
            ),
            child: Icon(
              icon,
              size: 32,
              color: cs.primary.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: onAction,
              icon: Icon(actionIcon ?? Icons.add_rounded, size: 18),
              label: Text(actionLabel),
            ),
          ],
        ],
      ),
    ),
  );
}

/// Rounded grouped settings/action card with inset hairline dividers.
Widget classicGroupCard(
  BuildContext context, {
  required List<Widget> children,
}) {
  return Material(
    color: classicCardSurface(context),
    shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: classicSubtleBorder(context), width: 0.9)),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              indent: 66,
              endIndent: 16,
              color: classicSubtleBorder(context, alpha: 0.7),
            ),
          children[i],
        ],
      ],
    ),
  );
}

/// Tinted 36x36 rounded icon badge for grouped list tiles.
Widget classicIconBadge(
  BuildContext context,
  IconData icon, {
  Color? color,
}) {
  final cs = Theme.of(context).colorScheme;
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final tint = color ?? cs.primary;
  return Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: tint.withValues(alpha: isDark ? 0.14 : 0.09),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(
        color: tint.withValues(alpha: isDark ? 0.22 : 0.14),
        width: 0.7,
      ),
    ),
    child: Icon(icon, size: 19, color: tint),
  );
}

/// Shared right-click / context menu helper delegating to [showSuwayomiContextMenu].
Future<String?> showClassicContextMenu(
  BuildContext context,
  Offset globalPosition,
  List<SuwayomiMenuItem<String>> items,
) async {
  final result = await showSuwayomiContextMenu<String>(
    context: context,
    globalPosition: globalPosition,
    items: items,
  );
  final prefs = SuwayomiService.instance;
  if (!context.mounted || (prefs.appLockEnabled && !prefs.appUnlocked)) {
    return null;
  }
  return result;
}

JsonMap? classicResumeChapter(List<JsonMap> chapters) {
  final unfinished = chapters.where((c) => c['finished'] != 1);
  JsonMap? latest;
  for (final c in unfinished) {
    if ((c['visited'] as int? ?? 0) > (latest?['visited'] as int? ?? 0)) {
      latest = c;
    }
  }
  return latest ?? unfinished.firstOrNull ?? chapters.lastOrNull;
}

class _ClassicCoverImage extends StatefulWidget {
  const _ClassicCoverImage({
    required this.library,
    required this.book,
    required this.cacheWidth,
    required this.fallback,
  });

  final Library library;
  final JsonMap book;
  final int cacheWidth;
  final Widget fallback;

  @override
  State<_ClassicCoverImage> createState() => _ClassicCoverImageState();
}

class _ClassicCoverImageState extends State<_ClassicCoverImage> {
  late String _key;
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _syncSource();
  }

  @override
  void didUpdateWidget(covariant _ClassicCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextKey = _classicCoverKey(widget.library, widget.book);
    if (nextKey != _key) {
      _syncSource();
    }
  }

  void _syncSource() {
    _key = _classicCoverKey(widget.library, widget.book);
    if (_getClassicCachedCover(_key) != null) {
      _future = null;
    } else {
      _future = _loadClassicCoverBytes(widget.library, widget.book, _key);
    }
  }

  Widget _buildImage(Uint8List bytes) {
    if (isAvifBytes(bytes)) {
      final streamKey = 'classic-cover:$_key:${identityHashCode(bytes)}';
      return Image(
        key: ValueKey(streamKey),
        image: StreamImageProvider(
          () => Stream.value(
            DownloadProgress(bytes.length, bytes.length, streamKey, '', bytes),
          ),
          streamKey,
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }
    return Image.memory(
      bytes,
      key: ValueKey(_key),
      cacheWidth: widget.cacheWidth,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => widget.fallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cached = _getClassicCachedCover(_key);
    if (cached != null) {
      return _buildImage(cached);
    }
    final future = _future;
    if (future == null) return widget.fallback;
    return FutureBuilder<Uint8List?>(
      key: ValueKey(_key),
      future: future,
      builder: (_, snapshot) {
        final data = snapshot.data;
        if (data == null || data.isEmpty) return widget.fallback;
        return _buildImage(data);
      },
    );
  }
}

/// Classic manga grid card with full-bleed cover, hover elevation, badges, and selection overlay.
class ClassicMangaCard extends StatefulWidget {
  const ClassicMangaCard({
    super.key,
    required this.library,
    required this.book,
    this.title,
    this.unreadCount,
    this.downloadedCount,
    this.isLocal = false,
    this.inLibrary = false,
    this.langBadge,
    this.sourceBadge,
    this.sourceIconPath,
    this.sourceIconUrl,
    this.categoryTag,
    this.showTitleOverlay = true,
    this.showSourceBadge = false,
    this.selected = false,
    this.selectMode = false,
    this.compact = false,
    this.borderRadius = 12,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapUp,
    this.onQuickRead,
  });

  final Library library;
  final JsonMap book;
  final String? title;
  final int? unreadCount;
  final int? downloadedCount;
  final bool isLocal;
  final bool inLibrary;
  final String? langBadge;
  final String? sourceBadge;
  final String? sourceIconPath;
  final String? sourceIconUrl;
  final String? categoryTag;
  final bool showTitleOverlay;
  final bool showSourceBadge;
  final bool selected;
  final bool selectMode;
  final bool compact;
  final double borderRadius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;
  final VoidCallback? onQuickRead;

  @override
  State<ClassicMangaCard> createState() => _ClassicMangaCardState();
}

class _ClassicMangaCardState extends State<ClassicMangaCard> {
  bool _hovered = false;

  Widget _badgePill(String text, Color background, Color foreground) {
    return Container(
      height: 19,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: background,
        shape: StadiumBorder(
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.22),
            width: 0.6,
          ),
        ),
        shadows: const [
          BoxShadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 1)),
        ],
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foreground,
          fontSize: 10.5,
          height: 1.05,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildSourceBadge(Color darkPill) {
    final label = widget.sourceBadge!;
    final path = widget.sourceIconPath?.trim() ?? '';
    final url = widget.sourceIconUrl?.trim() ?? '';
    final isHttp = url.startsWith('http://') || url.startsWith('https://');

    if (path.isEmpty && !isHttp) {
      return Flexible(child: _badgePill(label, darkPill, Colors.white));
    }

    Widget errorTextFallback() => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 96),
          child: _badgePill(label, darkPill, Colors.white),
        );

    Widget iconFrame(Widget child) => Tooltip(
          message: label,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: darkPill,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
                width: 0.6,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: child,
            ),
          ),
        );

    Widget networkIcon() => Image.network(
          url,
          width: 18,
          height: 18,
          cacheWidth: 48,
          cacheHeight: 48,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (_, child, __, ___) => iconFrame(child),
          errorBuilder: (_, __, ___) => errorTextFallback(),
        );

    if (path.isNotEmpty) {
      return Image.file(
        io.File(path),
        width: 18,
        height: 18,
        cacheWidth: 48,
        cacheHeight: 48,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (_, child, __, ___) => iconFrame(child),
        errorBuilder: (_, __, ___) =>
            isHttp ? networkIcon() : errorTextFallback(),
      );
    }

    return networkIcon();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const dlGreen = Color(0xFF1F6F36);
    const darkPill = Color(0xCC121216);
    const duration = Duration(milliseconds: 180);

    final displayTitle =
        widget.title ?? (widget.book['title'] as String?) ?? '';
    final unread = widget.unreadCount ?? 0;
    final downloaded = widget.downloadedCount ?? 0;
    final hasLeftBadge = unread > 0 || downloaded > 0;
    final hasLang = widget.langBadge != null && widget.langBadge!.isNotEmpty;
    final hasSource = widget.showSourceBadge &&
        widget.sourceBadge != null &&
        widget.sourceBadge!.isNotEmpty;
    final hasRightBadge =
        widget.isLocal || widget.inLibrary || hasLang || hasSource;
    final showSelectOverlay = widget.selectMode || widget.selected;
    final radius = BorderRadius.circular(widget.borderRadius);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedScale(
          scale: _hovered && !showSelectOverlay ? 1.016 : 1.0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: classicCardSurface(context),
              borderRadius: radius,
              boxShadow: [
                if (_hovered) ...[
                  BoxShadow(
                    color: cs.primary.withValues(alpha: isDark ? 0.24 : 0.16),
                    blurRadius: 16,
                    spreadRadius: -1,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.18),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ] else if (!isDark)
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
              ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final dpr = MediaQuery.devicePixelRatioOf(context);
                        final targetW = constraints.maxWidth.isFinite
                            ? (constraints.maxWidth * dpr)
                                .round()
                                .clamp(120, 720)
                            : 360;
                        return _ClassicCoverImage(
                          library: widget.library,
                          book: widget.book,
                          cacheWidth: targetW,
                          fallback: Center(
                            child: Icon(
                              Icons.menu_book_outlined,
                              color: cs.outline,
                              size: 30,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (widget.showTitleOverlay)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: widget.compact
                            ? const EdgeInsets.fromLTRB(7, 36, 7, 7)
                            : const EdgeInsets.fromLTRB(9, 44, 9, 9),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.34, 0.68, 1.0],
                            colors: [
                              Colors.transparent,
                              Color(0x28000000),
                              Color(0x9C000000),
                              Color(0xE8000000),
                            ],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.categoryTag != null &&
                                widget.categoryTag!.isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(bottom: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    width: 0.5,
                                  ),
                                ),
                                child: Text(
                                  widget.categoryTag!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: Text(
                                    displayTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: widget.compact ? 11.4 : 12.2,
                                      height: 1.28,
                                      fontWeight: FontWeight.w600,
                                      shadows: const [
                                        Shadow(
                                          color: Colors.black54,
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (widget.onQuickRead != null &&
                                    !showSelectOverlay)
                                  const SizedBox(width: 30),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (hasLeftBadge || hasRightBadge)
                    Positioned(
                      top: 6,
                      left: 6,
                      right: 6,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (hasLeftBadge)
                            Flexible(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (unread > 0)
                                    _badgePill(
                                      '$unread',
                                      cs.primary,
                                      cs.onPrimary,
                                    ),
                                  if (unread > 0 && downloaded > 0)
                                    const SizedBox(width: 3),
                                  if (downloaded > 0)
                                    _badgePill(
                                      '$downloaded',
                                      dlGreen,
                                      Colors.white,
                                    ),
                                ],
                              ),
                            ),
                          const Spacer(),
                          if (hasRightBadge)
                            Flexible(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (widget.inLibrary)
                                    Flexible(
                                      child: _badgePill(
                                        '在书架',
                                        const Color(0xCC1F6F36),
                                        Colors.white,
                                      ),
                                    ),
                                  if (widget.inLibrary &&
                                      (widget.isLocal || hasLang || hasSource))
                                    const SizedBox(width: 3),
                                  if (widget.isLocal)
                                    Flexible(
                                      child: _badgePill(
                                        '本地',
                                        darkPill,
                                        Colors.white,
                                      ),
                                    ),
                                  if (widget.isLocal && (hasLang || hasSource))
                                    const SizedBox(width: 3),
                                  if (hasLang)
                                    Container(
                                      padding: const EdgeInsets.all(2.5),
                                      decoration: BoxDecoration(
                                        color: darkPill,
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.22),
                                          width: 0.6,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black38,
                                            blurRadius: 4,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                      child: Tooltip(
                                        message:
                                            langDisplayName(widget.langBadge!),
                                        child: LanguageFlagIcon(
                                          lang: widget.langBadge!,
                                          width: 18,
                                          height: 12,
                                        ),
                                      ),
                                    ),
                                  if (hasLang && hasSource)
                                    const SizedBox(width: 4),
                                  if (hasSource) _buildSourceBadge(darkPill),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  Positioned.fill(
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: widget.onTap,
                        onLongPress: widget.onLongPress,
                        splashColor: cs.primary.withValues(alpha: 0.16),
                        hoverColor: Colors.white.withValues(alpha: 0.04),
                      ),
                    ),
                  ),
                  if (widget.onQuickRead != null &&
                      widget.showTitleOverlay &&
                      !showSelectOverlay)
                    Positioned(
                      right: widget.compact ? 7 : 9,
                      bottom: widget.compact ? 7 : 9,
                      child: Material(
                        color: Colors.black.withValues(alpha: 0.52),
                        shape: CircleBorder(
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.28),
                            width: 0.7,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: widget.onQuickRead,
                          child: const SizedBox(
                            width: 26,
                            height: 26,
                            child: Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (showSelectOverlay)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: widget.selected
                                ? cs.primary.withValues(alpha: 0.22)
                                : Colors.black26,
                          ),
                          child: Align(
                            alignment: Alignment.bottomRight,
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                widget.selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color:
                                    widget.selected ? cs.primary : Colors.white,
                                size: 22,
                                shadows: const [
                                  Shadow(
                                    color: Colors.black54,
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(
                            color: widget.selected
                                ? cs.primary
                                : _hovered
                                    ? cs.primary.withValues(alpha: 0.45)
                                    : classicSubtleBorder(context, alpha: 0.9),
                            width: widget.selected
                                ? 2.5
                                : _hovered
                                    ? 1.4
                                    : 0.7,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontal continue-reading card showing cover thumbnail, progress bar, and play button.
class ClassicContinueReadingCard extends StatefulWidget {
  const ClassicContinueReadingCard({
    super.key,
    required this.library,
    required this.book,
    required this.chapterName,
    required this.page,
    required this.totalPages,
    this.onTap,
    this.onSecondaryTapUp,
  });

  final Library library;
  final JsonMap book;
  final String chapterName;
  final int page;
  final int totalPages;
  final VoidCallback? onTap;
  final GestureTapUpCallback? onSecondaryTapUp;

  @override
  State<ClassicContinueReadingCard> createState() =>
      _ClassicContinueReadingCardState();
}

class _ClassicContinueReadingCardState
    extends State<ClassicContinueReadingCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final title = (widget.book['title'] as String?) ?? '';
    final total = widget.totalPages > 0 ? widget.totalPages : 0;
    final pct = total > 0 ? (widget.page / total).clamp(0.0, 1.0) : 0.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (56 * dpr).round().clamp(120, 720);
    final pageText =
        total > 0 ? '第 ${widget.page} / $total 页' : '第 ${widget.page} 页';
    final subStyle = TextStyle(
      fontSize: 11,
      color: cs.onSurfaceVariant,
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          width: math.min(
            256.0,
            math.max(0.0, MediaQuery.sizeOf(context).width - 40),
          ),
          decoration: BoxDecoration(
            color: classicCardSurface(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hovered
                  ? cs.primary.withValues(alpha: 0.48)
                  : classicSubtleBorder(context),
              width: _hovered ? 1.1 : 0.8,
            ),
            boxShadow: [
              if (_hovered)
                BoxShadow(
                  color: cs.primary.withValues(alpha: isDark ? 0.14 : 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                )
              else if (!isDark)
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              hoverColor: cs.primary.withValues(alpha: 0.04),
              child: Row(
                children: [
                  RepaintBoundary(
                    child: SizedBox(
                      width: 56,
                      height: double.infinity,
                      child: _ClassicCoverImage(
                        library: widget.library,
                        book: widget.book,
                        cacheWidth: cacheWidth,
                        fallback: Center(
                          child: Icon(
                            Icons.menu_book_outlined,
                            size: 20,
                            color: cs.outline,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(widget.chapterName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subStyle),
                          Text(pageText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: subStyle),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              minHeight: 3.5,
                              backgroundColor: isDark
                                  ? Colors.white.withValues(alpha: 0.10)
                                  : cs.surfaceContainerHighest,
                              value: total > 0 ? pct : 0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(
                          alpha: _hovered
                              ? (isDark ? 0.28 : 0.18)
                              : (isDark ? 0.14 : 0.09),
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: cs.primary,
                        size: 17,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

int _epochMillis(int value) => switch (value) {
      >= 100000000000000 => value ~/ 1000,
      >= 100000000000 => value,
      >= 1000000000 => value * 1000,
      _ => 0,
    };

SuwayomiChapter classicChapter(JsonMap c) => SuwayomiChapter(
    id: c['id'],
    mangaId: c['book'],
    name: c['name'],
    chapterNumber: (c['number'] as num?)?.toDouble() ?? 0,
    scanlator: c['scanlator'],
    uploadDateMs: _epochMillis(c['uploaded'] ?? 0),
    fetchedAtSec: _epochMillis(c['added'] ?? 0) ~/ 1000,
    lastReadAtSec: _epochMillis(c['visited'] ?? 0) ~/ 1000,
    lastPageRead: (c['page'] as int) - 1,
    pageCount: c['total'] ?? 0,
    isRead: c['finished'] == 1,
    isBookmarked: c['bookmark'] == 1,
    isDownloaded: c['offline'] != null,
    sourceOrder: c['ordinal']);

MangaUpdateEstimate classicUpdateEstimate(List<JsonMap> chapters,
        {DateTime? now}) =>
    classicUploadEstimate(chapters.map((c) => (c['uploaded'] as int?) ?? 0),
        now: now);

MangaUpdateEstimate classicUploadEstimate(Iterable<int> timestamps,
        {DateTime? now}) =>
    estimateUploadDates(timestamps.map(_epochMillis), now ?? DateTime.now());
