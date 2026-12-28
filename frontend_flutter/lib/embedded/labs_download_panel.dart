import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/idm_adapter.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;
import 'package:pica_comic/utils/show_blurred_dialog.dart';

const String _kIdmPathOptionKey = 'dl.idmPath';
const String _kDownloadModeBuiltin = 'builtin';
const String _kDownloadModeExternalIdm = 'external_idm';

/// Registers the Phase 3 download concurrency & IDM settings panel into
/// [LabsSettingsPage].
void registerLabsDownloadPanel() {
  LabsSettingsPage.downloadBuilder = (_) => LabsDownloadPanel(
        library: EmbeddedSettingsBridge.library,
      );
  LabsSettingsPage.notifyHooksChanged();
}

/// Experimental download concurrency and external IDM settings panel.
class LabsDownloadPanel extends StatefulWidget {
  const LabsDownloadPanel({
    super.key,
    this.library,
    this.pickIdmExecutable,
  });

  final Library? library;

  /// Optional file picker hook for deterministic tests.
  final Future<String?> Function()? pickIdmExecutable;

  @override
  State<LabsDownloadPanel> createState() => _LabsDownloadPanelState();
}

class _LabsDownloadPanelState extends State<LabsDownloadPanel> {
  static const IdmDownloadAdapter _idmAdapter = IdmDownloadAdapter();
  bool _picking = false;
  String? _pickError;

  Future<void> _selectIdmExecutable(Library lib) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _pickError = null;
    });
    try {
      String? selectedPath;
      final picker = widget.pickIdmExecutable;
      if (picker != null) {
        selectedPath = await picker();
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['exe'],
          dialogTitle: '选择 IDMan.exe',
        );
        selectedPath = (result != null && result.files.isNotEmpty)
            ? result.files.first.path
            : null;
      }
      if (!mounted) return;
      final trimmed = selectedPath?.trim() ?? '';
      if (trimmed.isNotEmpty) {
        lib.setOption(_kIdmPathOptionKey, trimmed);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _pickError = '选择文件失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
      }
    }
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

  Widget _buildIdmSection(BuildContext context, Library lib) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final idmPath = lib.option(_kIdmPathOptionKey).trim();
    final validation = _idmAdapter.validateExecutable(idmPath);
    final isReady = validation.ok;
    final statusText = isReady
        ? '已就绪'
        : (idmPath.isEmpty
            ? '未找到 IDMan.exe'
            : (validation.error != null && validation.error!.trim().isNotEmpty
                ? validation.error!.trim()
                : '未找到 IDMan.exe'));
    final readyBg = isDark
        ? const Color(0xFF1B3B28)
        : const Color(0xFFE6F4EA);
    final readyFg = isDark
        ? const Color(0xFF81C995)
        : const Color(0xFF137333);
    final readyBorder = isDark
        ? const Color(0xFF34A853).withValues(alpha: 0.5)
        : const Color(0xFF1E8E3E).withValues(alpha: 0.35);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: isDark ? 0.4 : 0.65),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IDMan.exe 路径',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          idmPath.isEmpty ? '未选择 IDMan.exe' : idmPath,
                          key: const ValueKey('labs-idm-path-text'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: idmPath.isEmpty
                                ? FontWeight.w400
                                : FontWeight.w500,
                            color: idmPath.isEmpty
                                ? colors.onSurfaceVariant
                                : colors.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      key: const ValueKey('labs-idm-status-chip'),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isReady ? readyBg : colors.errorContainer,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isReady
                              ? readyBorder
                              : colors.error.withValues(alpha: 0.4),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isReady
                                ? Icons.check_circle_outline_rounded
                                : Icons.error_outline_rounded,
                            size: 15,
                            color: isReady ? readyFg : colors.onErrorContainer,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              statusText,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color:
                                    isReady ? readyFg : colors.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('labs-idm-pick-button'),
                    onPressed:
                        _picking ? null : () => _selectIdmExecutable(lib),
                    icon: _picking
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.folder_open_outlined, size: 18),
                    label: const Text('选择 IDMan.exe'),
                  ),
                  if (idmPath.isNotEmpty)
                    TextButton.icon(
                      key: const ValueKey('labs-idm-clear-button'),
                      onPressed: _picking
                          ? null
                          : () => lib.setOption(_kIdmPathOptionKey, ''),
                      icon: const Icon(Icons.clear_rounded, size: 16),
                      label: const Text('清除'),
                    ),
                ],
              ),
              if (_pickError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _pickError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          key: const ValueKey('labs-idm-notes-card'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.secondaryContainer.withValues(
              alpha: isDark ? 0.35 : 0.55,
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colors.secondary.withValues(alpha: isDark ? 0.4 : 0.25),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: colors.onSecondaryContainer,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'IDM 适配说明',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final note in const <String>[
                '不传递 Cookie、认证头或浏览器配置；不记录完整签名 URL；插件不可设置可执行路径。',
                '依赖登录、解密或动态请求头的图源会自动回退至内置下载。',
                '交给 IDM 后仅显示「已提交」，校验文件完整并导入后才标为离线可读。',
                '普通浏览器打开链接与 IDM 批量入队为不同功能。',
              ])
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '• ',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSecondaryContainer,
                          height: 1.4,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          note,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSecondaryContainer,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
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
      listenable: lib,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        final enabled = lib.labsDownloadEnabled;
        final conservative = lib.conservativeRequests;
        final mode = lib.downloadMode == _kDownloadModeExternalIdm
            ? _kDownloadModeExternalIdm
            : _kDownloadModeBuiltin;
        final effectiveSummary =
            '当前生效：${lib.effectiveDownloadChapters} 章节 / ${lib.effectiveGlobalImageConcurrency} 全局图片并发';
        final subtitleText = enabled
            ? effectiveSummary
            : '$effectiveSummary（关闭时沿用传统 4/8 上限）';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
                  label: Text('内置下载器'),
                ),
                ButtonSegment<String>(
                  value: _kDownloadModeExternalIdm,
                  icon: Icon(Icons.open_in_new_outlined, size: 18),
                  label: Text('外部下载器（IDM）'),
                ),
              ],
              selected: <String>{mode},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  lib.setDownloadMode(selection.first);
                }
              },
            ),
            if (mode == _kDownloadModeExternalIdm) _buildIdmSection(context, lib),
          ],
        );
      },
    );
  }
}

/// Shows a confirmation dialog previewing an IDM batch submission.
///
/// Returns `true` if the user confirms submission, or `false` if canceled or
/// dismissed.
Future<bool> showIdmSubmitPreviewDialog(
  BuildContext context,
  ExternalDownloadPreview preview,
) async {
  final result = await showBlurredDialog<bool>(
    context: context,
    builder: (dialogContext) => _IdmSubmitPreviewDialog(preview: preview),
  );
  return result == true;
}

class _IdmSubmitPreviewDialog extends StatelessWidget {
  const _IdmSubmitPreviewDialog({required this.preview});

  final ExternalDownloadPreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final fallbackCount = preview.fallbackBuiltinItems.length;

    return AlertDialog(
      title: const Text('确认提交到 IDM'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '目标域名',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              if (preview.targetDomains.isEmpty)
                Text(
                  '无',
                  style: theme.textTheme.bodyMedium,
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final domain in preview.targetDomains)
                      Chip(
                        label: Text(domain),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    '文件数量：',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    '${preview.fileCount} 个文件',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '保存目录',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                preview.saveDirectory,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (preview.hasSignedUrls) ...[
                const SizedBox(height: 12),
                Container(
                  key: const ValueKey('idm-preview-signed-url-warning'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.errorContainer.withValues(
                      alpha: isDark ? 0.55 : 0.85,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.error.withValues(alpha: 0.45),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: colors.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '检测到签名 URL：链接可能过期或泄露访问凭据，请谨慎提交且勿对外分享完整链接。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onErrorContainer,
                                fontWeight: FontWeight.w500,
                                height: 1.4,
                              ),
                            ),
                            for (final reason in preview.signedUrlReasons)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '• $reason',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onErrorContainer,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (fallbackCount > 0) ...[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey('idm-preview-fallback-notice'),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.tertiaryContainer.withValues(
                      alpha: isDark ? 0.45 : 0.72,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: colors.tertiary.withValues(alpha: 0.4),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 18,
                        color: colors.onTertiaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '有 $fallbackCount 项需要登录、解密或动态请求头，将自动回退至内置下载。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onTertiaryContainer,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('确认提交到 IDM'),
        ),
      ],
    );
  }
}
