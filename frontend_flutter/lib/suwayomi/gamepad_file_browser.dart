import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'gamepad_console.dart';
import 'gamepad_focus.dart';
import 'xbox_gamepad_service.dart';

/// Operation mode for [showPadFileBrowser].
enum PadFileMode { pickFile, pickDirectory, saveFile }

List<String>? _normalizeExtensions(List<String>? extensions) {
  if (extensions == null || extensions.isEmpty) return null;
  final result = <String>[];
  final seen = <String>{};
  for (final raw in extensions) {
    final cleaned =
        raw.trim().toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
    if (cleaned.isNotEmpty && seen.add(cleaned)) {
      result.add(cleaned);
    }
  }
  return result.isEmpty ? null : result;
}

bool _matchesExtensions(String name, List<String>? normalizedExtensions) {
  if (normalizedExtensions == null || normalizedExtensions.isEmpty) {
    return true;
  }
  final lowerName = name.toLowerCase();
  final fileExt =
      p.extension(lowerName).replaceFirst(RegExp(r'^\.+'), '');
  for (final ext in normalizedExtensions) {
    if (ext.contains('.')) {
      if (lowerName.endsWith('.$ext')) return true;
    } else if (fileExt == ext) {
      return true;
    }
  }
  return false;
}

String _appendSingleExtensionIfMissing(
  String fileName,
  List<String>? normalizedExtensions,
) {
  if (normalizedExtensions == null || normalizedExtensions.length != 1) {
    return fileName;
  }
  final ext = normalizedExtensions.first;
  if (!fileName.toLowerCase().endsWith('.$ext')) {
    return '$fileName.$ext';
  }
  return fileName;
}

String _formatBytes(int bytes) {
  if (bytes < 0) return '--';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024.0;
  var unitIndex = 0;
  while (value >= 1024.0 && unitIndex < units.length - 1) {
    value /= 1024.0;
    unitIndex++;
  }
  final digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[unitIndex]}';
}

String _formatModified(DateTime time) {
  final local = time.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

bool _safeDirExists(String path) {
  try {
    return Directory(path).existsSync();
  } catch (_) {
    return false;
  }
}

bool _isInvalidSegmentName(String name) {
  if (name.isEmpty || name == '.' || name == '..') return true;
  if (Platform.isWindows) {
    if (RegExp(r'[<>:"/\\|?*]').hasMatch(name)) return true;
    if (name.endsWith('.') || name.endsWith(' ')) return true;
  } else {
    if (name.contains('/') || name.contains('\u0000')) return true;
  }
  return false;
}

IconData _fileIconForName(String name) {
  final ext = p.extension(name).toLowerCase().replaceFirst(RegExp(r'^\.+'), '');
  return switch (ext) {
    'cbz' ||
    'cbr' ||
    'cbt' ||
    'zip' ||
    'rar' ||
    '7z' ||
    'tar' ||
    'gz' ||
    'tachibk' =>
      Icons.folder_zip_rounded,
    'pdf' || 'epub' => Icons.picture_as_pdf_rounded,
    'jpg' ||
    'jpeg' ||
    'png' ||
    'webp' ||
    'avif' ||
    'gif' ||
    'bmp' =>
      Icons.image_rounded,
    'json' || 'xml' || 'txt' || 'md' || 'yaml' || 'yml' || 'csv' =>
      Icons.description_rounded,
    'js' || 'dart' || 'py' => Icons.code_rounded,
    'db' || 'sqlite' || 'sqlite3' => Icons.storage_rounded,
    _ => Icons.insert_drive_file_rounded,
  };
}

/// Opens the built-in, 100% gamepad-native file browser modal dialog.
Future<String?> showPadFileBrowser({
  required BuildContext context,
  required PadFileMode mode,
  String? title,
  List<String>? allowedExtensions,
  String? initialDirectory,
  String? suggestedFileName,
}) {
  final normalizedExts = _normalizeExtensions(allowedExtensions);
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _PadFileBrowserDialog(
      mode: mode,
      title: title,
      allowedExtensions: normalizedExts,
      initialDirectory: initialDirectory,
      suggestedFileName: suggestedFileName,
    ),
  );
}

/// Picks a single file using [showPadFileBrowser] in console mode or
/// [FilePicker] otherwise.
Future<String?> pickFileAdaptive(
  BuildContext context, {
  String? title,
  List<String>? allowedExtensions,
  String? initialDirectory,
}) async {
  final normalizedExts = _normalizeExtensions(allowedExtensions);
  if (XboxGamepadService.instance.console.value) {
    return showPadFileBrowser(
      context: context,
      mode: PadFileMode.pickFile,
      title: title,
      allowedExtensions: normalizedExts,
      initialDirectory: initialDirectory,
    );
  }
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: title,
    initialDirectory: initialDirectory,
    type: normalizedExts != null ? FileType.custom : FileType.any,
    allowedExtensions: normalizedExts,
  );
  if (result == null || result.files.isEmpty) return null;
  final path = result.files.first.path;
  return (path == null || path.isEmpty) ? null : path;
}

/// Picks one or more files using [showPadFileBrowser] in console mode (single
/// file) or [FilePicker] otherwise.
Future<List<String>> pickFilesAdaptive(
  BuildContext context, {
  String? title,
  List<String>? allowedExtensions,
  bool allowMultiple = false,
}) async {
  final normalizedExts = _normalizeExtensions(allowedExtensions);
  if (XboxGamepadService.instance.console.value) {
    final path = await showPadFileBrowser(
      context: context,
      mode: PadFileMode.pickFile,
      title: title,
      allowedExtensions: normalizedExts,
    );
    return path == null ? const [] : [path];
  }
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: title,
    allowMultiple: allowMultiple,
    type: normalizedExts != null ? FileType.custom : FileType.any,
    allowedExtensions: normalizedExts,
  );
  if (result == null || result.files.isEmpty) return const [];
  return result.files
      .map((f) => f.path)
      .whereType<String>()
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

/// Picks a directory using [showPadFileBrowser] in console mode or
/// [FilePicker] otherwise.
Future<String?> pickDirectoryAdaptive(
  BuildContext context, {
  String? title,
  String? initialDirectory,
}) async {
  if (XboxGamepadService.instance.console.value) {
    return showPadFileBrowser(
      context: context,
      mode: PadFileMode.pickDirectory,
      title: title,
      initialDirectory: initialDirectory,
    );
  }
  final path = await FilePicker.platform.getDirectoryPath(
    dialogTitle: title,
    initialDirectory: initialDirectory,
  );
  return (path == null || path.isEmpty) ? null : path;
}

/// Picks a save destination path using [showPadFileBrowser] in console mode or
/// [FilePicker] otherwise.
Future<String?> saveFileAdaptive(
  BuildContext context, {
  String? title,
  String? fileName,
  List<String>? allowedExtensions,
  String? initialDirectory,
}) async {
  final normalizedExts = _normalizeExtensions(allowedExtensions);
  if (XboxGamepadService.instance.console.value) {
    return showPadFileBrowser(
      context: context,
      mode: PadFileMode.saveFile,
      title: title,
      allowedExtensions: normalizedExts,
      initialDirectory: initialDirectory,
      suggestedFileName: fileName,
    );
  }
  final path = await FilePicker.platform.saveFile(
    dialogTitle: title,
    fileName: fileName,
    initialDirectory: initialDirectory,
    type: normalizedExts != null ? FileType.custom : FileType.any,
    allowedExtensions: normalizedExts,
  );
  return (path == null || path.isEmpty) ? null : path;
}

class _QuickLocation {
  const _QuickLocation({
    required this.label,
    required this.path,
    required this.icon,
  });

  final String label;
  final String path;
  final IconData icon;
}

class _FsEntry {
  const _FsEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.sizeBytes,
    this.modified,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int? sizeBytes;
  final DateTime? modified;
}

class _PadFileBrowserDialog extends StatefulWidget {
  const _PadFileBrowserDialog({
    required this.mode,
    this.title,
    this.allowedExtensions,
    this.initialDirectory,
    this.suggestedFileName,
  });

  final PadFileMode mode;
  final String? title;
  final List<String>? allowedExtensions;
  final String? initialDirectory;
  final String? suggestedFileName;

  @override
  State<_PadFileBrowserDialog> createState() => _PadFileBrowserDialogState();
}

enum _PadFileSortMode {
  nameAsc('名称 升序', '名称 ↑'),
  nameDesc('名称 降序', '名称 ↓'),
  modifiedDesc('修改时间 降序', '修改时间 ↓'),
  modifiedAsc('修改时间 升序', '修改时间 ↑'),
  sizeDesc('大小 降序', '大小 ↓'),
  sizeAsc('大小 升序', '大小 ↑'),
  typeAsc('类型 升序', '类型 ↑'),
  typeDesc('类型 降序', '类型 ↓');

  const _PadFileSortMode(this.label, this.shortLabel);

  final String label;
  final String shortLabel;
}

class _PadFileBrowserDialogState extends State<_PadFileBrowserDialog> {
  late final List<_QuickLocation> _quickLocations;
  late final TextEditingController _fileNameController;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _listScrollController = ScrollController();

  late String _currentDir;
  List<_FsEntry> _entries = const [];
  String _searchQuery = '';
  _PadFileSortMode _sortMode = _PadFileSortMode.nameAsc;
  bool _showHidden = false;
  String? _loadError;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _quickLocations = _buildQuickLocations();
    _fileNameController = TextEditingController(
      text: widget.suggestedFileName ?? '',
    );
    _currentDir = _resolveInitialDirectory();
    _reloadDirectory();
  }

  @override
  void dispose() {
    _fileNameController.dispose();
    _searchController.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  String get _defaultTitle => switch (widget.mode) {
        PadFileMode.pickFile => '选择文件',
        PadFileMode.pickDirectory => '选择文件夹',
        PadFileMode.saveFile => '保存文件',
      };

  List<_QuickLocation> _buildQuickLocations() {
    final items = <_QuickLocation>[];
    final env = Platform.environment;
    final home = Platform.isWindows
        ? (env['USERPROFILE'] ?? env['HOME'])
        : (env['HOME'] ?? env['USERPROFILE']);

    if (home != null && home.isNotEmpty) {
      final desktop = p.join(home, 'Desktop');
      if (_safeDirExists(desktop)) {
        items.add(_QuickLocation(
          label: '桌面',
          path: p.normalize(desktop),
          icon: Icons.desktop_windows_rounded,
        ));
      }
      final downloads = p.join(home, 'Downloads');
      if (_safeDirExists(downloads)) {
        items.add(_QuickLocation(
          label: '下载',
          path: p.normalize(downloads),
          icon: Icons.download_rounded,
        ));
      }
      final documents = p.join(home, 'Documents');
      if (_safeDirExists(documents)) {
        items.add(_QuickLocation(
          label: '文档',
          path: p.normalize(documents),
          icon: Icons.folder_copy_rounded,
        ));
      }
      if (_safeDirExists(home)) {
        items.add(_QuickLocation(
          label: '用户目录',
          path: p.normalize(home),
          icon: Icons.person_rounded,
        ));
      }
    }

    if (Platform.isWindows) {
      for (var code = 67; code <= 90; code++) {
        final letter = String.fromCharCode(code);
        final root = '$letter:\\';
        if (_safeDirExists(root)) {
          items.add(_QuickLocation(
            label: '$letter: 盘',
            path: root,
            icon: Icons.storage_rounded,
          ));
        }
      }
    } else if (_safeDirExists('/')) {
      items.add(const _QuickLocation(
        label: '根目录',
        path: '/',
        icon: Icons.storage_rounded,
      ));
    }

    return items;
  }

  String _resolveInitialDirectory() {
    final requested = widget.initialDirectory?.trim();
    if (requested != null && requested.isNotEmpty && _safeDirExists(requested)) {
      return p.normalize(requested);
    }
    for (final loc in _quickLocations) {
      if (loc.label == '用户目录') return loc.path;
    }
    if (_quickLocations.isNotEmpty) return _quickLocations.first.path;
    final current = Directory.current.path;
    if (_safeDirExists(current)) return p.normalize(current);
    return Platform.isWindows ? 'C:\\' : '/';
  }

  bool get _canGoUp {
    final parent = p.dirname(_currentDir);
    return !p.equals(parent, _currentDir);
  }

  List<_FsEntry> get _visibleEntries {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries
        .where((e) => e.name.toLowerCase().contains(q))
        .toList(growable: false);
  }

  static int _compareByName(_FsEntry a, _FsEntry b) {
    final ci = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return ci != 0 ? ci : a.name.compareTo(b.name);
  }

  static String _extensionOf(String name) =>
      p.extension(name).toLowerCase().replaceFirst(RegExp(r'^\.+'), '');

  static List<_FsEntry> _sortEntries(
    List<_FsEntry> source,
    _PadFileSortMode mode,
  ) {
    final dirs = <_FsEntry>[];
    final files = <_FsEntry>[];
    for (final entry in source) {
      if (entry.isDirectory) {
        dirs.add(entry);
      } else {
        files.add(entry);
      }
    }

    int compareModified(_FsEntry a, _FsEntry b, {required bool ascending}) {
      if (a.modified == null && b.modified == null) {
        return _compareByName(a, b);
      }
      if (a.modified == null) return 1;
      if (b.modified == null) return -1;
      final cmp = a.modified!.compareTo(b.modified!);
      final dirCmp = ascending ? cmp : -cmp;
      return dirCmp != 0 ? dirCmp : _compareByName(a, b);
    }

    int compareDir(_FsEntry a, _FsEntry b) => switch (mode) {
          _PadFileSortMode.nameAsc => _compareByName(a, b),
          _PadFileSortMode.nameDesc => _compareByName(b, a),
          _PadFileSortMode.modifiedDesc =>
            compareModified(a, b, ascending: false),
          _PadFileSortMode.modifiedAsc =>
            compareModified(a, b, ascending: true),
          _PadFileSortMode.sizeDesc ||
          _PadFileSortMode.sizeAsc ||
          _PadFileSortMode.typeAsc ||
          _PadFileSortMode.typeDesc =>
            _compareByName(a, b),
        };

    int compareFile(_FsEntry a, _FsEntry b) => switch (mode) {
          _PadFileSortMode.nameAsc => _compareByName(a, b),
          _PadFileSortMode.nameDesc => _compareByName(b, a),
          _PadFileSortMode.modifiedDesc =>
            compareModified(a, b, ascending: false),
          _PadFileSortMode.modifiedAsc =>
            compareModified(a, b, ascending: true),
          _PadFileSortMode.sizeDesc || _PadFileSortMode.sizeAsc => () {
              if (a.sizeBytes == null && b.sizeBytes == null) {
                return _compareByName(a, b);
              }
              if (a.sizeBytes == null) return 1;
              if (b.sizeBytes == null) return -1;
              final cmp = a.sizeBytes!.compareTo(b.sizeBytes!);
              final dirCmp = mode == _PadFileSortMode.sizeAsc ? cmp : -cmp;
              return dirCmp != 0 ? dirCmp : _compareByName(a, b);
            }(),
          _PadFileSortMode.typeAsc || _PadFileSortMode.typeDesc => () {
              final extCmp =
                  _extensionOf(a.name).compareTo(_extensionOf(b.name));
              final dirCmp = mode == _PadFileSortMode.typeAsc ? extCmp : -extCmp;
              return dirCmp != 0 ? dirCmp : _compareByName(a, b);
            }(),
        };

    dirs.sort(compareDir);
    files.sort(compareFile);
    return [...dirs, ...files];
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
  }

  void _navigateTo(String path) {
    final normalized = p.normalize(path);
    _searchController.clear();
    setState(() {
      _currentDir = normalized;
      _searchQuery = '';
      _statusMessage = null;
      _statusIsError = false;
    });
    _reloadDirectory();
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
  }

  void _goUp() {
    if (!_canGoUp) return;
    _navigateTo(p.dirname(_currentDir));
  }

  Future<void> _showSortDialog() async {
    final chosen = await showPadChoiceDialog<_PadFileSortMode>(
      context: context,
      title: '排序方式',
      options: [
        for (final mode in _PadFileSortMode.values)
          (value: mode, label: mode.label, subtitle: null),
      ],
      current: _sortMode,
    );
    if (!mounted || chosen == null || chosen == _sortMode) return;
    setState(() {
      _sortMode = chosen;
      _entries = _sortEntries(_entries, _sortMode);
    });
    if (_listScrollController.hasClients) {
      _listScrollController.jumpTo(0);
    }
  }

  void _reloadDirectory() {
    try {
      final dir = Directory(_currentDir);
      final rawEntities = dir.listSync(followLinks: false);
      final loaded = <_FsEntry>[];

      for (final entity in rawEntities) {
        final name = p.basename(entity.path);
        if (name.isEmpty) continue;
        if (!_showHidden && name.startsWith('.')) continue;

        bool isDir;
        try {
          isDir = entity is Directory;
          if (!isDir && entity is Link) {
            final targetType = FileSystemEntity.typeSync(entity.path);
            isDir = targetType == FileSystemEntityType.directory;
          }
        } catch (_) {
          continue;
        }

        int? sizeBytes;
        DateTime? modified;
        try {
          final stat = entity.statSync();
          modified = stat.modified;
          if (!isDir) sizeBytes = stat.size;
        } catch (_) {
          // Ignore stat failures on locked/system entries.
        }

        if (isDir) {
          loaded.add(_FsEntry(
            name: name,
            path: p.normalize(entity.path),
            isDirectory: true,
            modified: modified,
          ));
        } else if (_matchesExtensions(name, widget.allowedExtensions)) {
          loaded.add(_FsEntry(
            name: name,
            path: p.normalize(entity.path),
            isDirectory: false,
            sizeBytes: sizeBytes,
            modified: modified,
          ));
        }
      }

      final sorted = _sortEntries(loaded, _sortMode);

      if (!mounted) return;
      setState(() {
        _entries = sorted;
        _loadError = null;
      });
    } on FileSystemException catch (e) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _loadError = e.message.isNotEmpty ? e.message : '没有访问权限或目录不可用';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _entries = const [];
        _loadError = e.toString();
      });
    }
  }

  Future<void> _createNewFolder() async {
    final rawName = await showPadTextInputDialog(
      context: context,
      title: '新建文件夹',
      subtitle: _currentDir,
      hintText: '输入文件夹名称',
      confirmLabel: '创建',
      cancelLabel: '取消',
    );
    if (!mounted || rawName == null) return;
    final name = rawName.trim();
    if (_isInvalidSegmentName(name)) {
      setState(() {
        _statusMessage = '文件夹名称无效';
        _statusIsError = true;
      });
      return;
    }
    final targetPath = p.join(_currentDir, name);
    try {
      final dir = Directory(targetPath);
      if (dir.existsSync()) {
        setState(() {
          _statusMessage = '文件夹已存在：$name';
          _statusIsError = true;
        });
        return;
      }
      dir.createSync(recursive: false);
      setState(() {
        _statusMessage = '已创建文件夹：$name';
        _statusIsError = false;
      });
      _reloadDirectory();
    } on FileSystemException catch (e) {
      setState(() {
        _statusMessage = '创建失败：${e.message}';
        _statusIsError = true;
      });
    } catch (e) {
      setState(() {
        _statusMessage = '创建失败：$e';
        _statusIsError = true;
      });
    }
  }

  void _confirmSave() {
    final rawName = _fileNameController.text.trim();
    if (_isInvalidSegmentName(rawName)) {
      setState(() {
        _statusMessage = '请输入有效的文件名';
        _statusIsError = true;
      });
      return;
    }
    final finalName = _appendSingleExtensionIfMissing(
      rawName,
      widget.allowedExtensions,
    );
    Navigator.of(context).pop(p.join(_currentDir, finalName));
  }

  void _onEntryTap(_FsEntry entry) {
    if (entry.isDirectory) {
      _navigateTo(entry.path);
      return;
    }
    if (widget.mode == PadFileMode.pickFile) {
      Navigator.of(context).pop(entry.path);
    } else if (widget.mode == PadFileMode.saveFile) {
      setState(() {
        _fileNameController.text = entry.name;
        _statusMessage = null;
        _statusIsError = false;
      });
    }
  }

  List<({String label, String path})> _buildBreadcrumbs() {
    final parts = p.split(_currentDir);
    if (parts.isEmpty) {
      return [(label: _currentDir, path: _currentDir)];
    }
    final result = <({String label, String path})>[];
    for (var i = 0; i < parts.length; i++) {
      final raw = parts[i];
      if (raw.isEmpty) continue;
      final cumulative = p.normalize(p.joinAll(parts.sublist(0, i + 1)));
      result.add((label: raw, path: cumulative));
    }
    return result;
  }

  Widget _buildPillAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool enabled = true,
    bool active = false,
    bool primary = false,
  }) {
    final c = Theme.of(context).colorScheme;
    final Color bg;
    final Color fg;
    if (primary) {
      bg = c.primary;
      fg = c.onPrimary;
    } else if (active) {
      bg = c.primaryContainer;
      fg = c.onPrimaryContainer;
    } else {
      bg = c.surfaceContainerHigh;
      fg = c.onSurface;
    }
    return PadTile(
      borderRadius: 12,
      onTap: enabled ? onTap : () {},
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: primary || active
                ? null
                : Border.all(
                    color: c.outlineVariant.withValues(alpha: 0.45),
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 13.5,
                  fontWeight:
                      primary || active ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, bool isNarrow) {
    final c = Theme.of(context).colorScheme;
    final extText = widget.allowedExtensions?.map((e) => '.$e').join(' / ');
    final breadcrumbs = _buildBreadcrumbs();

    return Container(
      padding: EdgeInsets.fromLTRB(
        isNarrow ? 12 : 18,
        isNarrow ? 10 : 14,
        isNarrow ? 12 : 18,
        8,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: c.outlineVariant.withValues(alpha: 0.35)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.mode == PadFileMode.pickDirectory
                        ? Icons.folder_open_rounded
                        : widget.mode == PadFileMode.saveFile
                            ? Icons.save_rounded
                            : Icons.insert_drive_file_rounded,
                    color: c.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      widget.title ?? _defaultTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.onSurface,
                        fontSize: isNarrow ? 18 : 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (extText != null) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: c.secondaryContainer.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        extText,
                        style: TextStyle(
                          color: c.onSecondaryContainer,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildPillAction(
                    icon: Icons.arrow_upward_rounded,
                    label: '上一级',
                    enabled: _canGoUp,
                    onTap: _goUp,
                  ),
                  _buildPillAction(
                    icon: Icons.create_new_folder_rounded,
                    label: '新建文件夹',
                    onTap: _createNewFolder,
                  ),
                  _buildPillAction(
                    icon: Icons.sort_rounded,
                    label: '排序 · ${_sortMode.shortLabel}',
                    active: _sortMode != _PadFileSortMode.nameAsc,
                    onTap: _showSortDialog,
                  ),
                  _buildPillAction(
                    icon: _showHidden
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                    label: '显示隐藏文件',
                    active: _showHidden,
                    onTap: () {
                      setState(() => _showHidden = !_showHidden);
                      _reloadDirectory();
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Builder(
            builder: (context) {
              final breadcrumbRow = Row(
                children: [
                  for (var i = 0; i < breadcrumbs.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    PadTile(
                      borderRadius: 10,
                      onTap: () => _navigateTo(breadcrumbs[i].path),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: i == breadcrumbs.length - 1
                              ? c.primaryContainer.withValues(alpha: 0.7)
                              : c.surfaceContainerHigh.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          breadcrumbs[i].label,
                          style: TextStyle(
                            color: i == breadcrumbs.length - 1
                                ? c.onPrimaryContainer
                                : c.onSurface,
                            fontSize: 13,
                            fontWeight: i == breadcrumbs.length - 1
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              );

              final searchField = PadSearchField(
                controller: _searchController,
                hintText: '搜索当前目录',
                onChanged: (value) {
                  setState(() => _searchQuery = value);
                  if (_listScrollController.hasClients) {
                    _listScrollController.jumpTo(0);
                  }
                },
              );

              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(6),
                      child: breadcrumbRow,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 2),
                      child: searchField,
                    ),
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(6),
                      child: breadcrumbRow,
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 280,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: searchField,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickItem(_QuickLocation loc, {required bool compact}) {
    final c = Theme.of(context).colorScheme;
    final active = p.equals(loc.path, _currentDir);
    final bg = active ? c.primaryContainer : c.surfaceContainerHigh;
    final fg = active ? c.onPrimaryContainer : c.onSurface;
    return PadTile(
      borderRadius: 12,
      onTap: () => _navigateTo(loc.path),
      child: Container(
        constraints: BoxConstraints(minHeight: compact ? 38 : 44),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 12,
          vertical: compact ? 6 : 9,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: active
              ? Border.all(color: c.primary.withValues(alpha: 0.45))
              : null,
        ),
        child: Row(
          mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Icon(
              loc.icon,
              size: 18,
              color: active ? c.primary : c.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            if (compact)
              Text(
                loc.label,
                style: TextStyle(
                  color: fg,
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              )
            else
              Expanded(
                child: Text(
                  loc.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickRail(BuildContext context, {required bool isNarrow}) {
    final c = Theme.of(context).colorScheme;
    if (_quickLocations.isEmpty) return const SizedBox.shrink();
    if (isNarrow) {
      return Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: c.outlineVariant.withValues(alpha: 0.3)),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(6),
          child: Row(
            children: [
              for (var i = 0; i < _quickLocations.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _buildQuickItem(_quickLocations[i], compact: true),
              ],
            ],
          ),
        ),
      );
    }

    return Container(
      width: 196,
      decoration: BoxDecoration(
        color: c.surfaceContainerLow.withValues(alpha: 0.65),
        border: Border(
          right: BorderSide(color: c.outlineVariant.withValues(alpha: 0.3)),
        ),
      ),
      child: ListView.separated(
        padding: const EdgeInsets.all(6),
        itemCount: _quickLocations.length,
        separatorBuilder: (_, __) => const SizedBox(height: 6),
        itemBuilder: (_, i) =>
            _buildQuickItem(_quickLocations[i], compact: false),
      ),
    );
  }

  Widget _buildMainList(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    if (_loadError != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline_rounded, size: 46, color: c.error),
              const SizedBox(height: 12),
              Text(
                '无法访问此目录',
                style: TextStyle(
                  color: c.onSurface,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: c.onSurfaceVariant,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              if (_canGoUp) ...[
                const SizedBox(height: 16),
                _buildPillAction(
                  icon: Icons.arrow_upward_rounded,
                  label: '返回上一级',
                  onTap: _goUp,
                  primary: true,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final visibleEntries = _visibleEntries;
    if (visibleEntries.isEmpty) {
      final isSearching = _searchQuery.trim().isNotEmpty;
      final hasFilter =
          widget.allowedExtensions != null && widget.allowedExtensions!.isNotEmpty;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isSearching
                    ? Icons.search_off_rounded
                    : Icons.folder_open_rounded,
                size: 46,
                color: c.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 10),
              Text(
                isSearching
                    ? '未找到匹配“${_searchQuery.trim()}”的项目'
                    : hasFilter
                        ? '此目录没有子文件夹或匹配的文件'
                        : '此文件夹为空',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: c.onSurfaceVariant,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (isSearching) ...[
                const SizedBox(height: 14),
                _buildPillAction(
                  icon: Icons.close_rounded,
                  label: '清除搜索',
                  onTap: _clearSearch,
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      controller: _listScrollController,
      padding: const EdgeInsets.all(6),
      itemCount: visibleEntries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 4),
      itemBuilder: (_, index) {
        final entry = visibleEntries[index];
        final isDir = entry.isDirectory;
        final subtitleParts = <String>[];
        if (isDir) {
          subtitleParts.add('文件夹');
        } else if (entry.sizeBytes != null) {
          subtitleParts.add(_formatBytes(entry.sizeBytes!));
        }
        if (entry.modified != null) {
          subtitleParts.add(_formatModified(entry.modified!));
        }
        return PadTile(
          borderRadius: 12,
          onTap: () => _onEntryTap(entry),
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isDir
                        ? c.primaryContainer.withValues(alpha: 0.85)
                        : c.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isDir
                        ? Icons.folder_rounded
                        : _fileIconForName(entry.name),
                    size: 21,
                    color: isDir ? c.primary : c.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.onSurface,
                          fontSize: 15,
                          fontWeight:
                              isDir ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                      if (subtitleParts.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitleParts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (isDir) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: c.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFooter(BuildContext context, bool isNarrow) {
    final c = Theme.of(context).colorScheme;
    final cancelButton = PadTile(
      borderRadius: 12,
      onTap: () => Navigator.of(context).pop(),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 88),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: c.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          '取消',
          style: TextStyle(
            color: c.onSurface,
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );

    Widget primaryButton(String label, VoidCallback onTap) => PadTile(
          preferred: true,
          borderRadius: 12,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 112),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: c.primary,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: c.onPrimary,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );

    final hints = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PadKeyHint('A', '确认', c.primary),
          const PadKeyHint('B', '返回', Color(0xffff9a99)),
          PadKeyHint('RS', '滚动', c.onSurface),
        ],
      ),
    );

    final Widget footerContent;
    switch (widget.mode) {
      case PadFileMode.pickDirectory:
        footerContent = Row(
          children: [
            if (!isNarrow) Expanded(child: hints) else const Spacer(),
            cancelButton,
            const SizedBox(width: 10),
            primaryButton(
              '选择当前目录',
              () => Navigator.of(context).pop(_currentDir),
            ),
          ],
        );
      case PadFileMode.saveFile:
        final inputBox = Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: c.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: TextField(
            controller: _fileNameController,
            onSubmitted: (_) => _confirmSave(),
            style: TextStyle(color: c.onSurface, fontSize: 14.5),
            decoration: InputDecoration(
              hintText: '输入文件名',
              hintStyle: TextStyle(color: c.onSurfaceVariant),
              border: InputBorder.none,
              isDense: true,
            ),
          ),
        );
        if (isNarrow) {
          footerContent = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              inputBox,
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  cancelButton,
                  const SizedBox(width: 10),
                  primaryButton('保存到此处', _confirmSave),
                ],
              ),
            ],
          );
        } else {
          footerContent = Row(
            children: [
              Text(
                '文件名',
                style: TextStyle(
                  color: c.onSurfaceVariant,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: inputBox),
              const SizedBox(width: 12),
              cancelButton,
              const SizedBox(width: 10),
              primaryButton('保存到此处', _confirmSave),
            ],
          );
        }
      case PadFileMode.pickFile:
        footerContent = Row(
          children: [
            if (!isNarrow) Expanded(child: hints) else const Spacer(),
            cancelButton,
          ],
        );
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isNarrow ? 12 : 18,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow.withValues(alpha: 0.9),
        border: Border(
          top: BorderSide(color: c.outlineVariant.withValues(alpha: 0.35)),
        ),
      ),
      child: footerContent,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 760;
        return Dialog(
          insetPadding: EdgeInsets.all(isNarrow ? 8 : 16),
          backgroundColor: c.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: c.outlineVariant.withValues(alpha: 0.6)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: double.infinity,
            height: double.infinity,
            child: Column(
              children: [
                _buildTopBar(context, isNarrow),
                if (_statusMessage != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 7,
                    ),
                    color: _statusIsError
                        ? c.errorContainer
                        : c.primaryContainer.withValues(alpha: 0.65),
                    child: Row(
                      children: [
                        Icon(
                          _statusIsError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 16,
                          color: _statusIsError
                              ? c.onErrorContainer
                              : c.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _statusMessage!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _statusIsError
                                  ? c.onErrorContainer
                                  : c.onPrimaryContainer,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: isNarrow
                      ? Column(
                          children: [
                            _buildQuickRail(context, isNarrow: true),
                            Expanded(child: _buildMainList(context)),
                          ],
                        )
                      : Row(
                          children: [
                            _buildQuickRail(context, isNarrow: false),
                            Expanded(child: _buildMainList(context)),
                          ],
                        ),
                ),
                _buildFooter(context, isNarrow),
              ],
            ),
          ),
        );
      },
    );
  }
}
