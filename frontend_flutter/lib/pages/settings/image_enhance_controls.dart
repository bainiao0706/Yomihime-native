import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/foundation/appdata.dart';
import 'package:pica_comic/foundation/image_enhance_shader.dart';
import 'package:pica_comic/suwayomi/gamepad_console.dart';
import 'package:pica_comic/suwayomi/xbox_gamepad_service.dart';
import 'package:pica_comic/utils/translations.dart';
import 'image_enhance_preview.dart';

// Value order: [strength, clarity, contrast, vibrance, denoise, gamma].
const Map<String, List<double>> imageEnhancePresets = <String, List<double>>{
  '自然': [0.5, 0.0, 0.0, 0.0, 0.0, 0.0],
  '黑白线稿': [0.8, 0.25, 0.25, 0.0, 0.0, 0.0],
  '彩漫': [0.4, 0.15, 0.05, 0.25, 0.0, 0.0],
  '褪色修复': [0.6, 0.20, 0.60, 0.10, 0.15, -0.05],
  '去噪清晰': [0.9, 0.25, 0.15, 0.0, 0.45, 0.0],
  '夜间护眼': [0.4, 0.10, 0.0, 0.0, 0.20, -0.25],
};

// Display order preserves:
//   - first slider: 锐化强度
//   - last slider & last Icons.add: 色彩鲜艳度
const List<(String, int, int, double, double, double, double)>
    imageEnhanceControlSpecs = [
  (
    '锐化强度',
    ImageEnhanceShader.strengthSettingIndex,
    0,
    0.0,
    3.0,
    0.05,
    0.5,
  ),
  (
    '降噪',
    ImageEnhanceShader.denoiseSettingIndex,
    4,
    0.0,
    1.0,
    0.05,
    0.0,
  ),
  (
    '清晰度',
    ImageEnhanceShader.claritySettingIndex,
    1,
    0.0,
    1.0,
    0.05,
    0.0,
  ),
  (
    '对比度',
    ImageEnhanceShader.contrastSettingIndex,
    2,
    0.0,
    1.0,
    0.05,
    0.0,
  ),
  (
    '明暗调节',
    ImageEnhanceShader.gammaSettingIndex,
    5,
    -0.5,
    0.5,
    0.05,
    0.0,
  ),
  (
    '色彩鲜艳度',
    ImageEnhanceShader.vibranceSettingIndex,
    3,
    0.0,
    1.0,
    0.05,
    0.0,
  ),
];

class ImageEnhanceControls extends StatefulWidget {
  const ImageEnhanceControls({super.key, this.pageImage, this.onSave});

  final ImageInfo? Function()? pageImage;
  final VoidCallback? onSave;

  @override
  State<ImageEnhanceControls> createState() => _ImageEnhanceControlsState();
}

class _ImageEnhanceControlsState extends State<ImageEnhanceControls> {
  final shader = ImageEnhanceShader.instance;
  final _history = <List<double>>[];
  final _redoStack = <List<double>>[];
  List<double>? _beforeDrag;

  List<double> get _values => [
        shader.strength,
        shader.clarity,
        shader.contrast,
        shader.vibrance,
        shader.denoise,
        shader.gamma,
      ];

  void _save() {
    shader.revision.value++;
    if (widget.onSave != null) {
      widget.onSave!();
    } else {
      appdata.updateSettings();
    }
  }

  void _write(List<double> values) {
    for (final ctrl in imageEnhanceControlSpecs) {
      final idx = ctrl.$3;
      final v = idx < values.length ? values[idx] : ctrl.$7;
      ImageEnhanceShader.writeSetting(ctrl.$2, v.toStringAsFixed(2));
    }
  }

  void _apply(
    List<double> values, {
    bool undo = false,
    bool redo = false,
  }) {
    final before = _beforeDrag ?? _values;
    _beforeDrag = null;
    setState(() => _write(values));
    if (listEquals(before, _values)) return;
    if (undo) {
      if (_redoStack.length == 20) _redoStack.removeAt(0);
      _redoStack.add(before);
    } else if (redo) {
      if (_history.length == 20) _history.removeAt(0);
      _history.add(before);
    } else {
      if (_history.length == 20) _history.removeAt(0);
      _history.add(before);
      _redoStack.clear();
    }
    _save();
  }

  Future<void> _savePresetDialog() async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => const _SavePresetDialog(),
    );
    if (!mounted || name == null || name.isEmpty) return;
    setState(() => shader.saveCustomPreset(name, _values));
    _save();
  }

  String _formatValue(int valueIndex, double value) {
    if (valueIndex == 0) return value.toStringAsFixed(2);
    if (valueIndex == 5) {
      final pct = (value * 100).round();
      return '${pct > 0 ? "+" : ""}$pct%';
    }
    return '${(value * 100).round()}%';
  }

  Widget _sliderRow(int controlIndex, List<double> values) {
    final (name, _, valueIndex, min, baseMax, step, defaultVal) =
        imageEnhanceControlSpecs[controlIndex];
    final rawValue = values[valueIndex];
    final max = valueIndex == 0
        ? math.max(baseMax, rawValue.clamp(0.0, ImageEnhanceShader.maxStrength))
        : baseMax;
    final value = rawValue.clamp(min, max);
    final title = name.tl;
    final label = _formatValue(valueIndex, value);
    final divisions = ((max - min) / step).round();

    if (XboxGamepadService.instance.console.value) {
      final span = max - min;
      final progress = span <= 0 ? 0.0 : (value - min) / span;
      void stepBy(double delta) {
        final next = (value + delta).clamp(min, max);
        final updated = List<double>.of(_values);
        updated[valueIndex] = double.parse(next.toStringAsFixed(2));
        _apply(updated);
      }

      return PadStepperRow(
        title: title,
        valueLabel: label,
        progress: progress,
        onDecrement: value <= min + 1e-6 ? null : () => stepBy(-step),
        onIncrement: value >= max - 1e-6 ? null : () => stepBy(step),
      );
    }

    Widget adjust(bool increase) => IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '${increase ? "增加" : "减少"}$title',
          icon: Icon(increase ? Icons.add : Icons.remove, size: 17),
          onPressed: (increase ? value >= max : value <= min)
              ? null
              : () {
                  final next = (value + (increase ? step : -step)).clamp(min, max);
                  final updated = List<double>.of(_values);
                  updated[valueIndex] = double.parse(next.toStringAsFixed(2));
                  _apply(updated);
                },
        );

    return Row(children: [
      SizedBox(
        width: 74,
        child: Text(title, style: Theme.of(context).textTheme.bodyMedium),
      ),
      adjust(false),
      Expanded(
        child: Slider(
          padding: const EdgeInsets.symmetric(horizontal: 7),
          value: value,
          min: min,
          max: max,
          divisions: divisions > 0 ? divisions : 1,
          label: label,
          onChangeStart: (_) => _beforeDrag = _values,
          onChanged: (next) {
            _beforeDrag ??= _values;
            final updated = List<double>.of(_values);
            updated[valueIndex] = double.parse(next.toStringAsFixed(2));
            setState(() => _write(updated));
          },
          onChangeEnd: (next) {
            final updated = List<double>.of(_values);
            updated[valueIndex] = double.parse(next.toStringAsFixed(2));
            _apply(updated);
          },
        ),
      ),
      adjust(true),
      Tooltip(
        message: '点击重置$title',
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: (value - defaultVal).abs() < 0.001
              ? null
              : () {
                  final updated = List<double>.of(_values);
                  updated[valueIndex] = defaultVal;
                  _apply(updated);
                },
          child: SizedBox(
            width: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Text(label, textAlign: TextAlign.end),
            ),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = appdata.settings.length >
            ImageEnhanceShader.enabledSettingIndex &&
        appdata.settings[ImageEnhanceShader.enabledSettingIndex] == '1';
    final values = _values;
    final builtInPreset = imageEnhancePresets.entries
        .where((e) => listEquals(e.value, values))
        .firstOrNull
        ?.key;
    final customPresets = shader.customPresets;
    final customMatch = customPresets
        .where((e) => listEquals(e.values, values))
        .firstOrNull
        ?.name;
    final activePreset = builtInPreset ?? customMatch;
    final console = XboxGamepadService.instance.console.value;
    void setEnabled(bool v) {
      setState(() => ImageEnhanceShader.writeSetting(
            ImageEnhanceShader.enabledSettingIndex,
            v ? '1' : '0',
          ));
      _save();
    }

    final enabledSubtitle = enabled
        ? '${activePreset ?? "自定义"} · 仅影响阅读显示'
        : '调整线条、降噪、明暗和色彩，保留原图';

    if (console) {
      final currentPresetKey = builtInPreset != null
          ? 'builtin:$builtInPreset'
          : customMatch != null
              ? 'custom:$customMatch'
              : '';
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PadSwitchRow(
          icon: Icons.auto_fix_high_outlined,
          title: '图像增强'.tl,
          subtitle: enabledSubtitle,
          value: enabled,
          onChanged: setEnabled,
        ),
        if (enabled) ...[
          PadActionRow(
            icon: Icons.tune_outlined,
            title: '增强预设'.tl,
            subtitle: '选择内置预设或已保存的自定义预设',
            trailingText: activePreset ?? '自定义',
            onTap: () async {
              final chosen = await showPadChoiceDialog<String>(
                context: context,
                title: '选择增强预设'.tl,
                current: currentPresetKey,
                options: [
                  for (final entry in imageEnhancePresets.entries)
                    (value: 'builtin:${entry.key}', label: entry.key, subtitle: null),
                  for (final preset in customPresets)
                    (
                      value: 'custom:${preset.name}',
                      label: preset.name,
                      subtitle: '自定义预设',
                    ),
                ],
              );
              if (chosen == null || !mounted) return;
              if (chosen.startsWith('builtin:')) {
                final key = chosen.substring('builtin:'.length);
                final presetValues = imageEnhancePresets[key];
                if (presetValues != null) _apply(presetValues);
              } else if (chosen.startsWith('custom:')) {
                final name = chosen.substring('custom:'.length);
                final match =
                    customPresets.where((p) => p.name == name).firstOrNull;
                if (match != null) _apply(match.values);
              }
            },
          ),
          PadActionRow(
            icon: Icons.bookmark_add_outlined,
            title: '保存预设',
            subtitle: '将当前参数保存为自定义预设',
            onTap: _savePresetDialog,
          ),
          if (customMatch != null)
            PadActionRow(
              icon: Icons.delete_outline,
              title: '删除自定义预设「$customMatch」',
              destructive: true,
              onTap: () {
                setState(() => shader.deleteCustomPreset(customMatch));
                _save();
              },
            ),
          const SizedBox(height: 8),
          ImageEnhancePreview(pageImage: widget.pageImage),
          for (var i = 0; i < imageEnhanceControlSpecs.length; i++)
            _sliderRow(i, values),
          PadActionRow(
            icon: Icons.undo,
            title: '撤销',
            onTap: _history.isEmpty
                ? null
                : () => _apply(_history.removeLast(), undo: true),
          ),
          PadActionRow(
            icon: Icons.redo,
            title: '重做',
            onTap: _redoStack.isEmpty
                ? null
                : () => _apply(_redoStack.removeLast(), redo: true),
          ),
          PadActionRow(
            icon: Icons.restore,
            title: '恢复默认',
            onTap: builtInPreset == '自然'
                ? null
                : () => _apply(imageEnhancePresets['自然']!),
          ),
        ],
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('图像增强'.tl),
        subtitle: Text(enabledSubtitle),
        value: enabled,
        onChanged: setEnabled,
      ),
      if (enabled) ...[
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final entry in imageEnhancePresets.entries)
            ChoiceChip(
              label: Text(entry.key),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selected: builtInPreset == entry.key,
              onSelected: (_) => _apply(entry.value),
            ),
          for (final preset in customPresets)
            InputChip(
              label: Text(preset.name),
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selected: customMatch == preset.name,
              onSelected: (_) => _apply(preset.values),
              onDeleted: () {
                setState(() => shader.deleteCustomPreset(preset.name));
                _save();
              },
            ),
          ActionChip(
            avatar: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('保存预设'),
            visualDensity: VisualDensity.compact,
            onPressed: _savePresetDialog,
          ),
        ]),
        const SizedBox(height: 8),
        ImageEnhancePreview(pageImage: widget.pageImage),
        for (var i = 0; i < imageEnhanceControlSpecs.length; i++)
          _sliderRow(i, values),
        Wrap(alignment: WrapAlignment.end, children: [
          TextButton.icon(
            icon: const Icon(Icons.undo, size: 18),
            label: const Text('撤销'),
            onPressed: _history.isEmpty
                ? null
                : () => _apply(_history.removeLast(), undo: true),
          ),
          TextButton.icon(
            icon: const Icon(Icons.redo, size: 18),
            label: const Text('重做'),
            onPressed: _redoStack.isEmpty
                ? null
                : () => _apply(_redoStack.removeLast(), redo: true),
          ),
          TextButton.icon(
            icon: const Icon(Icons.restore, size: 18),
            label: const Text('恢复默认'),
            onPressed: builtInPreset == '自然'
                ? null
                : () => _apply(imageEnhancePresets['自然']!),
          ),
        ]),
      ],
    ]);
  }
}

class _SavePresetDialog extends StatefulWidget {
  const _SavePresetDialog();

  @override
  State<_SavePresetDialog> createState() => _SavePresetDialogState();
}

class _SavePresetDialogState extends State<_SavePresetDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('保存为自定义预设'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 16,
        decoration: const InputDecoration(
          labelText: '预设名称',
          hintText: '例如：老漫精修',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
