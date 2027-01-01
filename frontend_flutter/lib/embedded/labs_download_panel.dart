import 'dart:io';
import 'dart:convert';
import 'package:archive/archive.dart';
import '../suwayomi/gamepad_file_browser.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/embedded/mdm_adapter.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/utils/show_blurred_dialog.dart';

const String _kDownloadModeBuiltin = 'builtin';
const String _custom = 'custom';

/// Registers the download concurrency and custom downloader settings panel into
/// [LabsSettingsPage].
void registerLabsDownloadPanel() {
  LabsSettingsPage.downloadBuilder = (_) => LabsDownloadPanel(
        library: EmbeddedSettingsBridge.library,
      );
  LabsSettingsPage.notifyHooksChanged();
}

/// Experimental download concurrency and custom downloader panel.
class LabsDownloadPanel extends StatefulWidget {
  const LabsDownloadPanel({
    super.key,
    this.library,
  });

  final Library? library;

  @override
  State<LabsDownloadPanel> createState() => _LabsDownloadPanelState();
}

class _LabsDownloadPanelState extends State<LabsDownloadPanel> {
  Future<void> _selectMode(Library lib, String mode) async {
    if (mode == _kDownloadModeBuiltin) {
      lib.setDownloadMode(mode);
      return;
    }
    await showBlurredDialog<void>(
      context: context,
      builder: (_) => _DownloaderDialog(lib),
    );
  }

  Widget _buildBanner(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String text,
    required Color backgroundColor,
    required Color borderColor,
    required Color foregroundColor,
  }) {
    final theme = Theme.of(context);
    return Container(
      key: key,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor, width: 0.9),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: foregroundColor,
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliderTile(
    BuildContext context, {
    required Key sliderKey,
    required String title,
    required String valueLabel,
    required int value,
    required int min,
    required int max,
    required bool enabled,
    String? helperText,
    required ValueChanged<int> onChanged,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final clamped = value.clamp(min, max);
    if (XboxGamepadService.instance.console.value) {
      final span = max - min;
      final step = span >= 64 ? 4 : 1;
      final progress = span <= 0 ? 0.0 : (clamped - min) / span;
      return PadStepperRow(
        key: sliderKey,
        title: title,
        subtitle: helperText,
        valueLabel: valueLabel,
        progress: progress,
        enabled: enabled,
        onDecrement: !enabled || clamped <= min
            ? null
            : () => onChanged((clamped - step).clamp(min, max)),
        onIncrement: !enabled || clamped >= max
            ? null
            : () => onChanged((clamped + step).clamp(min, max)),
      );
    }
    return Opacity(
      opacity: enabled ? 1.0 : 0.56,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: enabled
                      ? colors.primaryContainer
                      : colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  valueLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: enabled
                        ? colors.onPrimaryContainer
                        : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Slider(
            key: sliderKey,
            value: clamped.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            label: '$clamped',
            onChanged: enabled ? (v) => onChanged(v.round()) : null,
          ),
          if (helperText != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                helperText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    if (lib == null) {
      return Text(
        '未连接到本地书库，请从书架进入后再配置实验性下载参数。',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge(
        [lib, LabsConfig.instance, XboxGamepadService.instance.console],
      ),
      builder: (context, _) {
        final console = XboxGamepadService.instance.console.value;
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        final enabled = lib.labsDownloadEnabled;
        final conservative = lib.conservativeRequests;
        final custom = lib.customDownloader;
        final mode = lib.downloadMode != _kDownloadModeBuiltin
            ? _custom
            : _kDownloadModeBuiltin;
        final effectiveSummary =
            '当前生效：${lib.chapterWorkerLimit} 章节 / ${lib.effectiveGlobalImageConcurrency} 全局图片并发';
        final subtitleText =
            enabled ? effectiveSummary : '$effectiveSummary（关闭时沿用传统 4/8 上限）';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (console)
              PadSwitchRow(
                key: const ValueKey('labs-download-enabled-switch'),
                icon: Icons.speed_outlined,
                title: '启用实验性并发下载',
                subtitle: subtitleText,
                value: enabled,
                onChanged: lib.setLabsDownloadEnabled,
              )
            else
              SwitchListTile(
                key: const ValueKey('labs-download-enabled-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('启用实验性并发下载'),
                subtitle: Text(
                  subtitleText,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                value: enabled,
                onChanged: lib.setLabsDownloadEnabled,
              ),
            if (conservative) ...[
              const SizedBox(height: 8),
              _buildBanner(
                context,
                key: const ValueKey('labs-conservative-warning'),
                icon: Icons.warning_amber_rounded,
                text: '保守请求模式已开启，当前总并发已自动收紧至 1/1。',
                backgroundColor: colors.errorContainer.withValues(
                  alpha: isDark ? 0.55 : 0.85,
                ),
                borderColor: colors.error.withValues(alpha: 0.45),
                foregroundColor: colors.onErrorContainer,
              ),
            ],
            const SizedBox(height: 12),
            _buildSliderTile(
              context,
              sliderKey: const ValueKey('labs-download-chapters-slider'),
              title: '同时下载章节数',
              valueLabel: '${lib.labsDownloadChapters.clamp(1, 12)} 章',
              value: lib.labsDownloadChapters,
              min: 1,
              max: 12,
              enabled: enabled,
              onChanged: lib.setLabsDownloadChapters,
            ),
            const SizedBox(height: 8),
            _buildSliderTile(
              context,
              sliderKey: const ValueKey('labs-download-images-slider'),
              title: '最大线程数（全局图片并发）',
              valueLabel: '${lib.labsDownloadImages.clamp(1, 128)} 并发',
              value: lib.labsDownloadImages,
              min: 1,
              max: 128,
              enabled: enabled,
              helperText: '此项为全局并发请求上限，与同时下载章节数独立控制，不会叠加为 12×128。',
              onChanged: lib.setLabsDownloadImages,
            ),
            const Divider(height: 24),
            if (console)
              PadActionRow(
                key: const ValueKey('labs-download-mode-selector'),
                icon: mode == _custom
                    ? Icons.open_in_new_outlined
                    : Icons.download_outlined,
                title: '下载模式',
                subtitle: mode == _custom
                    ? (lib.externalDownloader?.label ?? '自定义下载器')
                    : '选择自定义可指定本机下载器，每话提交一个 CBZ 任务。',
                trailingText: mode == _custom ? '自定义' : '内置',
                onTap: () async {
                  final chosen = await showPadChoiceDialog<String>(
                    context: context,
                    title: '下载模式',
                    current: mode,
                    options: const [
                      (
                        value: _kDownloadModeBuiltin,
                        label: '内置',
                        subtitle: '使用应用内置并发下载引擎',
                      ),
                      (
                        value: _custom,
                        label: '自定义',
                        subtitle: '指定本机下载器，每话提交一个 CBZ 任务',
                      ),
                    ],
                  );
                  if (chosen != null && mounted) {
                    await _selectMode(lib, chosen);
                  }
                },
              )
            else ...[
              Text(
                '下载模式',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                key: const ValueKey('labs-download-mode-selector'),
                showSelectedIcon: false,
                segments: const <ButtonSegment<String>>[
                  ButtonSegment<String>(
                    value: _kDownloadModeBuiltin,
                    icon: Icon(Icons.download_outlined, size: 18),
                    label: Text('内置'),
                  ),
                  ButtonSegment<String>(
                    value: _custom,
                    icon: Icon(Icons.open_in_new_outlined, size: 18),
                    label: Text('自定义'),
                  ),
                ],
                selected: <String>{mode},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    _selectMode(lib, selection.first);
                  }
                },
              ),
            ],
            const SizedBox(height: 10),
            if (mode == _custom) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(lib.externalDownloader?.label ?? '自定义下载器'),
                subtitle: Text(lib.downloadMode == 'external_mdm'
                    ? MdmAdapter.executable
                    : (custom?.program ?? '')),
                trailing: OutlinedButton(
                    onPressed: () => _selectMode(lib, _custom),
                    child: const Text('更改下载器')),
              ),
              Text(lib.externalDownloader?.installed == true
                  ? '每话一个 CBZ，最多同时处理 4 话。更改仅对后续章节生效。'
                  : '未找到指定程序，暂用内置下载。请重新选择下载器。'),
            ] else
              const Text('选择自定义可指定本机下载器，每话提交一个 CBZ 任务。'),
          ],
        );
      },
    );
  }
}

class _DownloaderDialog extends StatefulWidget {
  const _DownloaderDialog(this.library);
  final Library library;
  @override
  State<_DownloaderDialog> createState() => _DownloaderDialogState();
}

class _DownloaderDialogState extends State<_DownloaderDialog> {
  final path = TextEditingController();
  final args = TextEditingController();
  bool busy = false;
  String? message;
  bool error = false;
  @override
  void initState() {
    super.initState();
    final saved = widget.library.customDownloader;
    final legacy =
        widget.library.downloadMode == 'external_mdm' || MdmAdapter.available;
    path.text = saved?.program ?? (legacy ? MdmAdapter.executable : '');
    args.text = (saved?.arguments ??
            CustomDownloader.templates[legacy ? 'MDM' : '仅链接']!)
        .join('\n');
  }

  @override
  void dispose() {
    path.dispose();
    args.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    try {
      final file = await pickFileAdaptive(
        context,
        title: '选择下载器程序',
        allowedExtensions: const ['exe'],
      );
      if (!mounted || file == null) return;
      final preset = switch (p.basename(file).toLowerCase()) {
        'idman.exe' => 'IDM',
        'misterdownloadmanager-cli.exe' => 'MDM',
        'aria2c.exe' => 'aria2c',
        'curl.exe' => 'curl',
        _ => '仅链接',
      };
      setState(() {
        path.text = file;
        args.text = CustomDownloader.templates[preset]!.join('\n');
        message = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = true;
          message = '选择失败，可直接填写程序路径。';
        });
      }
    }
  }

  Future<void> apply({required bool test}) async {
    setState(() {
      busy = true;
      error = false;
      message = null;
    });
    try {
      final program = path.text.trim().replaceAll(RegExp(r'^"|"$'), '');
      final config = CustomDownloader(
          program,
          const LineSplitter()
              .convert(args.text)
              .map((v) => v.trim())
              .where((v) => v.isNotEmpty)
              .toList(),
          idleTimeout: const Duration(seconds: 15));
      if (!config.installed) throw const FormatException('找不到指定程序，请重新选择。');
      if (!test) {
        await widget.library.configureDownloader(config);
        if (mounted) Navigator.pop(context);
        return;
      }
      final dir = await Directory.systemTemp.createTemp('yomihime-check-');
      try {
        final png = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a2ioAAAAASUVORK5CYII=');
        final zip = Archive()..addFile(ArchiveFile('001.png', png.length, png));
        final file = await File(p.join(dir.path, 'test.tmp'))
            .writeAsBytes(ZipEncoder().encode(zip)!);
        final ok = await config.receiveChapter(
            archive: file,
            fileName: 'Yomihime-test.cbz',
            finished: () => true,
            cancelled: () => !mounted,
            onSubmitted: () {});
        error = !ok;
        message = ok
            ? (config.expectsFile ? '测试通过，已校验下载文件。' : '已发送测试文件，请在下载器中确认保存结果。')
            : '未收到完整文件，请检查参数和下载器的保存提示。';
      } finally {
        await dir.delete(recursive: true);
      }
    } on FormatException catch (e) {
      message = e.message;
      error = true;
    } catch (e) {
      message = '操作失败：$e';
      error = true;
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('自定义下载器'),
        content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('每话创建一个 CBZ 任务。请仅选择信任的本机程序，测试会实际调用它下载一个小文件。'),
                const SizedBox(height: 16),
                TextField(
                    controller: path,
                    enabled: !busy,
                    decoration: InputDecoration(
                        labelText: '下载器程序 (.exe)',
                        suffixIcon: IconButton(
                            tooltip: '浏览',
                            onPressed: busy ? null : pick,
                            icon: const Icon(Icons.folder_open_outlined)))),
                const SizedBox(height: 12),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final entry in CustomDownloader.templates.entries)
                    OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  args.text = entry.value.join('\n');
                                  message = null;
                                }),
                        child: Text(entry.key))
                ]),
                const SizedBox(height: 12),
                TextField(
                    controller: args,
                    enabled: !busy,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                        labelText: '启动参数（每行一个，无需引号）',
                        border: OutlineInputBorder())),
                const SizedBox(height: 8),
                const Text(
                    '{url} 为本机整话链接，{file} 为完整输出路径，也可用 {dir} 和 {name} 分别指定目录和文件名。仅传链接时，下载器自行保存，书库另保留一份。'),
                if (busy) const LinearProgressIndicator(),
                if (message != null)
                  Text(message!,
                      style: TextStyle(
                          color: error
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.primary)),
              ],
            ))),
        actions: [
          TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('取消')),
          OutlinedButton(
              onPressed: busy ? null : () => apply(test: true),
              child: const Text('测试下载')),
          FilledButton(
              onPressed: busy ? null : () => apply(test: false),
              child: const Text('保存并启用')),
        ],
      );
}
