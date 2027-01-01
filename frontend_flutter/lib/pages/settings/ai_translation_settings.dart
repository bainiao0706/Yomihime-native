part of 'settings_page.dart';

class AiTranslationSettingsPage extends StatefulWidget {
  const AiTranslationSettingsPage({
    super.key,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.chapterId,
    this.embedded = false,
  });

  final void Function(String key)? onChanged;
  final String? comicId;
  final String? comicSource;
  final String? chapterId;
  final bool embedded;

  @override
  State<AiTranslationSettingsPage> createState() =>
      _AiTranslationSettingsPageState();
}

class _AiTranslationSettingsPageState extends State<AiTranslationSettingsPage> {
  late bool _translationAdvanced;
  List<String> _detectedGpus = const [];
  bool _detectingGpu = false;

  bool get _console => XboxGamepadService.instance.console.value;

  @override
  void initState() {
    super.initState();
    _translationAdvanced = TranslationPerformanceConfig.current ==
        TranslationPerformancePreset.custom;
    LabsConfig.instance.addListener(_onExternalChange);
    ImageTranslationService.instance.addListener(_onExternalChange);
    TranslationModelStore.instance.addListener(_onExternalChange);
    TranslationActivityTracker.instance.addListener(_onExternalChange);
    XboxGamepadService.instance.console.addListener(_onExternalChange);
    if (App.isDesktop && Platform.isWindows) {
      unawaited(_detectGpus());
    }
  }

  @override
  void dispose() {
    LabsConfig.instance.removeListener(_onExternalChange);
    ImageTranslationService.instance.removeListener(_onExternalChange);
    TranslationModelStore.instance.removeListener(_onExternalChange);
    TranslationActivityTracker.instance.removeListener(_onExternalChange);
    XboxGamepadService.instance.console.removeListener(_onExternalChange);
    super.dispose();
  }

  void _onExternalChange() {
    if (mounted) setState(() {});
  }

  Future<void> _detectGpus({bool forceRefresh = false}) async {
    if (_detectingGpu) return;
    setState(() => _detectingGpu = true);
    final gpus = await OrtRuntime.detectWindowsGpus(forceRefresh: forceRefresh);
    if (!mounted) return;
    setState(() {
      _detectedGpus = gpus;
      _detectingGpu = false;
    });
  }

  TranslationConfig _effectiveTranslationConfig() {
    var comicId = widget.comicId;
    if (comicId == null) return TranslationConfig.global;
    return TranslationConfig.of(comicId, widget.comicSource);
  }

  String _effectiveSourceLang() => _effectiveTranslationConfig().sourceLang;

  String _effectiveTargetLang() => _effectiveTranslationConfig().targetLang;

  Map<String, String> _targetLanguageOptions() {
    var options = {
      for (var e in TranslationTargets.builtIn.entries) e.key: e.value.label.tl,
      for (var e in TranslationTargets.custom) e.code: e.name,
    };
    var current = _effectiveTargetLang();
    options.putIfAbsent(current, () => current);
    return options;
  }

  Map<String, String> _sourceLanguageOptions() {
    var options = {
      'auto': '自动检测'.tl,
      for (var e in TranslationSources.builtIn.entries) e.key: e.value.tl,
      for (var e in TranslationSources.custom) e.code: e.name,
    };
    var current = _effectiveSourceLang();
    options.putIfAbsent(current, () => current);
    return options;
  }

  int _customLanguageCount() =>
      TranslationSources.custom.length + TranslationTargets.custom.length;

  String _activeProviderSubtitle() {
    var active = LlmProviderStore.active;
    if (active == null) return '未配置'.tl;
    var label = active.name.isNotEmpty
        ? active.name
        : active.isPublicFree
            ? '谷歌翻译（免 Key）'.tl
            : active.url.isNotEmpty
                ? active.url
                : '未命名服务商'.tl;
    var count = LlmProviderStore.providers.length;
    if (count > 1) {
      label +=
          ' (${'共 @count 个'.tlParams({'count': count.toString()})})';
    }
    return label;
  }

  void _showTranslationHelp() => _showTranslationUsageGuide(context);

  Future<void> _mcpAction({bool install = false}) async {
    final dialog = showLoadingDialog(
      context,
      message: install ? '正在安装 MCP 运行环境'.tl : '正在检查翻译服务'.tl,
      allowCancel: false,
    );
    String message;
    try {
      if (install) {
        await McpTranslation.install();
        ImageTranslationService.instance.translationEngineChanged();
        TranslationModels.availability.value++;
        if (mounted) setState(() {});
      }
      message = await McpTranslation.check();
    } catch (e) {
      message = e.toString();
    } finally {
      dialog.close();
    }
    if (mounted) context.showMessage(message: message);
  }

  Future<void> _selectMcp(String? value) async {
    if (value == null || value == McpTranslation.selected) return;
    await McpTranslation.select(value);
    ImageTranslationService.instance.translationEngineChanged();
    TranslationModels.availability.value++;
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call('localMcpTranslation');
  }

  void _enableGoogleTranslateQuickly() {
    final existing = LlmProviderStore.providers
        .where((p) => p.isPublicFree)
        .firstOrNull;
    if (existing != null) {
      LlmProviderStore.setActive(existing.id);
    } else {
      final created = LlmProvider(
        id: const Uuid().v4(),
        name: 'Google 翻译（免费）',
        url: '',
        key: '',
        model: '',
        kind: LlmProviderKind.publicFree,
      );
      LlmProviderStore.add(created);
      LlmProviderStore.setActive(created.id);
    }
    ImageTranslationService.instance.translationEngineChanged();
    setState(() {});
    widget.onChanged?.call('imageTranslationActiveProviderId');
    context.showMessage(message: '已切换为 Google 翻译（免 Key，自动走代理与双端点）'.tl);
  }

  Future<void> _setupGeminiApiQuickly() async {
    final result = await showDialog<({String key, String model})>(
      context: context,
      builder: (_) => const _GeminiQuickSetupDialog(),
    );
    if (result == null || !mounted) return;
    final provider = LlmProvider(
      id: const Uuid().v4(),
      name: 'Gemini 官方 API',
      url: 'https://generativelanguage.googleapis.com/v1beta/openai',
      key: result.key,
      model: result.model,
      kind: LlmProviderKind.openai,
    );
    LlmProviderStore.add(provider);
    LlmProviderStore.setActive(provider.id);
    ImageTranslationService.instance.translationEngineChanged();
    setState(() {});
    widget.onChanged?.call('imageTranslationActiveProviderId');
    context.showMessage(message: '已添加并启用 Gemini 官方 API');
  }

  Future<void> _pickDelegationModel() async {
    final provider = McpTranslation.selected;
    if (provider.isEmpty || provider == 'custom') return;
    await showDialog<void>(
      context: context,
      builder: (_) => _CliModelEffortPickerDialog(provider: provider),
    );
    ImageTranslationService.instance.translationEngineChanged();
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call('localMcpModel');
  }

  Future<void> _pickLlmModel() async {
    final active = LlmProviderStore.active;
    if (active == null || active.kind != LlmProviderKind.openai) return;
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _LlmModelPickerDialog(provider: active),
    );
    if (chosen == null || chosen.trim().isEmpty) return;
    LlmProviderStore.update(active.copyWith(model: chosen.trim()));
    ImageTranslationService.instance.translationEngineChanged();
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call('imageTranslationActiveProviderId');
  }

  void _testTranslation() async {
    final useDelegation = McpTranslation.enabled;
    if (useDelegation) {
      if (!McpTranslation.ready) {
        context.showMessage(message: '请先完成当前委派引擎的配置或安装'.tl);
        return;
      }
    } else if (!LlmTranslator.isConfigured) {
      context.showMessage(message: '请先添加一个翻译服务'.tl);
      return;
    }
    final engineName = useDelegation
        ? McpTranslation.activeDisplayLabel
        : _activeProviderSubtitle();
    var canceled = false;
    BuildContext? dialogCtx;
    String? result;
    String? error;

    final future = () async {
      try {
        final LlmTranslationResult res = useDelegation
            ? await McpTranslation.translateTexts(
                const ['こんにちは', 'ありがとう'],
                _effectiveTargetLang(),
                sourceLang: _effectiveSourceLang(),
                shouldCancel: () => canceled,
              ).timeout(const Duration(seconds: 45))
            : await LlmTranslator.translateBatch(
                const ['こんにちは', 'ありがとう'],
                _effectiveTargetLang(),
              ).timeout(const Duration(seconds: 45));
        result = res.texts.where((t) => t.isNotEmpty).join(' / ');
        if (result!.isEmpty) {
          error = '模型返回了空结果'.tl;
          result = null;
        }
      } on TimeoutException {
        error = '测试翻译超时（45s），请检查网络、模型名称或服务状态。';
      } catch (e) {
        error = e.toString();
      }
    }();

    unawaited(
      showDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (ctx) {
          dialogCtx = ctx;
          return AlertDialog(
            title: Text('正在测试翻译'.tl),
            content: Row(
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text('正在请求 [$engineName]…（最长 45s）'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  canceled = true;
                  if (useDelegation) McpTranslation.abortActive();
                  final d = dialogCtx;
                  dialogCtx = null;
                  if (d != null && d.mounted) Navigator.of(d).pop();
                },
                child: const Text('取消'),
              ),
            ],
          );
        },
      ).whenComplete(() {
        dialogCtx = null;
      }),
    );

    await future;
    final activeDialog = dialogCtx;
    dialogCtx = null;
    if (activeDialog != null && activeDialog.mounted) {
      Navigator.of(activeDialog).pop();
    }
    if (canceled || !mounted) return;
    showDialog(
      context: context,
      builder: (context) => ContentDialog(
        title: error == null ? '翻译成功'.tl : '翻译失败'.tl,
        content: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            error ?? '[$engineName]\nこんにちは / ありがとう →\n$result',
            style: ts.s14,
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => context.pop(),
            child: Text('确定'.tl),
          ),
        ],
      ),
    );
  }

  void _setTranslationPreset(String value) {
    var preset = TranslationPerformanceConfig.fromSetting(value);
    TranslationPerformanceConfig.apply(preset);
    setState(() {
      _translationAdvanced = preset == TranslationPerformancePreset.custom;
    });
  }

  void _markTranslationCustom(String key) {
    TranslationPerformanceConfig.markCustom(save: false);
    setState(() {});
    widget.onChanged?.call(key);
  }

  Future<void> _open(Widget page) async {
    await context.to(() => page);
    if (mounted) setState(() {});
  }

  Widget _translationGroup() {
    return _TranslationExpansionTile(
      expansionKey: const PageStorageKey('readerTranslationGroup'),
      initiallyExpanded: true,
      icon: Icons.translate,
      title: 'AI 翻译（实验性）'.tl,
      children: [
        _TranslationCallbackSetting(
          title: 'AI 翻译怎么用'.tl,
          subtitle: '配置与使用说明'.tl,
          actionTitle: '帮助'.tl,
          callback: _showTranslationHelp,
        ),
        if (widget.comicId != null && widget.comicSource != null)
          if (_console)
            PadSwitchRow(
              icon: Icons.translate_rounded,
              title: '阅读时翻译页面'.tl,
              subtitle: '仅对本漫画生效。页面翻译完成前先显示原图。'.tl,
              value: ImageTranslationService.isEnabledForComic(
                widget.comicId!,
                widget.comicSource!,
              ),
              onChanged: (value) {
                ImageTranslationService.setEnabledForComic(
                  widget.comicId!,
                  widget.comicSource!,
                  value,
                );
                appdata.saveData();
                setState(() {});
                widget.onChanged?.call('enableImageTranslation');
              },
            )
          else
            ListTile(
              title: Text('阅读时翻译页面'.tl),
              subtitle: Text(
                '仅对本漫画生效。页面翻译完成前先显示原图。'.tl,
              ),
              trailing: Switch(
                value: ImageTranslationService.isEnabledForComic(
                  widget.comicId!,
                  widget.comicSource!,
                ),
                onChanged: (value) {
                  ImageTranslationService.setEnabledForComic(
                    widget.comicId!,
                    widget.comicSource!,
                    value,
                  );
                  appdata.saveData();
                  setState(() {});
                  widget.onChanged?.call('enableImageTranslation');
                },
              ),
            )
        else if (_console)
          PadActionRow(
            icon: Icons.translate_rounded,
            title: '阅读时翻译页面'.tl,
            subtitle: '请在漫画详情页或阅读器设置中对具体漫画开启。'.tl,
            trailingIcon: null,
            onTap: null,
          )
        else
          ListTile(
            title: Text('阅读时翻译页面'.tl),
            subtitle: Text(
              '请在漫画详情页或阅读器设置中对具体漫画开启。'.tl,
            ),
            enabled: false,
          ),
        if (_console)
          PadSwitchRow(
            icon: Icons.auto_mode_rounded,
            title: '阅读时自动翻译',
            subtitle: '默认关闭：开启后翻页自动排队翻译；在翻译队列点击一次取消后自动关闭。',
            value: TranslationConfig.autoTranslateOnRead,
            onChanged: (value) {
              appdata.translationSettings[
                  TranslationConfig.autoTranslateOnReadKey] = value;
              appdata.saveData();
              ImageTranslationService.instance.translationEngineChanged();
              setState(() {});
              widget.onChanged?.call(TranslationConfig.autoTranslateOnReadKey);
            },
          )
        else
          SwitchListTile(
            title: const Text('阅读时自动翻译'),
            subtitle: const Text(
              '默认关闭：开启后翻页自动排队翻译；在翻译队列点击一次取消后自动关闭。',
            ),
            value: TranslationConfig.autoTranslateOnRead,
            onChanged: (value) {
              appdata.translationSettings[
                  TranslationConfig.autoTranslateOnReadKey] = value;
              appdata.saveData();
              ImageTranslationService.instance.translationEngineChanged();
              setState(() {});
              widget.onChanged?.call(TranslationConfig.autoTranslateOnReadKey);
            },
          ),
        if (App.isDesktop && Platform.isWindows)
          if (_console) ...[
            PadActionRow(
              icon: Icons.memory_outlined,
              title: '本地 OCR 计算设备',
              subtitle: [
                _detectingGpu
                    ? '正在检测本机 GPU…'
                    : (_detectedGpus.isNotEmpty
                        ? '当前 GPU：${_detectedGpus.join(' / ')}'
                        : '未检测到硬件 GPU'),
                OrtRuntime.isDirectMlAvailable
                    ? 'DirectML 已就绪，GPU 不可用时自动回退 CPU'
                    : 'DirectML 不可用，将自动回退 CPU',
              ].join(' · '),
              trailingText:
                  TranslationConfig.useGpu ? 'GPU（DirectML）' : 'CPU',
              onTap: () async {
                final chosen = await showPadChoiceDialog<bool>(
                  context: context,
                  title: '本地 OCR 计算设备',
                  current: TranslationConfig.useGpu,
                  options: const [
                    (
                      value: true,
                      label: 'GPU（DirectML）',
                      subtitle: '硬件加速，不可用时自动回退 CPU',
                    ),
                    (
                      value: false,
                      label: 'CPU',
                      subtitle: '兼容性最佳',
                    ),
                  ],
                );
                if (chosen == null || !mounted) return;
                appdata.translationSettings[TranslationConfig.useGpuKey] =
                    chosen;
                appdata.saveData();
                TranslationWorker.instance.release();
                ImageTranslationService.instance.translationEngineChanged();
                setState(() {});
                widget.onChanged?.call(TranslationConfig.useGpuKey);
              },
            ),
            PadActionRow(
              icon: Icons.refresh_rounded,
              title: '检测 GPU',
              subtitle: _detectingGpu ? '正在检测本机 GPU…' : '重新扫描本机可用显卡',
              trailingText: _detectingGpu ? '检测中…' : '检测',
              onTap: _detectingGpu ? null : () => _detectGpus(forceRefresh: true),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '本地 OCR 计算设备',
                          style: TextStyle(fontSize: 15),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _detectingGpu
                            ? null
                            : () => _detectGpus(forceRefresh: true),
                        icon: _detectingGpu
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.memory_outlined, size: 16),
                        label: const Text('检测 GPU'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      _detectingGpu
                          ? '正在检测本机 GPU…'
                          : (_detectedGpus.isNotEmpty
                              ? '当前 GPU：${_detectedGpus.join(' / ')}'
                              : '未检测到硬件 GPU'),
                      OrtRuntime.isDirectMlAvailable
                          ? 'DirectML 已就绪，GPU 不可用时自动回退 CPU'
                          : 'DirectML 不可用，将自动回退 CPU',
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(
                        value: true,
                        icon: Icon(Icons.bolt_outlined, size: 16),
                        label: Text('GPU（DirectML）'),
                      ),
                      ButtonSegment<bool>(
                        value: false,
                        icon: Icon(Icons.developer_board_outlined, size: 16),
                        label: Text('CPU'),
                      ),
                    ],
                    selected: {TranslationConfig.useGpu},
                    onSelectionChanged: (selection) {
                      final value = selection.first;
                      appdata.translationSettings[TranslationConfig.useGpuKey] =
                          value;
                      appdata.saveData();
                      TranslationWorker.instance.release();
                      ImageTranslationService.instance
                          .translationEngineChanged();
                      setState(() {});
                      widget.onChanged?.call(TranslationConfig.useGpuKey);
                    },
                  ),
                ],
              ),
            ),
        if (App.isDesktop && LabsConfig.instance.translationDelegation) ...[
          if (_console)
            PadActionRow(
              icon: Icons.hub_outlined,
              title: '图片翻译委派（CLI / MCP）'.tl,
              subtitle:
                  '仅本机生效。开启后，对已启用翻译的漫画，整页图片和术语表将交给所选服务，可能上传云端并产生费用。'.tl,
              trailingText: McpTranslation.enabled
                  ? (McpTranslation.providers[McpTranslation.selected]?.tl ??
                      McpTranslation.selected)
                  : '关闭'.tl,
              onTap: () async {
                final current =
                    McpTranslation.enabled ? McpTranslation.selected : '';
                final chosen = await showPadChoiceDialog<String>(
                  context: context,
                  title: '图片翻译委派（CLI / MCP）'.tl,
                  current: current,
                  options: [
                    (value: '', label: '关闭（使用原有流程）'.tl, subtitle: null),
                    for (final entry in McpTranslation.providers.entries)
                      (value: entry.key, label: entry.value.tl, subtitle: null),
                  ],
                );
                if (chosen != null && mounted) {
                  await _selectMcp(chosen);
                }
              },
            )
          else ...[
            ListTile(
              title: Text('图片翻译委派（CLI / MCP）'.tl),
              subtitle: Text(
                  '仅本机生效。开启后，对已启用翻译的漫画，整页图片和术语表将交给所选服务，可能上传云端并产生费用。'.tl),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: DropdownButton<String>(
                value: McpTranslation.enabled ? McpTranslation.selected : '',
                isExpanded: true,
                items: [
                  DropdownMenuItem(value: '', child: Text('关闭（使用原有流程）'.tl)),
                  for (final entry in McpTranslation.providers.entries)
                    DropdownMenuItem(
                        value: entry.key, child: Text(entry.value.tl)),
                ],
                onChanged: _selectMcp,
              ),
            ),
          ],
          if (McpTranslation.enabled && McpTranslation.selected != 'custom')
            _TranslationCallbackSetting(
              title: '翻译模型与思考级别'.tl,
              subtitle: McpTranslation.activeDisplayLabel,
              actionTitle: '选择模型'.tl,
              callback: _pickDelegationModel,
            ),
          if (McpTranslation.enabled)
            if (_console)
              PadSwitchRow(
                icon: Icons.document_scanner_outlined,
                title: '本地识字与嵌字（不上传原图）',
                subtitle: '先下载本地 OCR 模型。识别后按阅读顺序发送对白、气泡坐标和术语表，原图留在本机。译文返回后由本机擦字、断行并嵌字。',
                value: McpTranslation.useLocalOcr,
                onChanged: (value) async {
                  await McpTranslation.setUseLocalOcr(value);
                  ImageTranslationService.instance.translationEngineChanged();
                  if (!mounted) return;
                  setState(() {});
                  widget.onChanged?.call('localMcpUseLocalOcr');
                },
              )
            else
              SwitchListTile(
                title: const Text('本地识字与嵌字（不上传原图）'),
                subtitle: const Text(
                  '先下载本地 OCR 模型。识别后按阅读顺序发送对白、气泡坐标和术语表，原图留在本机。译文返回后由本机擦字、断行并嵌字。',
                ),
                value: McpTranslation.useLocalOcr,
                onChanged: (value) async {
                  await McpTranslation.setUseLocalOcr(value);
                  ImageTranslationService.instance.translationEngineChanged();
                  if (!mounted) return;
                  setState(() {});
                  widget.onChanged?.call('localMcpUseLocalOcr');
                },
              ),
          if (McpTranslation.useLocalOcr)
            _TranslationSelectSetting(
              title: '本地嵌字模型（文字消除）'.tl,
              settingKey: TranslationConfig.inpaintKeyName,
              help: '智能消除会重建气泡背景；色块遮盖使用纯色方块覆盖原文。'.tl,
              optionTranslation: {
                'smart': '智能消除'.tl,
                'patch': '色块遮盖'.tl,
              },
              comicId: widget.comicId,
              comicSource: widget.comicSource,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call('imageTranslationInpaintMode');
              },
            ),
          if (McpTranslation.enabled && McpTranslation.direct)
            _TranslationCallbackSetting(
              title: '本机 CLI 直连'.tl,
              subtitle: '自动查找本机程序，无需安装 Python 或 MCP。检查仅获取版本和路径。'.tl,
              actionTitle: '检查'.tl,
              callback: () => _mcpAction(),
            )
          else if (McpTranslation.enabled) ...[
            _TranslationCallbackSetting(
              title: 'MCP 运行环境'.tl,
              subtitle: McpTranslation.installed
                  ? '已安装官方 MCP SDK。模型负责识别、翻译和布局，本机完成绘制。'.tl
                  : '首次使用需安装 Python 3.10+，再点击安装以下载官方 MCP SDK 到独立环境。'.tl,
              actionTitle: McpTranslation.installed ? '重新安装'.tl : '安装'.tl,
              callback: () => _mcpAction(install: true),
            ),
            _TranslationCallbackSetting(
              title: '检查 MCP 连接'.tl,
              subtitle: McpTranslation.selected == 'custom'
                  ? '请在下方选择支持图片的 OpenAI 兼容服务商。'.tl
                  : '请先在本机安装并登录所选 CLI，确保命令在 PATH 中可用。'.tl,
              actionTitle: '检查'.tl,
              callback: () => _mcpAction(),
            ),
          ],
        ],
        if (!McpTranslation.enabled || McpTranslation.selected == 'custom')
          _TranslationCallbackSetting(
            title: 'LLM 服务商'.tl,
            subtitle: _activeProviderSubtitle(),
            actionTitle: '管理'.tl,
            callback: () => _open(const LlmProvidersPage()),
          ),
        if ((!McpTranslation.enabled || McpTranslation.selected == 'custom') &&
            LlmProviderStore.active?.kind == LlmProviderKind.openai)
          _TranslationCallbackSetting(
            title: '翻译模型'.tl,
            subtitle: LlmProviderStore.active!.model.trim().isEmpty
                ? '未选择模型'.tl
                : LlmProviderStore.active!.model.trim(),
            actionTitle: '选择模型'.tl,
            callback: _pickLlmModel,
          ),
        if (!McpTranslation.enabled && !LlmTranslator.activeIsPublicFree)
          _TranslationCallbackSetting(
            title: '一键启用 Google 翻译（免费免 Key）'.tl,
            subtitle: '自动走当前代理与双端点故障转移，无需 API Key 即可开用'.tl,
            actionTitle: '启用'.tl,
            callback: _enableGoogleTranslateQuickly,
          ),
        if (!McpTranslation.enabled)
          _TranslationCallbackSetting(
            title: '快速配置 Gemini 官方 API'.tl,
            subtitle: '填入 Gemini API Key 即可直接翻译（桌面版 Gemini 客户端无 CLI 接口）'.tl,
            actionTitle: '配置'.tl,
            callback: _setupGeminiApiQuickly,
          ),
        _TranslationCallbackSetting(
          title: '翻译处理窗口'.tl,
          subtitle: TranslationActivityTracker.instance.activeJobCount > 0
              ? '正在翻译（${TranslationActivityTracker.instance.activeJobCount} 进行中）'
              : '查看模型是否正在翻译与实时日志'.tl,
          actionTitle: '打开'.tl,
          callback: () => showTranslationActivityWindow(context),
        ),
        _TranslationCallbackSetting(
          title: '测试翻译'.tl,
          subtitle: McpTranslation.enabled
              ? '用一句样例检测当前委派引擎（${McpTranslation.activeDisplayLabel}）是否可用'
              : '用一句样例检测端点是否可用'.tl,
          actionTitle: '测试'.tl,
          callback: _testTranslation,
        ),
        if (!McpTranslation.enabled)
          _TranslationCallbackSetting(
            title: '翻译提示词'.tl,
            subtitle: LlmPromptStore.isCustom ? '自定义'.tl : '内置'.tl,
            actionTitle: '编辑'.tl,
            callback: () => _open(const TranslationPromptPage()),
          ),
        _TranslationSelectSetting(
          title: '源语言'.tl,
          settingKey: TranslationConfig.sourceKeyName,
          optionTranslation: _sourceLanguageOptions(),
          comicId: widget.comicId,
          comicSource: widget.comicSource,
          onChanged: () {
            setState(() {});
            widget.onChanged?.call('imageTranslationSource');
          },
        ),
        _TranslationSelectSetting(
          title: '目标语言'.tl,
          settingKey: TranslationConfig.targetKeyName,
          optionTranslation: _targetLanguageOptions(),
          comicId: widget.comicId,
          comicSource: widget.comicSource,
          onChanged: () {
            setState(() {});
            widget.onChanged?.call('imageTranslationTarget');
          },
        ),
        _TranslationCallbackSetting(
          title: '自定义语言'.tl,
          subtitle: _customLanguageCount() == 0
              ? '添加列表中没有的源语言或目标语言'.tl
              : '已添加 @count 个'.tlParams({
                  'count': _customLanguageCount().toString(),
                }),
          actionTitle: '管理'.tl,
          callback: () => _open(const TranslationLanguagesPage()),
        ),
        _TranslationSelectSetting(
          title: '翻译后保存译图'.tl,
          settingKey: TranslationConfig.afterSaveActionKey,
          help: '单页翻译完成后是否询问保存译图，或自动保存到图片目录（Pictures/Yomihime）。'.tl,
          optionTranslation: {
            'ask': '询问是否保存'.tl,
            'auto': '自动保存译图'.tl,
            'off': '不提示（手动保存）'.tl,
          },
          onChanged: () {
            setState(() {});
            widget.onChanged?.call(TranslationConfig.afterSaveActionKey);
          },
        ),
        _TranslationSelectSetting(
          title: '性能模式'.tl,
          settingKey: TranslationPerformanceConfig.settingKey,
          optionTranslation: {
            'saver': '省电（低内存）'.tl,
            'balanced': '均衡（推荐）'.tl,
            'fast': '极速（耗电更多）'.tl,
            'custom': '自定义'.tl,
          },
          onChanged: () => _setTranslationPreset(
            '${appdata.translationSettings[TranslationPerformanceConfig.settingKey]}',
          ),
        ),
        if (_console)
          PadActionRow(
            icon: Icons.tune,
            title: '高级设置'.tl,
            trailingIcon:
                _translationAdvanced ? Icons.expand_less : Icons.expand_more,
            onTap: () => setState(() {
              _translationAdvanced = !_translationAdvanced;
            }),
          )
        else
          ListTile(
            leading: const Icon(Icons.tune),
            title: Text('高级设置'.tl),
            trailing: Icon(
              _translationAdvanced ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () => setState(() {
              _translationAdvanced = !_translationAdvanced;
            }),
          ),
        if (_translationAdvanced) ...[
          _TranslationSelectSetting(
            title: '文字消除'.tl,
            settingKey: TranslationConfig.inpaintKeyName,
            help:
                '嵌字前如何消除原文。智能消除会重建背景，气泡上不再有大方块；色块遮盖是旧的纯色方块。'
                    .tl,
            optionTranslation: {
              'smart': '智能消除'.tl,
              'patch': '色块遮盖'.tl,
            },
            comicId: widget.comicId,
            comicSource: widget.comicSource,
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('imageTranslationInpaintMode');
            },
          ),
          _TranslationSliderSetting(
            title: '预翻译每次请求合并页数'.tl,
            settingsIndex: 'imageTranslationPreBatchPages',
            interval: 1,
            min: 1,
            max: App.isDesktop ? 20 : 8,
            onChanged: () =>
                _markTranslationCustom('imageTranslationPreBatchPages'),
          ),
          _TranslationSliderSetting(
            title: 'OCR 并行数（0 = 自动）'.tl,
            settingsIndex: 'imageTranslationOcrWorkers',
            interval: 1,
            min: 0,
            max: App.isDesktop ? 6 : 2,
            onChanged: () =>
                _markTranslationCustom('imageTranslationOcrWorkers'),
          ),
          _TranslationSliderSetting(
            title: '图片下载并发数'.tl,
            settingsIndex: 'imageTranslationImageConcurrency',
            interval: 1,
            min: 1,
            max: App.isDesktop ? 6 : 3,
            onChanged: () =>
                _markTranslationCustom('imageTranslationImageConcurrency'),
          ),
          _TranslationSliderSetting(
            title: '翻译请求并发数'.tl,
            settingsIndex: 'imageTranslationLlmConcurrency',
            interval: 1,
            min: 1,
            max: App.isDesktop ? 4 : 3,
            onChanged: () =>
                _markTranslationCustom('imageTranslationLlmConcurrency'),
          ),
        ],
        if (!McpTranslation.enabled || McpTranslation.useLocalOcr)
          _TranslationCallbackSetting(
            title: '翻译模型'.tl,
            subtitle: () {
              final missing =
                  TranslationModels.missingFor(_effectiveSourceLang());
              if (missing.isEmpty) return '模型已就绪'.tl;
              if (McpTranslation.useLocalOcr) {
                return '必须下载 ${missing.length} 个本机 OCR/嵌字模型才能翻译';
              }
              return '可选下载（Google 翻译将自动下载；第三方视觉 AI 可直接识图）';
            }(),
            actionTitle: '管理'.tl,
            callback: () => _open(
              TranslationModelsPage(sourceLang: _effectiveSourceLang()),
            ),
          ),
        _TranslationCallbackSetting(
          title: '清除翻译结果'.tl,
          subtitle:
              '删除所有已存储的翻译文本与渲染图。每部漫画学习到的语言与术语表会保留。'
                  .tl,
          actionTitle: '清除'.tl,
          destructive: true,
          callback: () => showConfirmDialog(
            context: context,
            title: '清除翻译结果'.tl,
            content:
                '删除所有已存储的翻译文本与渲染图。重新翻译这些页面会再次消耗 API 用量。'
                    .tl,
            btnColor: context.colorScheme.error,
            onConfirm: () async {
              await ImageTranslationService.instance.clearAllTranslationCache();
              PreTranslationTaskManager.instance.clearAllChapterStatus();
              if (!mounted) return;
              context.showMessage(message: '翻译结果已清除'.tl);
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = _translationGroup();
    if (widget.embedded) return group;
    return Material(
      child: SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text('AI 翻译'.tl)),
          group.toSliver(),
        ],
      ),
    );
  }
}

class _GeminiQuickSetupDialog extends StatefulWidget {
  const _GeminiQuickSetupDialog();

  @override
  State<_GeminiQuickSetupDialog> createState() =>
      _GeminiQuickSetupDialogState();
}

class _GeminiQuickSetupDialogState extends State<_GeminiQuickSetupDialog> {
  final _keyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController(text: 'gemini-2.5-flash');

  @override
  void dispose() {
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('快速配置 Gemini 官方 API'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '接口地址已自动设为 OpenAI 兼容端点：https://generativelanguage.googleapis.com/v1beta/openai',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _keyCtrl,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Gemini API Key',
                hintText: 'AIza...',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _modelCtrl,
              decoration: const InputDecoration(
                labelText: '模型名称',
                hintText: 'gemini-2.5-flash',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final key = _keyCtrl.text.trim();
            final model = _modelCtrl.text.trim();
            if (key.isEmpty || model.isEmpty) return;
            Navigator.of(context).pop((key: key, model: model));
          },
          child: const Text('保存并启用'),
        ),
      ],
    );
  }
}

class _LlmModelPickerDialog extends StatefulWidget {
  const _LlmModelPickerDialog({required this.provider});

  final LlmProvider provider;

  @override
  State<_LlmModelPickerDialog> createState() => _LlmModelPickerDialogState();
}

class _LlmModelPickerDialogState extends State<_LlmModelPickerDialog> {
  final _searchCtrl = TextEditingController();
  late final TextEditingController _ctrl;
  late String _selected;
  List<String> _models = const [];
  bool _loading = true;
  String? _fetchError;

  @override
  void initState() {
    super.initState();
    _selected = widget.provider.model.trim();
    _ctrl = TextEditingController(text: _selected);
    unawaited(_fetch());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _fetchError = null;
    });
    try {
      final fetched = await LlmTranslator.fetchModels(
        url: widget.provider.url,
        key: widget.provider.key,
      );
      if (!mounted) return;
      setState(() {
        _models = fetched;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fetchError = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _models
        : _models.where((m) => m.toLowerCase().contains(query)).toList();

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('选择翻译模型（实时获取 /models）')),
          IconButton(
            tooltip: '刷新模型列表',
            onPressed: _loading ? null : _fetch,
            icon: const Icon(Icons.refresh, size: 18),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(
                hintText: '搜索接口返回的准确模型名…',
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            Text(
              _loading
                  ? '正在从 ${LlmTranslator.baseUrlOf(widget.provider.url)}/models 获取…'
                  : (_fetchError != null
                      ? '获取失败：$_fetchError（仍可手动输入准确模型名）'
                      : '已从接口获取 ${_models.length} 个模型（显示精确模型 ID）'),
              style: TextStyle(
                fontSize: 11,
                color: _fetchError != null ? cs.error : cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : filtered.isEmpty
                        ? Center(
                            child: Text(
                              _models.isEmpty ? '接口未返回模型列表' : '无匹配模型',
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final model = filtered[i];
                              final active = _selected == model;
                              return ListTile(
                                dense: true,
                                selected: active,
                                title: Text(
                                  model,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                trailing: active
                                    ? const Icon(Icons.check, size: 18)
                                    : null,
                                onTap: () => setState(() {
                                  _selected = model;
                                  _ctrl.text = model;
                                }),
                              );
                            },
                          ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _ctrl,
              decoration: const InputDecoration(
                labelText: '当前选用 / 手动输入精确模型 ID',
                hintText: '例如：gemini-2.5-flash',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _selected = v.trim()),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final value = _ctrl.text.trim();
            if (value.isEmpty) return;
            Navigator.of(context).pop(value);
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _CliModelEffortPickerDialog extends StatefulWidget {
  const _CliModelEffortPickerDialog({required this.provider});

  final String provider;

  @override
  State<_CliModelEffortPickerDialog> createState() =>
      _CliModelEffortPickerDialogState();
}

class _CliModelEffortPickerDialogState
    extends State<_CliModelEffortPickerDialog> {
  final _searchCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  List<CliModelOption> _options = const [];
  String _selectedModel = '';
  String _selectedEffort = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final (family, effort) = LocalVisionCli.splitFamilyAndEffort(
      McpTranslation.modelFor(widget.provider),
      McpTranslation.effortFor(widget.provider),
    );
    _selectedModel = family;
    _selectedEffort = effort;
    _loadModels();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadModels({bool forceRefresh = false}) async {
    setState(() => _loading = true);
    final found = await LocalVisionCli.discoverModelOptions(
      widget.provider,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    setState(() {
      _options = found;
      _loading = false;
    });
  }

  List<String> _effortsForSelected() {
    if (_selectedModel.isEmpty) {
      return switch (widget.provider) {
        'chatgpt' => LocalVisionCli.chatgptThinkingLevels,
        'gemini' => LocalVisionCli.geminiThinkingLevels,
        'codex' => LocalVisionCli.codexThinkingLevels,
        _ => const [''],
      };
    }
    for (final opt in _options) {
      if (opt.id == _selectedModel) return opt.supportedEfforts;
    }
    return switch (widget.provider) {
      'chatgpt' => LocalVisionCli.chatgptThinkingLevels,
      'gemini' => LocalVisionCli.geminiThinkingLevels,
      'codex' => LocalVisionCli.codexThinkingLevels,
      _ => const [''],
    };
  }

  String _defaultEffortHint() {
    if (_selectedModel.isEmpty) {
      return widget.provider == 'chatgpt' ? '轻度' : '';
    }
    for (final opt in _options) {
      if (opt.id == _selectedModel && opt.defaultEffort.isNotEmpty) {
        return LocalVisionCli.thinkingLevelLabel(opt.defaultEffort);
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final providerName =
        McpTranslation.providers[widget.provider] ?? widget.provider;
    final query = _searchCtrl.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? _options
        : _options
            .where((o) =>
                o.label.toLowerCase().contains(query) ||
                o.id.toLowerCase().contains(query))
            .toList();
    final availableEfforts = _effortsForSelected();
    final supportsEffort = availableEfforts.length > 1;
    final selectedLabel = _selectedModel.isEmpty
        ? ''
        : LocalVisionCli.modelDisplayName(_selectedModel);

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      title: Row(
        children: [
          const Icon(Icons.tune_rounded, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text('$providerName · 模型与思考级别',
                style: const TextStyle(fontSize: 16)),
          ),
          IconButton(
            tooltip: '关闭',
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 400,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: const InputDecoration(
                            hintText: '搜索模型…',
                            isDense: true,
                            prefixIcon: Icon(Icons.search, size: 18),
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新模型列表',
                        onPressed: () => _loadModels(forceRefresh: true),
                        icon: const Icon(Icons.refresh, size: 18),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selectedModel = ''),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (!_loading)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '共 ${_options.length} 个可用模型（精确 ID 见副标题）',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: cs.outlineVariant),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : ListView(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              children: [
                                ListTile(
                                  dense: true,
                                  selected: _selectedModel.isEmpty,
                                  title: Text(
                                    widget.provider == 'chatgpt'
                                        ? 'GPT-6 Luna（免费 / 轻度，默认）'
                                        : '$providerName 默认',
                                  ),
                                  trailing: _selectedModel.isEmpty
                                      ? const Icon(Icons.check, size: 18)
                                      : null,
                                  onTap: () =>
                                      setState(() => _selectedModel = ''),
                                ),
                                for (final opt in filtered)
                                  ListTile(
                                    dense: true,
                                    selected: _selectedModel == opt.id,
                                    title: Text(opt.label),
                                    subtitle: opt.label == opt.id &&
                                            opt.defaultEffort.isEmpty
                                        ? null
                                        : Text(
                                            [
                                              if (opt.label != opt.id) opt.id,
                                              if (opt.defaultEffort.isNotEmpty)
                                                '默认思考: ${LocalVisionCli.thinkingLevelLabel(opt.defaultEffort)}',
                                              if (opt.supportsFastTier) '支持 Fast',
                                            ].join(' · '),
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                    trailing: _selectedModel == opt.id
                                        ? const Icon(Icons.check, size: 18)
                                        : null,
                                    onTap: () => setState(() {
                                      _selectedModel = opt.id;
                                      if (!opt.supportedEfforts
                                          .contains(_selectedEffort)) {
                                        _selectedEffort = '';
                                      }
                                    }),
                                  ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customCtrl,
                          decoration: const InputDecoration(
                            hintText: '或输入自定义模型名',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton(
                        onPressed: () {
                          final clean =
                              LocalVisionCli.sanitizeModelName(_customCtrl.text);
                          if (clean.isEmpty) return;
                          setState(() {
                            final (family, effort) =
                                LocalVisionCli.splitFamilyAndEffort(
                              clean,
                              _selectedEffort,
                            );
                            _selectedModel = family;
                            _selectedEffort = effort;
                            if (!_options.any((o) => o.id == family)) {
                              _options = [
                                CliModelOption(
                                  id: family,
                                  label:
                                      LocalVisionCli.modelDisplayName(family),
                                  supportedEfforts: _effortsForSelected(),
                                ),
                                ..._options,
                              ];
                            }
                            _customCtrl.clear();
                          });
                        },
                        child: const Text('使用'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          '思考级别',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        if (selectedLabel.isNotEmpty)
                          Flexible(
                            child: Text(
                              selectedLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView(
                        children: [
                          for (final level in availableEfforts)
                            ListTile(
                              dense: true,
                              selected: _selectedEffort == level,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              title: Text(
                                level.isEmpty && _defaultEffortHint().isNotEmpty
                                    ? '默认（${_defaultEffortHint()}）'
                                    : LocalVisionCli.thinkingLevelLabel(level),
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: _selectedEffort == level
                                  ? Icon(Icons.check,
                                      size: 18, color: cs.primary)
                                  : null,
                              onTap: () =>
                                  setState(() => _selectedEffort = level),
                            ),
                        ],
                      ),
                    ),
                    if (!supportsEffort)
                      Text(
                        '当前模型使用固定思考策略',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            await McpTranslation.setModel(widget.provider, _selectedModel);
            await McpTranslation.setEffort(widget.provider, _selectedEffort);
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

void _showTranslationUsageGuide(BuildContext context, {String? topic}) {
  Widget section(String title, String body) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: ts.bold.s14),
        const SizedBox(height: 4),
        Text(body, style: ts.s14),
        const SizedBox(height: 16),
      ],
    );
  }

  showDialog(
    context: context,
    builder: (context) => ContentDialog(
      title: topic == 'script' ? '自定义翻译脚本帮助'.tl : 'AI 翻译帮助'.tl,
      content: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: topic == 'script'
              ? [
                  section(
                    '脚本说明'.tl,
                    '自定义翻译脚本使用 JavaScript 编写，用于对接任意翻译 API。脚本会收到待翻译文本数组、源语言与目标语言代码，并返回等长的译文数组。'
                        .tl,
                  ),
                  section(
                    '调试与保存'.tl,
                    '先在编辑器里修改代码，点击「测试脚本」验证返回结果；确认通过后再点击右上角「保存」，并在服务商配置页面保存生效。'
                        .tl,
                  ),
                  section(
                    '提示'.tl,
                    '如果不小心改坏了脚本，可以使用编辑器右上角的恢复按钮重置为内置示例。'
                        .tl,
                  ),
                ]
              : [
                  section(
                    '它能做什么'.tl,
                    '识别漫画页面中的文字，并把译文直接叠加到图片上，保留原画。文字的查找和识别都在本机完成，识别出的文本再交给 AI 模型翻译。'
                        .tl,
                  ),
                  section(
                    '首次配置'.tl,
                    '1. 打开「LLM 服务商」添加一个。选「谷歌翻译」即用它的免费接口，什么都不用填；选「AI 模型」则填写 API 地址、API Key 和模型，任何兼容 OpenAI 的服务都可以。可添加多个并随时切换。\n2. 点「测试翻译」确认能正常返回。\n3. 打开「翻译模型」，下载对应源语言的模型（本机文字识别需要）。'
                        .tl,
                  ),
                  section(
                    '如何使用'.tl,
                    '翻译按漫画单独开启，而非全局开启，因为它会消耗你的 API 额度。打开一部漫画，开启「阅读时翻译页面」，翻页时即会自动翻译。想提前翻译，可在漫画菜单里用「预翻译」。'
                        .tl,
                  ),
                  section(
                    '目标语言'.tl,
                    '列表里没有想要的语言？打开「自定义语言」，点「目标语言」右侧的「+」，填写名称（AI 模型按它翻译，如 ไทย）和代码（谷歌翻译与脚本使用，如 th），之后即可在「目标语言」中选择。删除后已翻译的页面会保留。'
                        .tl,
                  ),
                  section(
                    '小提示'.tl,
                    '翻译结果会被保存，每页只翻译一次。想释放空间可用「清除翻译结果」。不确定源语言时，保持「自动检测」即可。'
                        .tl,
                  ),
                ],
        ),
      ),
      actions: [
        Button.filled(onPressed: context.pop, child: Text('OK'.tl)),
      ],
    ),
  );
}

class _TranslationCallbackSetting extends StatelessWidget {
  const _TranslationCallbackSetting({
    required this.title,
    required this.callback,
    required this.actionTitle,
    this.subtitle,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final VoidCallback callback;
  final String actionTitle;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    if (XboxGamepadService.instance.console.value) {
      return PadActionRow(
        title: title,
        subtitle: subtitle,
        trailingText: actionTitle,
        destructive: destructive,
        onTap: callback,
      );
    }
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: TextButton(onPressed: callback, child: Text(actionTitle)),
      onTap: callback,
    );
  }
}

class _TranslationExpansionTile extends StatelessWidget {
  const _TranslationExpansionTile({
    this.expansionKey,
    required this.title,
    required this.icon,
    required this.children,
    this.initiallyExpanded = false,
  });

  final Key? expansionKey;
  final String title;
  final IconData icon;
  final List<Widget> children;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    if (XboxGamepadService.instance.console.value) {
      final c = Theme.of(context).colorScheme;
      return Column(
        key: expansionKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
            child: Row(
              children: [
                Icon(icon, color: c.primary, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.onSurface,
                        ),
                  ),
                ),
              ],
            ),
          ),
          ...children,
        ],
      );
    }
    return ExpansionTile(
      key: expansionKey,
      initiallyExpanded: initiallyExpanded,
      tilePadding: const EdgeInsets.symmetric(horizontal: 16),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      leading: Icon(icon),
      title: Text(title, style: ts.bold.s18),
      children: children,
    );
  }
}

class _TranslationSelectSetting extends StatefulWidget {
  const _TranslationSelectSetting({
    required this.title,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
  });

  final String title;
  final String settingKey;
  final Map<String, String> optionTranslation;
  final VoidCallback? onChanged;
  final String? help;
  final String? comicId;
  final String? comicSource;

  @override
  State<_TranslationSelectSetting> createState() =>
      _TranslationSelectSettingState();
}

class _TranslationSelectSettingState extends State<_TranslationSelectSetting> {
  dynamic get _value {
    var value = widget.comicId != null
        ? appdata.getTranslationReaderSetting(
            widget.comicId,
            widget.comicSource,
            widget.settingKey,
          )
        : appdata.translationSettings[widget.settingKey];
    if (value is String && value.isNotEmpty) return value;
    return switch (widget.settingKey) {
      TranslationConfig.sourceKeyName => 'auto',
      TranslationConfig.targetKeyName => 'zh',
      TranslationConfig.inpaintKeyName => 'smart',
      TranslationConfig.afterSaveActionKey => 'ask',
      TranslationPerformanceConfig.settingKey => 'balanced',
      _ => value,
    };
  }

  void _apply(String value) {
    setState(() {
      appdata.setTranslationReaderSetting(
        widget.comicId,
        widget.comicSource,
        widget.settingKey,
        value,
      );
    });
    widget.onChanged?.call();
  }

  Widget _title() {
    return Row(
      children: [
        Expanded(child: Text(widget.title)),
        const SizedBox(width: 4),
        if (widget.help != null)
          Button.icon(
            size: 18,
            icon: const Icon(Icons.help_outline),
            onPressed: () {
              showDialog(
                context: context,
                builder: (context) => ContentDialog(
                  title: '帮助'.tl,
                  content: Text(widget.help!)
                      .paddingHorizontal(16)
                      .fixWidth(double.infinity),
                  actions: [
                    Button.filled(
                      onPressed: context.pop,
                      child: Text('确定'.tl),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    var options = widget.optionTranslation;
    var value = _value;
    if (XboxGamepadService.instance.console.value) {
      final current = '$value';
      return PadActionRow(
        title: widget.title,
        subtitle: widget.help,
        trailingText: options[value] ?? '无'.tl,
        onTap: () async {
          final chosen = await showPadChoiceDialog<String>(
            context: context,
            title: widget.title,
            current: current,
            options: [
              for (final e in options.entries)
                (value: e.key, label: e.value, subtitle: null),
            ],
          );
          if (chosen != null && mounted) _apply(chosen);
        },
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 450) {
          return ListTile(
            title: _title(),
            subtitle: Text(options[value] ?? '无'.tl),
            trailing: const Icon(Icons.arrow_drop_down),
            onTap: () {
              var renderBox = context.findRenderObject() as RenderBox;
              var offset = renderBox.localToGlobal(Offset.zero);
              var rect = offset & renderBox.size;
              showMenu<String>(
                elevation: 3,
                color: context.brightness == Brightness.light
                    ? const Color(0xFFF6F6F6)
                    : const Color(0xFF1E1E1E),
                context: context,
                position: RelativeRect.fromRect(
                  rect,
                  Offset.zero & MediaQuery.of(context).size,
                ),
                items: options.keys
                    .map(
                      (key) => PopupMenuItem(
                        value: key,
                        height: App.isMobile ? 46 : 40,
                        child: Text(options[key]!),
                      ),
                    )
                    .toList(),
              ).then((value) {
                if (value != null && mounted) _apply(value);
              });
            },
          );
        }
        return ListTile(
          title: _title(),
          trailing: components.Select(
            current: options[value],
            values: options.values.toList(),
            minWidth: 64,
            onTap: (index) => _apply(options.keys.elementAt(index)),
          ),
        );
      },
    );
  }
}

class _TranslationSliderSetting extends StatefulWidget {
  const _TranslationSliderSetting({
    required this.title,
    required this.settingsIndex,
    required this.interval,
    required this.min,
    required this.max,
    this.onChanged,
  });

  final String title;
  final String settingsIndex;
  final double interval;
  final double min;
  final double max;
  final VoidCallback? onChanged;

  @override
  State<_TranslationSliderSetting> createState() =>
      _TranslationSliderSettingState();
}

class _TranslationSliderSettingState extends State<_TranslationSliderSetting> {
  bool _needsSave = false;

  void _save() {
    if (!_needsSave) return;
    _needsSave = false;
    appdata.saveData();
  }

  @override
  void dispose() {
    _save();
    super.dispose();
  }

  double _fallback() {
    var values = TranslationPerformanceConfig.effective;
    return switch (widget.settingsIndex) {
      'imageTranslationPreBatchPages' => values.batchPages.toDouble(),
      'imageTranslationOcrWorkers' => values.ocrWorkers.toDouble(),
      'imageTranslationImageConcurrency' => values.imageConcurrency.toDouble(),
      'imageTranslationLlmConcurrency' => values.llmConcurrency.toDouble(),
      _ => widget.min,
    };
  }

  @override
  Widget build(BuildContext context) {
    var raw = appdata.translationSettings[widget.settingsIndex];
    var value = (raw is num ? raw.toDouble() : _fallback())
        .clamp(widget.min, widget.max)
        .toDouble();
    if (XboxGamepadService.instance.console.value) {
      final span = widget.max - widget.min;
      final progress = span <= 0 ? 0.0 : (value - widget.min) / span;
      void update(double next) {
        final steps = ((next - widget.min) / widget.interval).round();
        final snapped = double.parse(
          (widget.min + steps * widget.interval)
              .clamp(widget.min, widget.max)
              .toStringAsFixed(4),
        );
        final num stored =
            snapped == snapped.roundToDouble() ? snapped.toInt() : snapped;
        setState(() {
          _needsSave = true;
          appdata.translationSettings[widget.settingsIndex] = stored;
        });
        _save();
        widget.onChanged?.call();
      }

      return PadStepperRow(
        title: widget.title,
        valueLabel: value.toInt().toString(),
        progress: progress,
        onDecrement: value <= widget.min + 1e-6
            ? null
            : () => update(value - widget.interval),
        onIncrement: value >= widget.max - 1e-6
            ? null
            : () => update(value + widget.interval),
      );
    }
    return ListTile(
      title: Text(widget.title),
      trailing: Text(value.toInt().toString(), style: ts.s12),
      subtitle: Slider(
        value: value,
        onChanged: (value) {
          final steps = ((value - widget.min) / widget.interval).round();
          final snapped = double.parse(
            (widget.min + steps * widget.interval)
                .clamp(widget.min, widget.max)
                .toStringAsFixed(4),
          );
          final num stored =
              snapped == snapped.roundToDouble() ? snapped.toInt() : snapped;
          setState(() {
            _needsSave = true;
            appdata.translationSettings[widget.settingsIndex] = stored;
          });
          widget.onChanged?.call();
        },
        onChangeEnd: (_) => _save(),
        divisions: ((widget.max - widget.min) / widget.interval).toInt(),
        min: widget.min,
        max: widget.max,
      ),
    );
  }
}
