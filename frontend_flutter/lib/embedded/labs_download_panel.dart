import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/embedded/mdm_adapter.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/pages/settings/labs_settings_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart'
    show EmbeddedSettingsBridge;
import 'package:pica_comic/utils/show_blurred_dialog.dart';

const String _kDownloadModeBuiltin = 'builtin';
const String _kDownloadModeExternalMdm = 'external_mdm';

/// Registers the Phase 3 download concurrency & MDM settings panel into
/// [LabsSettingsPage].
void registerLabsDownloadPanel() {
  LabsSettingsPage.downloadBuilder = (_) => LabsDownloadPanel(
        library: EmbeddedSettingsBridge.library,
      );
  LabsSettingsPage.notifyHooksChanged();
}

/// Experimental download concurrency and external MDM settings panel.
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
    if (mode == lib.downloadMode) return;
    if (mode == _kDownloadModeExternalMdm) {
      final accepted = await showBlurredDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('使用 Mister Download Manager？'),
          content: Text('将图片直链作为命令行参数交给本机 MDM，其他本机进程可能看到链接。'
              '不传递图源 Cookie 和请求头。带查询参数的链接、保守模式和失败的页面使用内置下载。'
              '\n\nMDM 会立即创建临时任务，最多同时提交 4 张图片，完成后不保留 MDM 历史。'
              '\n\n${MdmAdapter.executable}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('启用 MDM')),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
    }
    lib.setDownloadMode(mode);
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
        final mode = lib.downloadMode == _kDownloadModeExternalMdm
            ? _kDownloadModeExternalMdm
            : _kDownloadModeBuiltin;
        final effectiveSummary =
            '当前生效：${lib.effectiveDownloadChapters} 章节 / ${lib.effectiveGlobalImageConcurrency} 全局图片并发';
        final subtitleText =
            enabled ? effectiveSummary : '$effectiveSummary（关闭时沿用传统 4/8 上限）';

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
                  value: _kDownloadModeExternalMdm,
                  icon: Icon(Icons.open_in_new_outlined, size: 18),
                  label: Text('MDM'),
                ),
              ],
              selected: <String>{mode},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  _selectMode(lib, selection.first);
                }
              },
            ),
            const SizedBox(height: 10),
            Text(MdmAdapter.available
                ? '已检测到 Mister Download Manager。下载章节时自动创建 MDM 临时任务，最多同时处理 4 张图片。完成后请在本应用查看离线章节。'
                : '未检测到 Mister Download Manager 命令行工具，将使用内置下载器。'),
            if (mode == _kDownloadModeExternalMdm)
              Text('${MdmAdapter.executable}\\n保守模式、带查询参数的链接及失败页面使用内置下载。'),
          ],
        );
      },
    );
  }
}
