import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/labs_config.dart';
import 'package:pica_comic/utils/show_blurred_dialog.dart';

/// Experimental (Labs) settings page.
///
/// Downstream phases register their custom download and `.hime` plugin UI
/// sections via [downloadBuilder] and [pluginsBuilder], then call
/// [notifyHooksChanged] (or increment [hooksVersion]) so any mounted instance
/// rebuilds cleanly without modifying `settings_page.dart`.
class LabsSettingsPage extends StatefulWidget {
  const LabsSettingsPage({
    super.key,
    this.embedded = true,
  });

  final bool embedded;

  /// Extension hook for Phase 3 (download concurrency and custom downloader).
  static WidgetBuilder? downloadBuilder;

  /// Extension hook for Phase 4 (`.hime` plugin runtime).
  static WidgetBuilder? pluginsBuilder;

  /// Optional callback invoked when static hooks change.
  static VoidCallback? onHooksChanged;

  /// Listenable version counter bumped whenever extension hooks are updated.
  static final ValueNotifier<int> hooksVersion = ValueNotifier<int>(0);

  /// Notifies mounted [LabsSettingsPage] widgets that [downloadBuilder] or
  /// [pluginsBuilder] has changed.
  static void notifyHooksChanged() {
    hooksVersion.value++;
    onHooksChanged?.call();
  }

  @override
  State<LabsSettingsPage> createState() => _LabsSettingsPageState();
}

class _LabsSettingsPageState extends State<LabsSettingsPage> {
  bool _resetting = false;

  Future<void> _confirmAndLock() async {
    if (_resetting) return;
    final confirmed = await showBlurredDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('关闭并恢复默认'),
          content: const Text(
            '确定要关闭「实验性功能（测试）」并恢复默认配置吗？\n\n'
            '此操作将隐藏实验性功能设置入口，并关闭或重置实验性下载、图片翻译委派与插件配置。\n\n'
            '您的所有漫画、书架、下载文件与本地数据都会完整保留，不会被删除。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('关闭并恢复默认'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _resetting = true);
    try {
      await LabsConfig.instance.lockAndResetDefaults();
    } finally {
      if (mounted) {
        setState(() => _resetting = false);
      }
    }
  }

  Widget _buildWarningBanner(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer.withValues(alpha: isDark ? 0.45 : 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colors.tertiary.withValues(alpha: isDark ? 0.5 : 0.35),
          width: 0.9,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.science_outlined,
            size: 20,
            color: colors.onTertiaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '实验性功能（测试）：仅保存在本机设备，不会随备份导出或自动启用。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onTertiaryContainer,
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required Key cardKey,
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      key: cardKey,
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isDark ? 0.36 : 0.6),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholder(BuildContext context, String text) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.onSurfaceVariant,
        height: 1.45,
      ),
    );
  }

  Widget _buildResetCard(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isDark ? 0.36 : 0.6),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '退出实验性功能',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '隐藏本页面并将实验性下载与插件配置恢复为默认状态，不会删除任何用户文件或书架数据。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('labs-lock-and-reset-button'),
              onPressed: _resetting ? null : _confirmAndLock,
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.error,
                side: BorderSide(color: colors.error.withValues(alpha: 0.6)),
              ),
              icon: _resetting
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.error,
                      ),
                    )
                  : const Icon(Icons.restore_rounded, size: 18),
              label: const Text('关闭并恢复默认'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: LabsSettingsPage.hooksVersion,
      builder: (context, _, __) {
        final downloadWidget = LabsSettingsPage.downloadBuilder?.call(context);
        final pluginsWidget = LabsSettingsPage.pluginsBuilder?.call(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildWarningBanner(context),
            const SizedBox(height: 12),
            _buildSectionCard(
              context,
              cardKey: const ValueKey('labs-section-download'),
              icon: Icons.download_for_offline_outlined,
              title: '下载自定义',
              child: downloadWidget ??
                  _buildPlaceholder(
                    context,
                    '配置下载并发，或指定本机下载器程序。',
                  ),
            ),
            const SizedBox(height: 12),
            _buildSectionCard(
              context,
              cardKey: const ValueKey('labs-section-plugins'),
              icon: Icons.extension_outlined,
              title: '拓展插件（.hime）',
              child: pluginsWidget ??
                  _buildPlaceholder(
                    context,
                    '实验性拓展插件模块接入位：支持加载与管理本地 .hime 拓展插件运行时。',
                  ),
            ),
            const SizedBox(height: 12),
            if (App.isDesktop) ...[
              _buildSectionCard(
                context,
                cardKey: const ValueKey('labs-section-translation'),
                icon: Icons.translate,
                title: 'AI 翻译',
                child: ListenableBuilder(
                  listenable: LabsConfig.instance,
                  builder: (context, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('图片翻译委派（CLI / MCP）'),
                    subtitle: const Text('在 AI 翻译中显示 ChatGPT（Luna 即时模式）、Codex、Gemini CLI 和自定义 OpenAI 协议视觉模型。关闭后恢复原有翻译流程。'),
                    value: LabsConfig.instance.translationDelegation,
                    onChanged: _resetting
                        ? null
                        : (enabled) async {
                            try {
                              await LabsConfig.instance
                                  .setTranslationDelegation(enabled);
                            } on StateError catch (e) {
                              if (mounted) {
                                showToast(message: e.message);
                              }
                            }
                          },
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            _buildResetCard(context),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = _buildContent(context);
    if (widget.embedded) {
      return content;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('实验性功能（测试）')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: content,
      ),
    );
  }
}
