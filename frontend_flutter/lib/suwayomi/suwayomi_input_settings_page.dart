import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pica_comic/utils/show_blurred_dialog.dart';

import 'suwayomi_input_config.dart';
import 'suwayomi_nav_order_dialog.dart';
import 'suwayomi_service.dart';
import 'gamepad_console.dart';
import 'xbox_gamepad_service.dart';

class SuwayomiInputSettingsPage extends StatefulWidget {
  const SuwayomiInputSettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<SuwayomiInputSettingsPage> createState() =>
      _SuwayomiInputSettingsPageState();
}

class _SuwayomiInputSettingsPageState extends State<SuwayomiInputSettingsPage> {
  final _config = InputControlConfig.instance;
  final _gamepad = XboxGamepadService.instance;

  @override
  void initState() {
    super.initState();
    _config.addListener(_onChanged);
    _gamepad.connected.addListener(_onChanged);
    _gamepad.connectedCount.addListener(_onChanged);
    if (Platform.isWindows) {
      _gamepad.start();
    }
  }

  @override
  void dispose() {
    _config.removeListener(_onChanged);
    _gamepad.connected.removeListener(_onChanged);
    _gamepad.connectedCount.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _showNotice(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final scaffold = Scaffold.maybeOf(context);
    if (messenger != null &&
        scaffold != null &&
        ScaffoldMessenger.maybeOf(scaffold.context) == messenger) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _openKeyCaptureDialog(InputAction action) async {
    final result = await showBlurredDialog<_KeyCaptureResult>(
      context: context,
      builder: (context) => _KeyCaptureDialog(action: action),
    );
    if (result == null || !mounted) return;
    if (result.clear) {
      _config.setPrimaryKey(action, null);
      _showNotice('已清除「${action.label}」的键盘快捷键');
      return;
    }
    final binding = result.binding;
    if (binding == null) return;
    final conflict = _config.findKeyConflict(action, binding);
    if (conflict != null) {
      final remaining = (_config.keyBindings[conflict] ?? const <KeyBinding>[])
          .where((b) => b != binding)
          .toList();
      _config.setKeyBindings(conflict, remaining);
    }
    _config.setPrimaryKey(action, binding);
    _showNotice('已绑定「${action.label}」为 ${binding.displayLabel}');
  }

  Future<void> _openGamepadBindDialog(InputAction action) async {
    final result = await showBlurredDialog<_GamepadBindResult>(
      context: context,
      builder: (context) => _GamepadBindDialog(action: action),
    );
    if (result == null || !mounted) return;
    if (result.clear) {
      _config.setGamepadButton(action, null);
      _showNotice('已清除「${action.label}」的手柄按键');
      return;
    }
    final button = result.button;
    if (button == null) return;
    final conflict = _config.findGamepadConflict(action, button);
    if (conflict != null) {
      _config.setGamepadButton(conflict, null);
    }
    _config.setGamepadButton(action, button);
    _showNotice('已绑定「${action.label}」为 ${button.displayLabel}');
  }

  Future<void> _openViewButtonActionDialog() async {
    final chosen = await showPadChoiceDialog<WheelAction>(
      context: context,
      title: 'View 键功能',
      current: _config.viewButtonAction,
      options: [
        for (final action in WheelAction.values)
          (value: action, label: action.label, subtitle: null),
      ],
    );
    if (chosen != null && mounted) {
      _config.viewButtonAction = chosen;
      _showNotice('已将 View 键设为「${chosen.label}」');
    }
  }

  Future<void> _confirmResetDefaults() async {
    final confirmed = await showBlurredDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复默认设置'),
        content: const Text('将所有键盘快捷键、Xbox 手柄映射和摇杆参数恢复为默认配置，确定继续吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _config.resetDefaults();
      _showNotice('已恢复默认键位与手柄设置');
    }
  }

  Widget _buildStatusBadge(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final supported = Platform.isWindows;
    final connected = supported && _gamepad.connected.value;
    final count = _gamepad.connectedCount.value;

    final Color dotColor;
    final String statusText;
    if (!supported) {
      dotColor = colors.outline;
      statusText = '当前平台不支持 XInput';
    } else if (!_config.gamepadEnabled) {
      dotColor = colors.outline;
      statusText = '手柄控制已关闭';
    } else if (connected) {
      dotColor = Colors.green;
      statusText = '已连接 · $count 个手柄';
    } else {
      dotColor = colors.outline;
      statusText = '未检测到手柄';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: connected
            ? Colors.green.withValues(alpha: .10)
            : colors.surfaceContainerHighest.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: connected
              ? Colors.green.withValues(alpha: .35)
              : colors.outlineVariant.withValues(alpha: .35),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Xbox 手柄状态',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            statusText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: connected ? Colors.green : colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliderTile({
    required BuildContext context,
    required String title,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    if (_gamepad.console.value) {
      final step = divisions <= 0 ? (max - min) : (max - min) / divisions;
      final clamped = value.clamp(min, max).toDouble();
      final span = max - min;
      final progress = span <= 0 ? 0.0 : (clamped - min) / span;
      double snap(double raw) {
        if (step <= 0) return raw.clamp(min, max).toDouble();
        final snapped = (min + ((raw - min) / step).round() * step)
            .clamp(min, max)
            .toDouble();
        return double.parse(snapped.toStringAsFixed(4));
      }

      return PadStepperRow(
        title: title,
        valueLabel: valueLabel,
        progress: progress,
        onDecrement:
            clamped <= min + 1e-6 ? null : () => onChanged(snap(clamped - step)),
        onIncrement:
            clamped >= max - 1e-6 ? null : () => onChanged(snap(clamped + step)),
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: theme.textTheme.bodyMedium),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  valueLabel,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildGroupHeader(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6, left: 4),
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildKeyRow(BuildContext context, InputAction action) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bindings = _config.keyBindings[action] ?? const <KeyBinding>[];

    if (_gamepad.console.value) {
      return PadActionRow(
        title: action.label,
        icon: Icons.keyboard_rounded,
        trailingText: bindings.isEmpty
            ? '未绑定'
            : bindings.map((b) => b.displayLabel).join(' / '),
        active: bindings.isNotEmpty,
        onTap: () => _openKeyCaptureDialog(action),
      );
    }

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _openKeyCaptureDialog(action),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                action.label,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 12),
            if (bindings.isEmpty)
              _KeycapChip(
                label: '未绑定',
                muted: true,
                colors: colors,
              )
            else
              Flexible(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    for (final b in bindings)
                      _KeycapChip(
                        label: b.displayLabel,
                        muted: false,
                        colors: colors,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildGamepadRow(BuildContext context, InputAction action) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final button = _config.gamepadBindings[action];

    if (_gamepad.console.value) {
      return PadActionRow(
        title: action.label,
        icon: Icons.sports_esports_rounded,
        trailingText: button?.displayLabel ?? '未绑定',
        active: button != null,
        onTap: () => _openGamepadBindDialog(action),
      );
    }

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _openGamepadBindDialog(action),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                action.label,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 12),
            _GamepadPill(
              label: button?.displayLabel ?? '未绑定',
              muted: button == null,
              colors: colors,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final readerActions =
        InputAction.values.where((a) => a.isReaderAction).toList();
    final globalActions =
        InputAction.values.where((a) => !a.isReaderAction).toList();

    final isConsole = _gamepad.console.value;
    final sections = <Widget>[
      _InputSectionCard(
        title: '设备状态与参数',
        icon: Icons.sports_esports_rounded,
        children: [
          _buildStatusBadge(context),
          const SizedBox(height: 8),
          if (isConsole) ...[
            PadSwitchRow(
              icon: Icons.keyboard_rounded,
              title: '启用键盘控制',
              value: _config.keyboardEnabled,
              onChanged: (v) => _config.keyboardEnabled = v,
            ),
            PadSwitchRow(
              icon: Icons.sports_esports_rounded,
              title: '启用 Xbox 手柄',
              value: _config.gamepadEnabled,
              onChanged: (v) => _config.gamepadEnabled = v,
            ),
          ] else ...[
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('启用键盘控制'),
              value: _config.keyboardEnabled,
              onChanged: (v) => _config.keyboardEnabled = v,
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text('启用 Xbox 手柄'),
              value: _config.gamepadEnabled,
              onChanged: (v) => _config.gamepadEnabled = v,
            ),
          ],
          if (Platform.isWindows) ...[
            for (final rt in [false, true])
              if (isConsole)
                PadActionRow(
                  icon: rt ? Icons.rotate_right : Icons.rotate_left,
                  title: rt ? 'RT 右轮盘' : 'LT 左轮盘',
                  subtitle: _config.wheel(rt).map((a) => a.label).join(' · '),
                  trailingText: '${_config.wheel(rt).length} / 10',
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (_) => PadWheelEditor(right: rt),
                  ),
                )
              else
                ListTile(
                  leading: Icon(rt ? Icons.rotate_right : Icons.rotate_left),
                  title: Text(rt ? 'RT 右轮盘' : 'LT 左轮盘'),
                  subtitle: Text(
                      _config.wheel(rt).map((a) => a.label).join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  trailing: Text('${_config.wheel(rt).length} / 10'),
                  onTap: () => showDialog<void>(
                      context: context,
                      builder: (_) => PadWheelEditor(right: rt)),
                ),
            if (isConsole)
              PadActionRow(
                icon: Icons.menu_open_rounded,
                title: '自定义快捷菜单',
                subtitle:
                    _config.quickMenuItems.map((a) => a.label).join(' · '),
                trailingText:
                    '${_config.quickMenuItems.length} / ${WheelAction.maxQuickMenuItems}',
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => const PadQuickMenuEditor(),
                ),
              )
            else
              ListTile(
                leading: const Icon(Icons.menu_open_rounded),
                title: const Text('自定义快捷菜单'),
                subtitle: Text(
                  _config.quickMenuItems.map((a) => a.label).join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(
                  '${_config.quickMenuItems.length} / ${WheelAction.maxQuickMenuItems}',
                ),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => const PadQuickMenuEditor(),
                ),
              ),
            if (isConsole)
              PadActionRow(
                icon: Icons.smart_button_rounded,
                title: 'View 键功能',
                subtitle: _config.viewButtonAction.label,
                onTap: _openViewButtonActionDialog,
              )
            else
              ListTile(
                leading: const Icon(Icons.smart_button_rounded),
                title: const Text('View 键功能'),
                subtitle: Text(_config.viewButtonAction.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openViewButtonActionDialog,
              ),
            ListenableBuilder(
              listenable: SuwayomiService.instance,
              builder: (context, _) {
                final orderText =
                    formatNavTabOrder(SuwayomiService.instance.navTabOrder);
                return isConsole
                    ? PadActionRow(
                        icon: Icons.reorder_rounded,
                        title: '导航栏顺序',
                        subtitle: orderText,
                        onTap: () => showNavTabOrderDialog(context),
                      )
                    : ListTile(
                        leading: const Icon(Icons.reorder_rounded),
                        title: const Text('导航栏顺序'),
                        subtitle: Text(
                          orderText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => showNavTabOrderDialog(context),
                      );
              },
            ),
            const Text(
                '大屏模式 · 长按 LT 或 RT，推动左摇杆选择，松开扳机执行。LB / RB 切换页面，Y 打开键盘，Xbox 打开菜单，View 执行自定义功能。'),
            ListenableBuilder(
                listenable:
                    Listenable.merge([_gamepad.console, _gamepad.connected]),
                builder: (_, child) {
                  final subtitle = _config.autoConsoleOnConnect
                      ? '已开启热切换：连接自动进入，断开自动切回 PC 模式。'
                      : '连接手柄时询问。双击左摇杆可在手柄界面与 PC 模式间切换。';
                  return _gamepad.console.value
                      ? PadSwitchRow(
                          icon: Icons.tv_rounded,
                          title: '手柄界面',
                          subtitle: subtitle,
                          value: _gamepad.console.value,
                          onChanged: _gamepad.connected.value
                              ? _gamepad.chooseConsole
                              : null,
                        )
                      : SwitchListTile(
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          title: const Text('手柄界面'),
                          subtitle: Text(subtitle),
                          value: _gamepad.console.value,
                          onChanged: _gamepad.connected.value
                              ? _gamepad.chooseConsole
                              : null,
                        );
                }),
            if (isConsole)
              PadSwitchRow(
                icon: Icons.swap_horiz_rounded,
                title: '手柄热切换',
                subtitle: '开启后连接手柄自动进入手柄界面，断开手柄自动切回 PC 模式',
                value: _config.autoConsoleOnConnect,
                onChanged: (v) {
                  _config.autoConsoleOnConnect = v;
                  if (v && _gamepad.connected.value && !_gamepad.console.value) {
                    _gamepad.chooseConsole(true);
                  }
                },
              )
            else
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('手柄热切换'),
                subtitle: const Text('开启后连接手柄自动进入手柄界面，断开手柄自动切回 PC 模式'),
                value: _config.autoConsoleOnConnect,
                onChanged: (v) {
                  _config.autoConsoleOnConnect = v;
                  if (v && _gamepad.connected.value && !_gamepad.console.value) {
                    _gamepad.chooseConsole(true);
                  }
                },
              ),
            if (isConsole)
              PadSwitchRow(
                icon: Icons.mouse_rounded,
                title: '全局鼠标模式',
                subtitle: '单击左摇杆切换鼠标与快捷键。阅读器外双击左摇杆切换手柄界面。仅在本软件位于前台时响应。',
                value: _config.pointerMode,
                onChanged: (value) => _config.pointerMode = value,
              )
            else
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: const Text('全局鼠标模式'),
                subtitle: const Text(
                    '单击左摇杆切换鼠标与快捷键。阅读器外双击左摇杆切换手柄界面。仅在本软件位于前台时响应。'),
                value: _config.pointerMode,
                onChanged: (value) => _config.pointerMode = value,
              ),
            const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                    '旧版焦点导航 · 左摇杆或十字键移动焦点，A 确认，B 返回，X 长按操作，Y 键盘，右摇杆或 LB / RB 上下滚动。进入阅读器时自动暂停。')),
            if (_config.pointerMode) ...[
              const Padding(
                  padding: EdgeInsets.fromLTRB(8, 4, 8, 12),
                  child: Text(
                      '左摇杆移动指针，按住 LT 微调。右摇杆上下或左右滚动，LT + 右摇杆上下缩放（Ctrl + 滚轮）。\n'
                      'A 或 RT 左键，按住拖动。View 双击，X 右键，按下右摇杆为中键。\n'
                      'LB / RB 鼠标后退与前进。十字键控制方向，Menu 确认，B 返回。\n'
                      'Y 打开或关闭屏幕键盘。先点击输入框，再用指针选字。中/英键模拟 Shift，需系统输入法支持。')),
              _buildSliderTile(
                context: context,
                title: '指针速度',
                valueLabel: '${_config.pointerSpeed.toStringAsFixed(1)}×',
                value: _config.pointerSpeed,
                min: 0.3,
                max: 2.5,
                divisions: 22,
                onChanged: (v) => _config.pointerSpeed = v,
              ),
            ],
          ],
          _buildSliderTile(
            context: context,
            title: '摇杆死区',
            valueLabel: '${(_config.stickDeadzone * 100).round()}%',
            value: _config.stickDeadzone,
            min: InputControlConfig.minDeadzone,
            max: InputControlConfig.maxDeadzone,
            divisions: 50,
            onChanged: (v) => _config.stickDeadzone = v,
          ),
          _buildSliderTile(
            context: context,
            title: '摇杆滚动速度',
            valueLabel: '${_config.stickScrollSpeed.toStringAsFixed(1)}x',
            value: _config.stickScrollSpeed,
            min: InputControlConfig.minScrollSpeed,
            max: InputControlConfig.maxScrollSpeed,
            divisions: 21,
            onChanged: (v) => _config.stickScrollSpeed = v,
          ),
        ],
      ),
      const SizedBox(height: 14),
      _InputSectionCard(
        title: '键盘快捷键',
        icon: Icons.keyboard_rounded,
        children: [
          _buildGroupHeader(context, '阅读器'),
          for (final action in readerActions) _buildKeyRow(context, action),
          const SizedBox(height: 6),
          _buildGroupHeader(context, '全局导航'),
          for (final action in globalActions) _buildKeyRow(context, action),
        ],
      ),
      const SizedBox(height: 14),
      _InputSectionCard(
        title: 'Xbox 手柄按键（快捷键模式）',
        icon: Icons.gamepad_rounded,
        children: [
          _buildGroupHeader(context, '阅读器'),
          for (final action in readerActions) _buildGamepadRow(context, action),
          const SizedBox(height: 6),
          _buildGroupHeader(context, '全局导航'),
          for (final action in globalActions) _buildGamepadRow(context, action),
        ],
      ),
      const SizedBox(height: 16),
      if (isConsole)
        PadActionRow(
          icon: Icons.restore_rounded,
          title: '恢复默认设置',
          destructive: true,
          trailingIcon: null,
          onTap: _confirmResetDefaults,
        )
      else
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            onPressed: _confirmResetDefaults,
            icon: const Icon(Icons.restore_rounded, size: 18),
            label: const Text('恢复默认设置'),
          ),
        ),
    ];

    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: sections,
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('快捷键与手柄')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: sections,
          ),
        ),
      ),
    );
  }
}

class _InputSectionCard extends StatelessWidget {
  const _InputSectionCard({
    required this.title,
    required this.children,
    this.icon,
  });

  final String title;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isAmoled = colors.surface == Colors.black;
    final isDark = colors.brightness == Brightness.dark;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isAmoled ? const Color(0xFF0B0B0E) : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colors.outlineVariant.withValues(alpha: isAmoled ? .62 : .42),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color:
                          colors.primary.withValues(alpha: isDark ? .18 : .10),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 17, color: colors.primary),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .35),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _KeycapChip extends StatelessWidget {
  const _KeycapChip({
    required this.label,
    required this.muted,
    required this.colors,
  });

  final String label;
  final bool muted;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    final isAmoled = colors.surface == Colors.black;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: muted
            ? colors.surfaceContainerHighest.withValues(alpha: .35)
            : (isAmoled
                ? const Color(0xFF16161C)
                : colors.surfaceContainerHighest.withValues(alpha: .78)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: muted
              ? colors.outlineVariant.withValues(alpha: .30)
              : colors.outlineVariant.withValues(alpha: .72),
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: muted ? colors.onSurfaceVariant : colors.onSurface,
              fontWeight: muted ? FontWeight.w400 : FontWeight.w600,
            ),
      ),
    );
  }
}

class _GamepadPill extends StatelessWidget {
  const _GamepadPill({
    required this.label,
    required this.muted,
    required this.colors,
  });

  final String label;
  final bool muted;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: muted
            ? colors.surfaceContainerHighest.withValues(alpha: .35)
            : colors.primary.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: muted
              ? colors.outlineVariant.withValues(alpha: .30)
              : colors.primary.withValues(alpha: .38),
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: muted ? colors.onSurfaceVariant : colors.primary,
              fontWeight: muted ? FontWeight.w400 : FontWeight.w600,
            ),
      ),
    );
  }
}

class _KeyCaptureResult {
  const _KeyCaptureResult({this.binding, this.clear = false});

  final KeyBinding? binding;
  final bool clear;
}

class _KeyCaptureDialog extends StatefulWidget {
  const _KeyCaptureDialog({required this.action});

  final InputAction action;

  @override
  State<_KeyCaptureDialog> createState() => _KeyCaptureDialogState();
}

class _KeyCaptureDialogState extends State<_KeyCaptureDialog> {
  final FocusNode _focusNode = FocusNode();
  KeyBinding? _captured;

  @override
  void initState() {
    super.initState();
    final existing = InputControlConfig.instance.keyBindings[widget.action];
    if (existing != null && existing.isNotEmpty) {
      _captured = existing.first;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final key = event.logicalKey;
    final hw = HardwareKeyboard.instance;

    if (key == LogicalKeyboardKey.escape &&
        !hw.isControlPressed &&
        !hw.isAltPressed &&
        !hw.isShiftPressed) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }

    if (KeyBinding.isModifierKey(key)) {
      return KeyEventResult.handled;
    }

    setState(() {
      _captured = KeyBinding.fromLogicalKey(
        key,
        ctrl: hw.isControlPressed,
        alt: hw.isAltPressed,
        shift: hw.isShiftPressed,
      );
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final captured = _captured;
    final conflict = captured == null
        ? null
        : InputControlConfig.instance.findKeyConflict(widget.action, captured);

    return Focus(
      autofocus: true,
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: AlertDialog(
        title: Text('设置「${widget.action.label}」快捷键'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '请按下目标按键或组合键，按 Esc 取消',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: .42),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: .45),
                  ),
                ),
                child: Text(
                  captured?.displayLabel ?? '等待按键输入...',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: captured == null
                        ? colors.onSurfaceVariant
                        : colors.primary,
                  ),
                ),
              ),
              if (conflict != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.errorContainer.withValues(alpha: .55),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: colors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '与「${conflict.label}」冲突，保存后将替换原有绑定',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onErrorContainer,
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
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.pop(context, const _KeyCaptureResult(clear: true)),
            child: const Text('清除'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: captured == null
                ? null
                : () => Navigator.pop(
                      context,
                      _KeyCaptureResult(binding: captured),
                    ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}

class _GamepadBindResult {
  const _GamepadBindResult({this.button, this.clear = false});

  final GamepadButton? button;
  final bool clear;
}

class _GamepadBindDialog extends StatefulWidget {
  const _GamepadBindDialog({required this.action});

  final InputAction action;

  @override
  State<_GamepadBindDialog> createState() => _GamepadBindDialogState();
}

class _GamepadBindDialogState extends State<_GamepadBindDialog> {
  GamepadButton? _selected;

  @override
  void initState() {
    super.initState();
    _selected = InputControlConfig.instance.gamepadBindings[widget.action];
    XboxGamepadService.instance.captureCallback = _onGamepadCaptured;
  }

  @override
  void dispose() {
    if (XboxGamepadService.instance.captureCallback == _onGamepadCaptured) {
      XboxGamepadService.instance.captureCallback = null;
    }
    super.dispose();
  }

  void _onGamepadCaptured(GamepadButton button) {
    if (!mounted) return;
    setState(() => _selected = button);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = _selected;
    final conflict = selected == null
        ? null
        : InputControlConfig.instance
            .findGamepadConflict(widget.action, selected);

    return AlertDialog(
      title: Text('设置「${widget.action.label}」手柄按键'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: .32),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.sports_esports_rounded,
                      size: 18,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        selected == null
                            ? '鼠标模式请在下方选择，快捷键模式可直接按键'
                            : '当前已选：${selected.displayLabel}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (conflict != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.errorContainer.withValues(alpha: .55),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: colors.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '与「${conflict.label}」冲突，保存后将替换原有绑定',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final btn in GamepadButton.values
                      .where((b) => b != GamepadButton.lStickClick))
                    ChoiceChip(
                      label: Text(btn.displayLabel),
                      selected: selected == btn,
                      onSelected: (_) => setState(() => _selected = btn),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () =>
              Navigator.pop(context, const _GamepadBindResult(clear: true)),
          child: const Text('清除'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.pop(
                    context,
                    _GamepadBindResult(button: selected),
                  ),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
