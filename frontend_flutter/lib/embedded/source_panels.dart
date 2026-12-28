part of 'bookshelf.dart';

/// Formats any skipped non-HTTP source entries from an install/import/reload
/// result map into a human-readable notice, or `null` when none exist.
String? formatSkippedSourcesNotice(Object? result) {
  if (result is! Map) return null;
  final rawSkipped = result['skipped'];
  if (rawSkipped is! List || rawSkipped.isEmpty) return null;
  final entries = <String>[];
  for (final item in rawSkipped) {
    if (item is Map) {
      final className =
          (item['className'] ?? item['class'] ?? '').toString().trim();
      final reason = (item['reason'] ?? '').toString().trim();
      final label = className.isEmpty ? '未知图源类' : className;
      entries.add(reason.isEmpty ? label : '$label（$reason）');
    } else if (item != null) {
      final text = item.toString().trim();
      if (text.isNotEmpty) entries.add(text);
    }
  }
  if (entries.isEmpty) return null;
  return '已跳过 ${entries.length} 个不支持的图源：${entries.join('；')}';
}

/// Combines a base install/import/reload status message with any skipped
/// non-HTTP source details carried in [result].
String formatInstallResultNotice(String baseMessage, Object? result) {
  final skippedNotice = formatSkippedSourcesNotice(result);
  if (skippedNotice == null) return baseMessage;
  return '$baseMessage\n$skippedNotice';
}

int _parseSafePrefInt(dynamic raw, int fallback) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite) return raw.round();
  if (raw is String) {
    final trimmed = raw.trim();
    final asInt = int.tryParse(trimmed);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(trimmed);
    if (asDouble != null && asDouble.isFinite) return asDouble.round();
  }
  return fallback;
}

int _clampAndSnapPrefInt(int raw, int min, int max, int step) {
  final safeMax = max < min ? min : max;
  final safeStep = step <= 0 ? 1 : step;
  final clamped = raw < min ? min : (raw > safeMax ? safeMax : raw);
  if (safeStep <= 1 || safeMax == min) return clamped;
  final offset = clamped - min;
  final snapped = min + (((offset + (safeStep ~/ 2)) ~/ safeStep) * safeStep);
  return snapped < min ? min : (snapped > safeMax ? safeMax : snapped);
}

extension _SourceControls on _Shelf {
  static List<String> _entryLanguages(JsonMap entry) {
    final raw = (entry['lang'] ?? '').toString();
    if (raw.trim().isEmpty) return const [];
    return raw
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
  }

  static bool _isNsfwEntry(JsonMap entry) {
    final nsfw = entry['nsfw'];
    final isNsfw = entry['isNsfw'];
    return nsfw == true || nsfw == 1 || isNsfw == true || isNsfw == 1;
  }

  static String _entryIconUrl(JsonMap entry) {
    final raw = (entry['iconUrl'] ?? entry['icon'] ?? '').toString().trim();
    final uri = Uri.tryParse(raw);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return raw;
    }
    return '';
  }

  static const _supportedButtonActions = <String>{};

  static bool _isButtonPreference(JsonMap item) {
    final type = (item['type'] ?? '').toString().toLowerCase();
    return type == 'button' || item['clickable'] == false;
  }

  static bool _hasSupportedButtonAction(JsonMap item) {
    if (item['clickable'] != true) return false;
    final action = (item['action'] ?? '').toString().trim();
    return action.isNotEmpty && _supportedButtonActions.contains(action);
  }

  static bool _isReadOnlyPreference(JsonMap item) {
    if (_isButtonPreference(item)) {
      return !_hasSupportedButtonAction(item);
    }
    if (item['unsupported'] == true ||
        item['readOnly'] == true ||
        item['readonly'] == true) {
      return true;
    }
    final type = (item['type'] ?? '').toString().toLowerCase();
    return type == 'info' || type == 'readonly' || type == 'readonlyinfo';
  }

  static bool _isUnsupportedFilter(JsonMap item) {
    if (item['unsupported'] == true) return true;
    final type = (item['type'] ?? '').toString().toLowerCase();
    return type == 'unsupported';
  }

  static bool _isGroupFilter(JsonMap item) {
    final type = (item['type'] ?? '').toString().toLowerCase();
    if (type != 'group') return false;
    return item['children'] is List ||
        item['items'] is List ||
        item['filters'] is List;
  }

  static List<JsonMap> _groupChildren(JsonMap item) {
    final raw = item['children'] ?? item['items'] ?? item['filters'];
    if (raw is! List) return const [];
    return raw.whereType<JsonMap>().toList();
  }

  static String _maskCookieValue(String value) {
    if (value.isEmpty) return '(空)';
    if (value.length <= 6) return '••••';
    return '${value.substring(0, 2)}••••${value.substring(value.length - 2)}';
  }

  static String? _formatCookieExpiry(dynamic rawExpires) {
    final ms = rawExpires is num ? rawExpires.toInt() : null;
    if (ms == null || ms <= 0) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Widget _entryAvatar(JsonMap entry) {
    Widget fallback() => Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: Colors.grey.withValues(alpha: 0.16),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.extension_outlined, size: 18),
        );
    final iconPath = (entry['iconPath'] ?? '').toString().trim();
    if (iconPath.isNotEmpty) {
      final iconFile = File(iconPath);
      if (iconFile.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.file(
            iconFile,
            width: 32,
            height: 32,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => fallback(),
          ),
        );
      }
    }
    final url = _entryIconUrl(entry);
    if (url.isEmpty) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        url,
        width: 32,
        height: 32,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback(),
      ),
    );
  }

  Future<void> repositories() => panel('图源仓库', _repositoryContent());

  _Content _repositoryContent() {
    String term = '';
    String? selected;
    var items = <JsonMap>[];
    String langFilter = '全部';
    String statusFilter = '全部';
    int limit = 40;
    return (s) {
      final langSet = <String>{};
      for (final entry in items) {
        if (!lib.showNsfw && _isNsfwEntry(entry)) continue;
        langSet.addAll(_entryLanguages(entry));
      }
      final languages = ['全部', ...(langSet.toList()..sort())];
      if (!languages.contains(langFilter)) langFilter = '全部';

      final lowerTerm = term.trim().toLowerCase();
      final filtered = items.where((e) {
        if (!lib.showNsfw && _isNsfwEntry(e)) return false;
        if (langFilter != '全部' && !_entryLanguages(e).contains(langFilter)) {
          return false;
        }
        final isInstalled = lib.package(e) != null;
        final hasUpgrade = lib.upgrade(e);
        final statusMatch = switch (statusFilter) {
          '已安装' => isInstalled,
          '有更新' => hasUpgrade,
          '未安装' => !isInstalled,
          _ => true,
        };
        if (!statusMatch) return false;
        if (lowerTerm.isEmpty) return true;
        return '${e["name"] ?? ""} ${e["lang"] ?? ""} ${e["pkg"] ?? ""}'
            .toLowerCase()
            .contains(lowerTerm);
      }).toList();

      Future<String?> open(String url) async {
        final list = await lib.catalog(url);
        selected = url;
        items = list;
        langFilter = '全部';
        statusFilter = '全部';
        term = '';
        limit = 40;
        return '共 ${list.length} 个插件，${list.where(lib.upgrade).length} 个可更新';
      }

      final errorScheme = Theme.of(context).colorScheme;
      return [
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: lib.showNsfw,
          title: const Text('显示 NSFW 图源'),
          onChanged: (v) {
            lib.setShowNsfw(v);
            limit = 40;
            s.update();
          },
        ),
        ListTile(
            leading: const Icon(Icons.add),
            title: const Text('添加仓库'),
            onTap: () => s.work(() async {
                  final url = await prompt('仓库索引地址',
                      help: 'HTTPS 目录、index.min.json 或 repo.json');
                  if (url == null || url.isEmpty) return null;
                  return open(lib.addRepo(url));
                })),
        ListTile(
            leading: const Icon(Icons.manage_search_outlined),
            title: const Text('仅检查更新'),
            subtitle: const Text('检查全部已添加仓库中的可用更新，不自动下载或安装'),
            onTap: () => s.work(() async {
                  final result = await lib.checkAllRepoUpdates();
                  if (result.errors.isEmpty) {
                    return result.available == 0
                        ? '已检查 ${result.checked} 个仓库，暂无可用更新'
                        : '已检查 ${result.checked} 个仓库，发现 ${result.available} 个可更新插件';
                  }
                  return '已检查 ${result.checked} 个仓库，发现 ${result.available} 个可更新，失败 ${result.errors.length} 个：${result.errors.first}';
                })),
        ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: const Text('检查并更新全部'),
            subtitle: const Text('下载并安装全部可更新插件'),
            onTap: () => s.work(() async {
                  final result = await lib.updateAllRepos();
                  if (result.errors.isEmpty) {
                    return '已检查 ${result.checked} 个，更新 ${result.updated} 个';
                  }
                  return '已检查 ${result.checked} 个，更新 ${result.updated} 个，失败 ${result.errors.length} 个：${result.errors.first}';
                })),
        for (final r in lib.repos) ...[
          () {
            final repoUrl = r['url'] as String;
            final pinnedCount = lib.repoPinnedSigners(repoUrl).length;
            final baseSubtitle = r['automatic'] == 1 ? '允许自动更新' : '手动更新';
            return ListTile(
                selected: selected == repoUrl,
                title: Text(repoUrl,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(pinnedCount > 0
                    ? '$baseSubtitle · 已固定 $pinnedCount 个签名'
                    : baseSubtitle),
                onTap: () => s.work(() => open(repoUrl)),
                trailing: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: '可信签名指纹',
                          icon: Icon(
                            Icons.verified_user_outlined,
                            color: pinnedCount > 0 ? errorScheme.primary : null,
                          ),
                          onPressed: () async {
                            final changed =
                                await _showRepoSignerPinDialog(repoUrl);
                            if (changed && s.mounted) s.update();
                          }),
                      Switch(
                          value: r['automatic'] == 1,
                          onChanged: (v) => s.work(() async {
                                lib.autoUpdate(repoUrl, v);
                                return null;
                              })),
                      IconButton(
                          tooltip: '移除仓库',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () {
                            if (selected == repoUrl) {
                              items = [];
                              selected = null;
                              langFilter = '全部';
                            }
                            lib.removeRepo(repoUrl);
                          })
                    ]));
          }(),
        ],
        if (selected != null) ...[
          const Divider(),
          TextFormField(
              key: ValueKey(('repo-search', selected)),
              initialValue: term,
              decoration: const InputDecoration(labelText: '搜索名称、语言或包名'),
              onChanged: (v) {
                term = v;
                limit = 40;
                s.update();
              }),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
              key: ValueKey(('repo-lang', selected, langFilter)),
              isExpanded: true,
              initialValue: langFilter,
              decoration:
                  const InputDecoration(labelText: '语言筛选', isDense: true),
              items: [
                for (final lang in languages)
                  DropdownMenuItem(
                      value: lang,
                      child: Text(lang, overflow: TextOverflow.ellipsis))
              ],
              onChanged: (v) {
                if (v == null) return;
                langFilter = v;
                limit = 40;
                s.update();
              }),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final status in const ['全部', '已安装', '有更新', '未安装'])
              ChoiceChip(
                  label: Text(status),
                  selected: statusFilter == status,
                  onSelected: (_) {
                    statusFilter = status;
                    limit = 40;
                    s.update();
                  })
          ]),
          const SizedBox(height: 4),
          if (filtered.any(lib.upgrade))
            TextButton.icon(
                icon: const Icon(Icons.system_update_alt),
                label: Text('全部更新 (${filtered.where(lib.upgrade).length})'),
                onPressed: () => s.work(() async {
                      final updates = filtered.where(lib.upgrade).toList();
                      final skipped = <JsonMap>[];
                      var count = 0;
                      final failures = <String>[];
                      for (final e in updates) {
                        if (!mounted ||
                            !s.mounted ||
                            (prefs.appLockEnabled && !prefs.appUnlocked)) {
                          break;
                        }
                        try {
                          final report = await lib.installEntry(e);
                          skipped.addAll(report["skipped"] as List<JsonMap>);
                          count++;
                        } catch (error) {
                          failures.add('${e["name"]}：$error');
                        }
                      }
                      return formatInstallResultNotice(
                          '已更新 $count 个插件，失败 ${failures.length} 个 ${failures.firstOrNull ?? ""}',
                          {'skipped': skipped});
                    })),
          Text('匹配 ${filtered.length} / ${items.length} 个插件',
              style: Theme.of(context).textTheme.bodySmall),
          if (filtered.isEmpty)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('当前筛选条件下没有匹配的插件')),
          for (final e in filtered.take(limit))
            ListTile(
                leading: _entryAvatar(e),
                title: Row(children: [
                  Flexible(
                      child: Text(e['name'].toString(),
                          overflow: TextOverflow.ellipsis)),
                  if (_isNsfwEntry(e)) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: errorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text('NSFW',
                          style: TextStyle(
                            color: errorScheme.onErrorContainer,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          )),
                    ),
                  ],
                ]),
                subtitle: Text('${e["lang"] ?? ""} · ${e["version"] ?? ""}'),
                trailing: OutlinedButton(
                    onPressed: lib.package(e) != null && !lib.upgrade(e)
                        ? null
                        : () => s.work(() async {
                              final report = await lib.installEntry(e);
                              return formatInstallResultNotice(
                                  '已安装 ${e["name"]}', report);
                            }),
                    child: Text(lib.upgrade(e)
                        ? '更新'
                        : lib.package(e) == null
                            ? '安装'
                            : '已安装'))),
          if (filtered.length > limit)
            TextButton(
                onPressed: () {
                  limit += 40;
                  s.update();
                },
                child: const Text('显示更多'))
        ]
      ];
    };
  }

  static String? _formatPreferenceSummary(
    JsonMap item,
    dynamic value,
    List<String> labels,
    List<dynamic> values, {
    bool sensitive = false,
    required bool hideEcho,
  }) {
    var raw = (item['summary'] ?? '').toString().trim();
    if (raw.isEmpty) return null;
    if (hideEcho &&
        (item['type'] == 'choice' || item['type'] == 'text')) {
      // Static summaries may still echo the saved value while editing a draft.
      final echoes = <String>{'%s'};
      for (final current in [value, item['value']]) {
        if (current == null) continue;
        if (item['type'] == 'choice') {
          final index = values.indexOf(current);
          if (index < 0 || index >= labels.length) continue;
          echoes.add(labels[index].trim());
        } else {
          echoes.add(current.toString().trim());
        }
      }
      echoes.remove('');
      final filtered = const LineSplitter()
          .convert(raw)
          .where((line) => !echoes.contains(line.trim()))
          .join('\n')
          .trim();
      if (filtered.isEmpty) return null;
      raw = filtered;
    }
    if (!raw.contains('%s') && !raw.contains('%%')) return raw;
    String display = '';
    switch (item['type']) {
      case 'choice':
        final idx = values.indexOf(value);
        display = (idx >= 0 && idx < labels.length)
            ? labels[idx]
            : (value?.toString() ?? '');
      case 'text':
        final rawVal = value?.toString() ?? '';
        display = sensitive && rawVal.isNotEmpty ? '••••' : rawVal;
      case 'multi':
        final selected = value is List ? value : const <dynamic>[];
        final names = <String>[];
        for (var i = 0; i < labels.length && i < values.length; i++) {
          if (selected.contains(values[i])) names.add(labels[i]);
        }
        display = names.join(', ');
      default:
        display = value?.toString() ?? '';
    }
    const sentinel = '\u0000PCT\u0000';
    final formatted = raw
        .replaceAll('%%', sentinel)
        .replaceAll('%s', display)
        .replaceAll(sentinel, '%')
        .trim();
    return formatted.isEmpty ? null : formatted;
  }

  Widget _preferenceSummaryText(String summary) => Padding(
        padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
        child: Text(
          summary,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.35,
              ),
        ),
      );

  Widget _statusTag(String label) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: cs.onSurfaceVariant,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _unsupportedFilterRow(JsonMap item) {
    final cs = Theme.of(context).colorScheme;
    final name = (item['name'] ?? '').toString().trim();
    final filterClass =
        (item['filterClass'] ?? item['class'] ?? '').toString().trim();
    final summary = (item['summary'] ?? '').toString().trim();
    final details = <String>[
      if (filterClass.isNotEmpty) filterClass,
      if (summary.isNotEmpty) summary,
    ];
    return IgnorePointer(
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.block_outlined, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        name.isEmpty ? '未命名筛选项' : name,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                      _statusTag('暂不支持此筛选类型'),
                    ],
                  ),
                  if (details.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        details.join('\n'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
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
    );
  }

  Future<bool> _showRepoSignerPinDialog(String repo) async {
    final initialPins = lib.repoPinnedSigners(repo);
    final pkgRows = lib.rows(
      'SELECT pkg FROM packages WHERE repo=? ORDER BY pkg',
      [repo],
    );
    final seen = <String>{};
    final suggestions = <({String label, String fingerprint})>[];
    for (final row in pkgRows) {
      final pkg = (row['pkg'] ?? '').toString().trim();
      if (pkg.isEmpty) continue;
      for (final fp in lib.packagePinnedSigners(repo, pkg)) {
        if (fp.isEmpty || !seen.add(fp)) continue;
        suggestions.add((label: pkg, fingerprint: fp));
      }
    }
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _RepoSignerPinDialog(
        repo: repo,
        initialPins: initialPins,
        installedSuggestions: suggestions,
        onSave: (pins) => lib.pinRepoSigners(repo, pins),
      ),
    );
    return changed == true;
  }

  Widget optionControl(
      JsonMap item, dynamic value, void Function(dynamic) change,
      {bool hideEcho = false}) {
    final String name = (item['name'] ?? item['title'] ?? '').toString();
    final labels = (item['labels'] as List? ?? []).map((e) => '$e').toList();
    final values =
        item['values'] as List? ?? List.generate(labels.length, (i) => i);
    final sensitive = item['type'] == 'text' &&
        RegExp('密码|密碼|令牌|cookie|token|password|secret',
                caseSensitive: false)
            .hasMatch(name);
    final String? summary = _formatPreferenceSummary(
      item,
      value,
      labels,
      values,
      sensitive: sensitive,
      hideEcho: hideEcho,
    );

    if (_isReadOnlyPreference(item)) {
      final valueText = value?.toString().trim() ?? '';
      final isButton = _isButtonPreference(item);
      final isUnsupported = item['unsupported'] == true || isButton;
      final prefClass =
          (item['preferenceClass'] ?? item['class'] ?? '').toString().trim();
      final reason = (item['reason'] ?? '').toString().trim();
      final details = <String>[
        if (isButton)
          reason.isNotEmpty ? reason : '暂不支持此按钮操作'
        else if (isUnsupported) ...[
          prefClass.isNotEmpty
              ? '暂不支持此设置项类型（$prefClass）'
              : '暂不支持此设置项类型',
          if (reason.isNotEmpty &&
              (prefClass.isEmpty || !reason.contains(prefClass)))
            reason,
        ],
        if (summary != null) summary,
        if (valueText.isNotEmpty && valueText != summary) valueText,
      ];
      if (isUnsupported) {
        final cs = Theme.of(context).colorScheme;
        return IgnorePointer(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.block_outlined, color: cs.onSurfaceVariant),
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  name.isEmpty ? '未命名设置项' : name,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                _statusTag('只读 / 暂不支持'),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                details.join('\n'),
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ),
          ),
        );
      }
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.info_outline),
        title: Text(name.isEmpty ? '信息' : name),
        subtitle: details.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  details.join('\n'),
                  style: const TextStyle(height: 1.35),
                ),
              ),
      );
    }

    switch (item['type']) {
      case 'text':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: ValueKey(item['key']),
              initialValue: value?.toString() ?? '',
              obscureText: sensitive,
              decoration: InputDecoration(
                labelText: name,
                border: const OutlineInputBorder(),
              ),
              onChanged: change,
            ),
            if (summary != null) _preferenceSummaryText(summary),
          ],
        );
      case 'bool':
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(name),
          subtitle: summary == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(summary, style: const TextStyle(height: 1.35)),
                ),
          value: value == true,
          onChanged: change,
        );
      case 'number':
        final min = _parseSafePrefInt(item['min'], 0);
        final rawMax = _parseSafePrefInt(item['max'], 100);
        final max = rawMax < min ? min : rawMax;
        final rawStep = _parseSafePrefInt(item['step'], 1);
        final step = rawStep <= 0 ? 1 : rawStep;
        final defaultVal = _clampAndSnapPrefInt(
            _parseSafePrefInt(item['default'], min), min, max, step);
        final current = _clampAndSnapPrefInt(
            _parseSafePrefInt(value, defaultVal), min, max, step);
        final range = max - min;
        final canSlide = range > 0;
        final exactDivisions =
            canSlide && range % step == 0 ? range ~/ step : null;
        final int? divisions = exactDivisions != null && exactDivisions <= 500
            ? exactDivisions
            : (canSlide && step == 1 && range <= 500 ? range : null);
        final cs = Theme.of(context).colorScheme;
        final nextDown = _clampAndSnapPrefInt(current - step, min, max, step);
        final nextUp = _clampAndSnapPrefInt(current + step, min, max, step);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$current',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              ],
            ),
            if (summary != null) _preferenceSummaryText(summary),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  tooltip: '减少',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: canSlide && current > min
                      ? () => change(nextDown == current ? min : nextDown)
                      : null,
                ),
                Expanded(
                  child: canSlide
                      ? Slider(
                          key: ValueKey(('num-slider', item['key'])),
                          min: min.toDouble(),
                          max: max.toDouble(),
                          divisions: divisions,
                          value: current.toDouble(),
                          label: '$current',
                          onChanged: (v) {
                            final snapped =
                                _clampAndSnapPrefInt(v.round(), min, max, step);
                            change(snapped);
                          },
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            '固定值：$min',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ),
                ),
                IconButton(
                  tooltip: '增加',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: canSlide && current < max
                      ? () => change(nextUp == current ? max : nextUp)
                      : null,
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '$min',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
                if (step > 1)
                  Text(
                    '步长 $step',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                Text(
                  '$max',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ],
        );
      case 'button':
        final action = (item['action'] ?? '').toString().trim();
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(name),
          subtitle: summary == null ? null : Text(summary),
          trailing: OutlinedButton(
            onPressed: _hasSupportedButtonAction(item)
                ? () => change(action)
                : null,
            child: const Text('执行'),
          ),
        );
      case 'choice':
        final n = values.indexOf(value);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<int>(
              key: ValueKey((item['key'], value)),
              isExpanded: true,
              initialValue: n >= 0 && n < labels.length ? n : null,
              decoration: InputDecoration(
                labelText: name,
                border: const OutlineInputBorder(),
              ),
              items: [
                for (var i = 0; i < labels.length && i < values.length; i++)
                  DropdownMenuItem(
                      value: i,
                      child: Text(labels[i], overflow: TextOverflow.ellipsis))
              ],
              onChanged: (i) {
                if (i != null) change(values[i]);
              },
            ),
            if (summary != null) _preferenceSummaryText(summary),
          ],
        );
      case 'multi':
        final current = value is List ? List.of(value) : const <dynamic>[];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _heading(name),
          if (summary != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(summary,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(height: 1.35))),
          for (var i = 0; i < labels.length && i < values.length; i++)
            CheckboxListTile(
                title: Text(labels[i]),
                value: current.contains(values[i]),
                onChanged: (v) {
                  final next = List.of(current);
                  v == true ? next.add(values[i]) : next.remove(values[i]);
                  change(next);
                })
        ]);
      case 'unsupported':
        return _unsupportedFilterRow(item);
      default:
        if (name.isEmpty && summary == null) return const Divider();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (name.isNotEmpty) _heading(name),
          if (summary != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(summary,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(height: 1.35))),
        ]);
    }
  }

  List<Widget> _buildFilterWidgets(
    List<JsonMap> items,
    JsonMap draft,
    _PanelState s,
  ) {
    Widget buildSingle(JsonMap item) {
      if (_isUnsupportedFilter(item)) {
        return _unsupportedFilterRow(item);
      }
      if (_isGroupFilter(item)) {
        final children = _groupChildren(item);
        final changedCount =
            children.where((c) => draft.containsKey(c['key'])).length;
        final subtitleText = changedCount > 0
            ? '共 ${children.length} 项 · 已修改 $changedCount'
            : '共 ${children.length} 项';
        return ExpansionTile(
          key: ValueKey(('filter-group', item['key'] ?? item['name'])),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(left: 12, bottom: 8),
          initiallyExpanded: false,
          title: Text((item['name'] ?? '').toString(),
              style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitleText),
          children: _buildFilterWidgets(children, draft, s),
        );
      }
      return optionControl(item, draft[item['key']] ?? item['value'], (v) {
        draft[item['key']] = v;
        s.update();
      });
    }

    final widgets = <Widget>[];
    var i = 0;
    while (i < items.length) {
      final item = items[i];
      final key = (item['key'] ?? '').toString();
      if (item['type'] == 'heading' && key.isNotEmpty) {
        final prefix = '$key.';
        final groupedChildren = <JsonMap>[];
        var j = i + 1;
        while (j < items.length &&
            (items[j]['key'] ?? '').toString().startsWith(prefix)) {
          groupedChildren.add(items[j]);
          j++;
        }
        if (groupedChildren.isNotEmpty) {
          final changedCount =
              groupedChildren.where((c) => draft.containsKey(c['key'])).length;
          final subtitleText = changedCount > 0
              ? '共 ${groupedChildren.length} 项 · 已修改 $changedCount'
              : '共 ${groupedChildren.length} 项';
          widgets.add(ExpansionTile(
            key: ValueKey(('filter-group', key)),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(left: 12, bottom: 8),
            initiallyExpanded: false,
            title: Text((item['name'] ?? '').toString(),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(subtitleText),
            children: _buildFilterWidgets(groupedChildren, draft, s),
          ));
          i = j;
          continue;
        }
      }
      widgets.add(Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: buildSingle(item),
      ));
      i++;
    }
    return widgets;
  }

  Future<bool> filters() async {
    final id = source!;
    final fields = <JsonMap>[];
    await run(() async {
      fields.addAll(await lib.options(id));
    });
    if (!mounted || id != source) return false;
    final draft = JsonMap.from(criteria);
    bool apply = false;
    await panel(
        '图源筛选',
        (s) => [
              Row(children: [
                TextButton(
                    onPressed: () {
                      criteria = {};

                      apply = true;
                      s.close();
                    },
                    child: const Text('重置')),
                const Spacer(),
                FilledButton(
                    onPressed: () {
                      criteria = draft;

                      apply = true;
                      s.close();
                    },
                    child: const Text('应用筛选'))
              ]),
              if (fields.isEmpty) const Text('没有可用的筛选项'),
              ..._buildFilterWidgets(fields, draft, s),
            ]);
    return apply && mounted && id == source;
  }

  Future<void> preferences() async {
    final id = source!;
    var fields = <JsonMap>[];
    await run(() async {
      fields = await lib.options(id, settings: true);
    });
    if (!mounted || id != source) return;
    final draft = <String, dynamic>{};
    await panel(
        '图源设置',
        (s) => [
              if (fields.isEmpty) const Text('此图源没有可配置项'),
              for (final item in fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _isReadOnlyPreference(item)
                      ? optionControl(item, item['value'], (_) {})
                      : AbsorbPointer(
                          absorbing: item['enabled'] != true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              optionControl(
                                  item, draft[item['key']] ?? item['value'],
                                  (v) {
                                draft[item['key']] = v;
                                s.update();
                              }, hideEcho: true),
                              if (draft.containsKey(item['key']))
                                Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                        onPressed: () => s.work(() async {
                                              final report =
                                                  await lib.savePreference(id,
                                                      item, draft[item['key']]);
                                              criteria = {};
                                              draft.remove(item['key']);
                                              fields = await lib.options(id,
                                                  settings: true);
                                              return formatInstallResultNotice(
                                                  '已保存并重新加载图源', report);
                                            }),
                                        child: const Text('保存此项')))
                            ],
                          ),
                        ),
                )
            ]);
  }

  Future<void> openWebViewVerify(String url, {String? sourceId}) async {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      throw const FormatException('仅支持有效的 HTTP 或 HTTPS 地址');
    }
    if (!await isWindowsWebViewAvailable()) {
      throw UnsupportedError('未检测到 Microsoft Edge WebView2 运行时，无法打开验证窗口');
    }

    final String? activeSourceId =
        (sourceId != null && sourceId.trim().isNotEmpty)
            ? sourceId.trim()
            : null;
    JsonMap? siteInfo;
    if (activeSourceId != null) {
      try {
        siteInfo = await lib.site(activeSourceId);
      } catch (_) {
        // Allow opening arbitrary verification URLs even if site lookup fails.
      }
    }

    final folder = Directory(
      activeSourceId != null
          ? p.join(
              lib.home.path,
              'webview',
              '$activeSourceId-${lib.option("profile.$activeSourceId", "0")}',
            )
          : p.join(lib.home.path, 'webview', 'verify-shared'),
    );
    await folder.create(recursive: true);

    final uaCfg = lib.host.userAgentProvider?.call();
    final cleanUa = (uaCfg?.ua ?? '').replaceAll(RegExp(r'[\r\n]'), '').trim();
    final infoUa = (siteInfo?['ua'] as String?) ?? '';
    final effectiveUa = (uaCfg != null && uaCfg.force && cleanUa.isNotEmpty)
        ? cleanUa
        : infoUa.isNotEmpty
            ? infoUa
            : cleanUa.isNotEmpty
                ? cleanUa
                : null;
    final proxy = sanitizeWebViewProxy(lib.host.proxyProvider?.call());

    final siteUrlRaw = (siteInfo?['url'] as String?)?.trim() ?? '';
    final parsedSiteUri = Uri.tryParse(siteUrlRaw);
    final Uri? siteUri = (parsedSiteUri != null &&
            (parsedSiteUri.scheme == 'http' ||
                parsedSiteUri.scheme == 'https') &&
            parsedSiteUri.host.isNotEmpty)
        ? parsedSiteUri
        : null;
    final String? allowedHost = siteUri?.host;

    String currentUrl = parsed.toString();
    String currentTitle = parsed.host;
    String statusText = activeSourceId != null
        ? '请在弹出的 WebView2 窗口中完成验证，完成后点击“保存并关闭”或直接关闭窗口。'
        : '请在弹出的 WebView2 窗口中完成操作。';
    var cookies = <JsonMap>[];
    bool saved = false;
    int savedCount = 0;
    String lastSavedSignature = '';
    bool savingAndClosing = false;
    bool dialogOpen = true;
    bool polling = false;
    void Function()? refreshDialog;
    BuildContext? dialogContext;

    String cookieSignature(List<JsonMap> list) {
      final pairs = list
          .map((c) =>
              '${c['name']}=${c['value']}@${c['domain'] ?? ''}${c['path'] ?? '/'}')
          .toList()
        ..sort();
      return pairs.join(';');
    }

    final window = await WindowsWebViewWindow.open(
      url: parsed.toString(),
      userDataFolder: folder.path,
      title: '${parsed.host} · 网页验证',
      proxy: proxy,
      userAgent: effectiveUa,
      onUrlChanged: (nextUrl) {
        currentUrl = nextUrl;
        refreshDialog?.call();
      },
      onTitleChanged: (nextTitle) {
        currentTitle = nextTitle;
        refreshDialog?.call();
      },
    );

    Uri activeUri() {
      final candidate = Uri.tryParse(currentUrl);
      if (candidate != null &&
          (candidate.scheme == 'http' || candidate.scheme == 'https') &&
          candidate.host.isNotEmpty) {
        return candidate;
      }
      return parsed;
    }

    Future<void> readCookies() async {
      if (activeSourceId == null || window.isClosed || allowedHost == null) {
        return;
      }
      try {
        final target = activeUri();
        if (!_matches(target.host, allowedHost) &&
            !_matches(allowedHost, target.host)) {
          return;
        }
        final current = await window.getCookies(target.toString());
        final filtered = <JsonMap>[];
        for (final c in current) {
          if (c.name.isNotEmpty &&
              c.value != null &&
              _matches(allowedHost, c.domain)) {
            final domain = _sanitizeCookieDomain(c.domain);
            filtered.add({
              'name': c.name,
              'value': c.value.toString(),
              'path': (c.path ?? '').startsWith('/') ? c.path : '/',
              if (domain.isNotEmpty) 'domain': domain,
              if (c.expiresDate != null && c.expiresDate! > 0)
                'expires': c.expiresDate,
            });
          }
        }
        if (filtered.isNotEmpty) {
          cookies = filtered;
          refreshDialog?.call();
        }
      } catch (_) {
        // WebView2 can finish closing during a read.
      }
    }

    Future<bool> saveCookies({bool announce = false}) async {
      final sid = activeSourceId;
      if (sid == null) return false;
      if (cookies.isEmpty) {
        if (announce) {
          statusText = '尚未捕获到此站点的有效 Cookie';
          refreshDialog?.call();
        }
        return false;
      }
      if (siteUri == null || siteUri.scheme != 'https') {
        statusText = '已读取 ${cookies.length} 个 Cookie，但图源缺少有效 HTTPS 站点地址，无法导入会话';
        refreshDialog?.call();
        return false;
      }
      final saveUrl = siteUri.toString();
      final sig = cookieSignature(cookies);
      try {
        await lib.setSession(sid, {'url': saveUrl, 'cookies': cookies});
        saved = true;
        savedCount = cookies.length;
        lastSavedSignature = sig;
        statusText = '已保存 $savedCount 个 Cookie 到图源会话';
        refreshDialog?.call();
        return true;
      } catch (e) {
        statusText = '保存 Cookie 失败：$e';
        refreshDialog?.call();
        return false;
      }
    }

    final pollTimer = activeSourceId != null
        ? Timer.periodic(const Duration(seconds: 1), (_) async {
            if (polling || window.isClosed) return;
            polling = true;
            try {
              await readCookies();
            } finally {
              polling = false;
            }
          })
        : null;

    unawaited(window.onClose.then((_) {
      pollTimer?.cancel();
      final ctx = dialogContext;
      if (dialogOpen && ctx != null && ctx.mounted) {
        dialogOpen = false;
        Navigator.of(ctx).pop();
      }
    }));

    try {
      if (mounted) {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) {
            dialogContext = ctx;
            return StatefulBuilder(
              builder: (ctx, setDialogState) {
                refreshDialog = () {
                  if (dialogOpen && ctx.mounted) setDialogState(() {});
                };
                return AlertDialog(
                  title: Text(
                    currentTitle.isEmpty ? '网页验证' : currentTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  content: SizedBox(
                    width: 460,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          currentUrl,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        if (proxy != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text('代理：$proxy',
                                style: Theme.of(ctx).textTheme.labelSmall),
                          ),
                        if (activeSourceId != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text('已捕获 Cookie：${cookies.length} 个',
                                style: Theme.of(ctx).textTheme.bodySmall),
                          ),
                        Text(statusText),
                      ],
                    ),
                  ),
                  actions: [
                    IconButton(
                      tooltip: '后退',
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () async {
                        final controller = window.webViewController;
                        if (controller == null || window.isClosed) return;
                        try {
                          if (await controller.canGoBack()) {
                            await controller.goBack();
                          }
                        } catch (_) {}
                      },
                    ),
                    IconButton(
                      tooltip: '刷新',
                      icon: const Icon(Icons.refresh),
                      onPressed: () async {
                        final controller = window.webViewController;
                        if (controller == null || window.isClosed) return;
                        try {
                          await controller.reload();
                        } catch (_) {}
                      },
                    ),
                    if (activeSourceId != null)
                      TextButton.icon(
                        icon: const Icon(Icons.cookie_outlined, size: 18),
                        label: const Text('捕获 Cookie'),
                        onPressed: () async {
                          await readCookies();
                          await saveCookies(announce: true);
                        },
                      ),
                    FilledButton(
                      onPressed: savingAndClosing
                          ? null
                          : () async {
                              if (!dialogOpen || savingAndClosing) return;
                              savingAndClosing = true;
                              try {
                                if (activeSourceId != null) {
                                  await readCookies();
                                  if (cookies.isNotEmpty &&
                                      (!saved ||
                                          cookieSignature(cookies) !=
                                              lastSavedSignature)) {
                                    await saveCookies();
                                  }
                                }
                              } finally {
                                if (dialogOpen && ctx.mounted) {
                                  dialogOpen = false;
                                  Navigator.of(ctx).pop();
                                }
                              }
                            },
                      child: Text(activeSourceId != null ? '保存并关闭' : '关闭'),
                    ),
                  ],
                );
              },
            );
          },
        );
      }
    } finally {
      dialogOpen = false;
      refreshDialog = null;
      dialogContext = null;
      pollTimer?.cancel();
      if (!window.isClosed) {
        await readCookies();
        await window.closeWindow();
        try {
          await window.onClose.timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
      if (activeSourceId != null &&
          cookies.isNotEmpty &&
          (!saved || cookieSignature(cookies) != lastSavedSignature)) {
        final ok = await saveCookies();
        if (ok) notice('已保存此站点的会话 ($savedCount 个 Cookie)');
      } else if (activeSourceId != null && saved) {
        notice('已保存此站点的会话 ($savedCount 个 Cookie)');
      }
    }
  }

  Future<void> cookieManagerPanel({String? sourceId}) async {
    final initialFilter = (sourceId != null && sourceId.trim().isNotEmpty)
        ? sourceId.trim()
        : null;
    bool onlySelectedSource = initialFilter != null;

    await panel('Cookie 管理', (s) {
      final sourceNames = <String, String>{
        for (final src in lib.sources)
          src['id'].toString(): src['name'].toString()
      };
      final sessionRows = lib.rows(
        "SELECT key FROM options WHERE key LIKE 'secret.session.%' ORDER BY key",
      );
      final entries = <({
        String id,
        String name,
        String url,
        List<JsonMap> cookies,
        JsonMap? raw,
        bool corrupt
      })>[];

      for (final row in sessionRows) {
        final key = (row['key'] ?? '').toString();
        if (!key.startsWith('secret.session.')) continue;
        final id = key.substring('secret.session.'.length);
        if (id.isEmpty) continue;
        if (onlySelectedSource &&
            initialFilter != null &&
            id != initialFilter) {
          continue;
        }
        final name = sourceNames[id] ?? '$id（已卸载）';
        try {
          final rawText = lib.secret('session.$id');
          if (rawText.isEmpty) continue;
          final decoded = jsonDecode(rawText) as JsonMap;
          final rawCookies = decoded['cookies'];
          final cookies = rawCookies is List
              ? rawCookies.whereType<JsonMap>().toList()
              : <JsonMap>[];
          entries.add((
            id: id,
            name: name,
            url: (decoded['url'] ?? '').toString(),
            cookies: cookies,
            raw: decoded,
            corrupt: false,
          ));
        } catch (_) {
          entries.add((
            id: id,
            name: name,
            url: '会话数据已损坏',
            cookies: const <JsonMap>[],
            raw: null,
            corrupt: true,
          ));
        }
      }

      Future<String?> importCookieForSource(String targetId) async {
        final raw = await prompt('粘贴站点 Cookie 头',
            help: '格式：name1=value1; name2=value2');
        if (raw == null || raw.isEmpty) return null;
        final cookies = lib.parseCookieHeader(raw);
        if (cookies.isEmpty) return '未解析到有效的 Cookie';
        final site = await lib.site(targetId);
        await lib
            .setSession(targetId, {'url': site['url'], 'cookies': cookies});
        return '已为 ${sourceNames[targetId] ?? targetId} 导入 ${cookies.length} 个 Cookie';
      }

      Future<void> clearSessionAndProfile(String targetId) async {
        final oldProfile = lib.option('profile.$targetId', '0');
        await lib.setSession(targetId, null);
        lib.setOption('profile.$targetId',
            DateTime.now().microsecondsSinceEpoch.toString());
        final oldDir = Directory(
            p.join(lib.home.path, 'webview', '$targetId-$oldProfile'));
        if (await oldDir.exists()) {
          try {
            await oldDir.delete(recursive: true);
          } catch (_) {
            // File lock if still closing; profile rotation isolates next login.
          }
        }
      }

      Future<String?> deleteSourceSession(String targetId, String label) async {
        if (!await confirm(
            '清除 $label 的 Cookie？', '将移除此图源保存的会话，并在下次登录时使用新的浏览器配置。')) {
          return null;
        }
        await clearSessionAndProfile(targetId);
        return '已清除 $label 的会话';
      }

      final activeTargetId = initialFilter ?? source;
      final errorScheme = Theme.of(context).colorScheme;
      final totalCookies =
          entries.fold<int>(0, (sum, e) => sum + e.cookies.length);

      return [
        Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (initialFilter != null)
                FilterChip(
                  label: Text(onlySelectedSource ? '仅当前图源' : '全部图源'),
                  selected: onlySelectedSource,
                  onSelected: (v) {
                    onlySelectedSource = v;
                    s.update();
                  },
                ),
              if (activeTargetId != null &&
                  sourceNames.containsKey(activeTargetId))
                OutlinedButton.icon(
                  icon: const Icon(Icons.add_box_outlined, size: 18),
                  label: const Text('手动粘贴 Cookie'),
                  onPressed: () =>
                      s.work(() => importCookieForSource(activeTargetId)),
                ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: errorScheme.error,
                  foregroundColor: errorScheme.onError,
                ),
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('清除全部图源 Cookie'),
                onPressed: () => s.work(() async {
                  if (!await confirm('清除全部图源 Cookie？',
                      '将删除所有图源保存的会话与 Cookie，并轮换全部图源的浏览器配置。此操作无法撤销。')) {
                    return null;
                  }
                  final count = await lib.clearAllSessions();
                  return '已清除 $count 个图源的 Cookie/会话';
                }),
              ),
            ]),
        const SizedBox(height: 8),
        Text('共 ${entries.length} 个图源会话 · $totalCookies 条 Cookie',
            style: Theme.of(context).textTheme.bodySmall),
        const Divider(),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('当前没有已保存的图源 Cookie 或会话'),
          ),
        for (final entry in entries)
          ExpansionTile(
            key: ValueKey(('cookie-source', entry.id)),
            tilePadding: EdgeInsets.zero,
            title: Text(entry.name),
            subtitle: Text(
              entry.corrupt
                  ? entry.url
                  : '${entry.url} · ${entry.cookies.length} 条 Cookie',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: '清除此图源会话',
              icon: const Icon(Icons.delete_outline),
              onPressed: () =>
                  s.work(() => deleteSourceSession(entry.id, entry.name)),
            ),
            children: [
              if (entry.corrupt)
                const ListTile(
                  dense: true,
                  title: Text('无法解析此会话内容，可点击右侧垃圾桶清除。'),
                )
              else if (entry.cookies.isEmpty)
                const ListTile(
                  dense: true,
                  title: Text('此会话不包含 Cookie 条目'),
                )
              else
                for (var idx = 0; idx < entry.cookies.length; idx++)
                  Builder(builder: (_) {
                    final cookie = entry.cookies[idx];
                    final cName = (cookie['name'] ?? '').toString();
                    final cValue = (cookie['value'] ?? '').toString();
                    final cPath = (cookie['path'] ?? '/').toString();
                    final expires = _formatCookieExpiry(cookie['expires']);
                    final sub = [
                      '值：${_maskCookieValue(cValue)}',
                      '路径：$cPath',
                      if (expires != null) '过期：$expires',
                    ].join(' · ');
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(left: 16, right: 4),
                      title: Text(cName.isEmpty ? '(未命名)' : cName),
                      subtitle: Text(sub,
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        tooltip: '删除此 Cookie',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => s.work(() async {
                          final remaining = List<JsonMap>.of(entry.cookies)
                            ..removeAt(idx);
                          if (remaining.isEmpty) {
                            await clearSessionAndProfile(entry.id);
                            return '已删除最后一条 Cookie 并清除会话';
                          }
                          final raw = entry.raw;
                          if (raw == null ||
                              !sourceNames.containsKey(entry.id)) {
                            return '原图源已卸载，请点击右侧垃圾桶清除整个会话';
                          }
                          await lib.setSession(
                              entry.id, {...raw, 'cookies': remaining});
                          return '已删除 Cookie：$cName';
                        }),
                      ),
                    );
                  }),
            ],
          ),
      ];
    });
  }

  Future<void> searchSourcesConfig() async {
    final hidden = lib.hiddenSources;
    final available = [
      for (final src in lib.sources)
        if (!hidden.contains(src['id']) && classicSourceEnabled(lib, src)) src
    ];
    final byId = <String, JsonMap>{
      for (final src in available) src['id'].toString(): src
    };
    final defaultOrder = available.map((src) => src['id'].toString()).toList();
    final configured = lib.searchSourceIds;

    List<String> order;
    Set<String> enabled;
    if (configured.isEmpty) {
      order = List<String>.of(defaultOrder);
      enabled = order.toSet();
    } else {
      final seen = <String>{};
      order = <String>[];
      enabled = <String>{};
      for (final id in configured) {
        if (byId.containsKey(id) && seen.add(id)) {
          order.add(id);
          enabled.add(id);
        }
      }
      for (final id in defaultOrder) {
        if (seen.add(id)) {
          order.add(id);
        }
      }
    }

    await panel('全局搜索图源', (s) {
      final selectedCount = order.where(enabled.contains).length;
      return [
        const Text('勾选参与全局搜索的图源，并使用上下箭头调整搜索优先级。'),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest
                .withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '已隐藏的图源会被默认聚合搜索自动排除（不影响此处保留的优先级顺序）。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          TextButton(
            onPressed: order.isEmpty
                ? null
                : () {
                    enabled = order.toSet();
                    s.update();
                  },
            child: const Text('全选'),
          ),
          TextButton(
            onPressed: order.isEmpty
                ? null
                : () {
                    order = List<String>.of(defaultOrder);
                    enabled = order.toSet();
                    lib.setSearchSourceConfig(const []);
                    s.update();
                    notice('已重置为默认搜索图源顺序');
                  },
            child: const Text('重置默认'),
          ),
          FilledButton(
            onPressed: order.isEmpty
                ? null
                : () {
                    final selectedIds = [
                      for (final id in order)
                        if (enabled.contains(id)) id
                    ];
                    if (selectedIds.isEmpty) {
                      s.message = '请至少选择一个搜索图源';
                      s.update();
                      return;
                    }
                    final persistedIds = configured.isEmpty
                        ? selectedIds
                        : () {
                            final selectedSet = selectedIds.toSet();
                            final seenHidden = <String>{};
                            final merged = <String>[];
                            var nextSelected = 0;
                            for (final id in configured) {
                              if (hidden.contains(id) &&
                                  !selectedSet.contains(id) &&
                                  seenHidden.add(id)) {
                                merged.add(id);
                              } else if (selectedSet.contains(id) &&
                                  nextSelected < selectedIds.length) {
                                merged.add(selectedIds[nextSelected++]);
                              }
                            }
                            while (nextSelected < selectedIds.length) {
                              merged.add(selectedIds[nextSelected++]);
                            }
                            return merged;
                          }();
                    lib.setSearchSourceConfig(persistedIds);
                    notice('已保存 ${selectedIds.length} 个搜索图源的优先级');
                    s.close();
                  },
            child: Text('保存 ($selectedCount)'),
          ),
        ]),
        const Divider(),
        if (order.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text('当前没有可用的已安装图源'),
          ),
        for (var i = 0; i < order.length; i++)
          Builder(builder: (_) {
            final id = order[i];
            final src = byId[id]!;
            final isEnabled = enabled.contains(id);
            final lang = (src['lang'] ?? '').toString();
            return ListTile(
              key: ValueKey(('search-src', id)),
              contentPadding: EdgeInsets.zero,
              leading: Checkbox(
                value: isEnabled,
                onChanged: (v) {
                  if (v == true) {
                    enabled.add(id);
                  } else {
                    enabled.remove(id);
                  }
                  s.update();
                },
              ),
              title: Text(src['name'].toString()),
              subtitle: Text(
                isEnabled
                    ? '优先级 #${order.take(i + 1).where(enabled.contains).length}${lang.isEmpty ? "" : " · $lang"}'
                    : (lang.isEmpty ? '已禁用' : '已禁用 · $lang'),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '上移',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: i == 0
                        ? null
                        : () {
                            final prev = order[i - 1];
                            order[i - 1] = id;
                            order[i] = prev;
                            s.update();
                          },
                  ),
                  IconButton(
                    tooltip: '下移',
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: i == order.length - 1
                        ? null
                        : () {
                            final next = order[i + 1];
                            order[i + 1] = id;
                            order[i] = next;
                            s.update();
                          },
                  ),
                ],
              ),
            );
          }),
      ];
    });
  }

  Future<void> login() => run(() async {
        final id = source!;
        final info = await lib.site(id);
        final url = checkedEndpoint(info['url']);
        if (url.scheme != 'https') throw StateError('仅允许 HTTPS 站点登录');
        if (!mounted ||
            !await confirm('在 ${url.host} 登录或完成验证？',
                '请在弹出的 WebView2 窗口中手动操作，完成后等待两秒再关闭。仅将该站点的会话交给此图源并保存到本机。')) {
          return;
        }
        final folder = Directory(p.join(
            lib.home.path, 'webview', '$id-${lib.option("profile.$id", "0")}'));
        await folder.create(recursive: true);
        final uaCfg = lib.host.userAgentProvider?.call();
        final cleanUa =
            (uaCfg?.ua ?? '').replaceAll(RegExp(r'[\r\n]'), '').trim();
        final infoUa = info['ua'] as String? ?? '';
        final effectiveUa = (uaCfg != null && uaCfg.force && cleanUa.isNotEmpty)
            ? cleanUa
            : infoUa.isNotEmpty
                ? infoUa
                : cleanUa.isNotEmpty
                    ? cleanUa
                    : null;
        final window = await WindowsWebViewWindow.open(
            url: url.toString(),
            userDataFolder: folder.path,
            title: '${url.host} · 登录或验证后关闭窗口',
            proxy: sanitizeWebViewProxy(lib.host.proxyProvider?.call()),
            userAgent: effectiveUa);
        var cookies = <JsonMap>[];
        Future<void> readCookies() async {
          try {
            final current = await window.getCookies(url.toString());
            final filtered = <JsonMap>[];
            for (final c in current) {
              if (c.name.isNotEmpty &&
                  c.value != null &&
                  _matches(url.host, c.domain)) {
                final domain = _sanitizeCookieDomain(c.domain);
                filtered.add({
                  'name': c.name,
                  'value': c.value.toString(),
                  'path': (c.path ?? '').startsWith('/') ? c.path : '/',
                  if (domain.isNotEmpty) 'domain': domain,
                  if (c.expiresDate != null && c.expiresDate! > 0)
                    'expires': c.expiresDate,
                });
              }
            }
            if (filtered.isNotEmpty) {
              cookies = filtered;
            }
          } catch (_) {/* WebView2 can finish closing during a read. */}
        }

        while (!window.isClosed) {
          await readCookies();
          await Future.any([
            window.onClose,
            Future<void>.delayed(const Duration(seconds: 1))
          ]);
        }
        if (cookies.isEmpty) throw StateError('未读取到此站点的有效会话');
        await lib.setSession(id, {'url': url.toString(), 'cookies': cookies});
        notice('已保存此站点的会话，请重试原请求');
      });

  String _sanitizeCookieDomain(String? domain) {
    final raw = (domain ?? '').toLowerCase().trim();
    if (raw.isEmpty || raw.contains('..') || raw.contains(' ')) return '';
    return raw.replaceFirst(RegExp(r'^\.'), '');
  }

  bool _matches(String host, String? domain) {
    final h = host.toLowerCase();
    final raw = (domain ?? h).toLowerCase().trim();
    if (raw.contains('..') || raw.contains(' ')) return false;
    final d = raw.replaceFirst(RegExp(r'^\.'), '');
    if (d.isEmpty) return false;
    final isIp = RegExp(r'^[\d.]+$').hasMatch(h) || h.contains(':');
    return isIp ? h == d : (h == d || h.endsWith('.$d'));
  }

  Future<void> migrationCenter() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _DialogTextControllerHost(
        builder: (ctx, filterController) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.swap_horiz, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('跨图源迁移中心')),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              content: SizedBox(
                width: 620,
                height: 520,
                child: ListenableBuilder(
                  listenable: lib,
                  builder: (ctx, _) {
                    final sourceNames = <String, String>{
                      for (final src in lib.sources)
                        src['id'].toString(): src['name'].toString(),
                    };
                    final onlineBooks = lib.books
                        .where((b) =>
                            (b['source']?.toString() ?? '') != 'local' &&
                            !_isBookHidden(b))
                        .toList();
                    final term = filterController.text.trim().toLowerCase();
                    final filtered = term.isEmpty
                        ? onlineBooks
                        : onlineBooks.where((b) {
                            final title =
                                (b['title'] ?? '').toString().toLowerCase();
                            final sid = (b['source'] ?? '').toString();
                            final sName =
                                (sourceNames[sid] ?? sid).toLowerCase();
                            return title.contains(term) || sName.contains(term);
                          }).toList();
                    final cs = Theme.of(ctx).colorScheme;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: filterController,
                          decoration: InputDecoration(
                            isDense: true,
                            prefixIcon: const Icon(Icons.search),
                            hintText: '筛选书架中的在线漫画或图源名称',
                            border: const OutlineInputBorder(),
                            suffixIcon: filterController.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空',
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      filterController.clear();
                                      setDialogState(() {});
                                    },
                                  ),
                          ),
                          onChanged: (_) => setDialogState(() {}),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '共 ${filtered.length} / ${onlineBooks.length} 部在线收藏 · 点击任意漫画在其他已安装图源中搜索候选并配置迁移选项',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                        const Divider(),
                        Expanded(
                          child: filtered.isEmpty
                              ? Center(
                                  child: Text(
                                    onlineBooks.isEmpty
                                        ? '书架中暂无可迁移的在线漫画'
                                        : '没有匹配的在线漫画',
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, __) =>
                                      const Divider(height: 1),
                                  itemBuilder: (ctx, i) {
                                    final b = filtered[i];
                                    final bookId = b['id'] as int;
                                    final sid = (b['source'] ?? '').toString();
                                    final sName = sourceNames[sid] ?? sid;
                                    final chapterCount =
                                        lib.chapters(bookId).length;
                                    final trackerCount = kTrackerServices
                                        .where((svc) =>
                                            lib.serviceTrack(bookId, svc) !=
                                            null)
                                        .length;
                                    return ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 4, vertical: 2),
                                      leading: SizedBox(
                                        width: 36,
                                        height: 50,
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: IgnorePointer(
                                            child: _Cover(
                                              key: ValueKey(
                                                  'mc|$bookId|${b['cover']}'),
                                              library: lib,
                                              book: b,
                                            ),
                                          ),
                                        ),
                                      ),
                                      title: Text(
                                        (b['title'] ?? '').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      subtitle: Text(
                                        '$sName · $chapterCount 章',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 7, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: trackerCount > 0
                                                  ? cs.primaryContainer
                                                  : cs.surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.sync,
                                                  size: 13,
                                                  color: trackerCount > 0
                                                      ? cs.onPrimaryContainer
                                                      : cs.onSurfaceVariant,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  '$trackerCount 追踪',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: trackerCount > 0
                                                        ? cs.onPrimaryContainer
                                                        : cs.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          const Icon(Icons.chevron_right),
                                        ],
                                      ),
                                      onTap: () =>
                                          _migrationCandidatesDialog(b),
                                    );
                                  },
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _migrationCandidatesDialog(JsonMap oldBook) async {
    final currentSourceId = (oldBook['source'] ?? '').toString();
    final hidden = lib.hiddenSources;
    final otherSourceIds = <String>[
      for (final src in lib.sources)
        if (src['id'] is String &&
            src['id'] != currentSourceId &&
            !hidden.contains(src['id']))
          src['id'] as String,
    ];
    var searching = false;
    var cancelled = false;
    var completedCount = 0;
    String? searchError;
    final groups = <({JsonMap source, List<JsonMap> items, String? error})>[];
    var initialized = false;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => _DialogTextControllerHost(
          initialText: (oldBook['title'] ?? '').toString(),
          builder: (ctx, queryController) => StatefulBuilder(
            builder: (ctx, setDialogState) {
            Future<void> runSearch() async {
              final term = queryController.text.trim();
              if (term.isEmpty || searching || otherSourceIds.isEmpty) return;
              cancelled = false;
              setDialogState(() {
                searching = true;
                completedCount = 0;
                searchError = null;
                groups.clear();
              });
              try {
                await for (final entry in lib.globalSearchStream(
                  term,
                  sourceIds: otherSourceIds,
                  isCancelled: () => cancelled || !ctx.mounted,
                )) {
                  if (cancelled || !ctx.mounted) break;
                  setDialogState(() {
                    completedCount++;
                    groups.add((
                      source: entry.source,
                      items: entry.items,
                      error: entry.error,
                    ));
                  });
                }
              } catch (e) {
                if (ctx.mounted) {
                  setDialogState(() => searchError = e.toString());
                }
              } finally {
                if (ctx.mounted) {
                  setDialogState(() => searching = false);
                }
              }
            }

            if (!initialized) {
              initialized = true;
              if (otherSourceIds.isNotEmpty &&
                  queryController.text.trim().isNotEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (ctx.mounted) unawaited(runSearch());
                });
              }
            }

            return AlertDialog(
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择目标图源 · ${oldBook['title'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      cancelled = true;
                      Navigator.of(ctx).pop();
                    },
                  ),
                ],
              ),
              content: SizedBox(
                width: 620,
                height: 500,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: queryController,
                            onSubmitted: (_) => unawaited(runSearch()),
                            decoration: const InputDecoration(
                              isDense: true,
                              prefixIcon: Icon(Icons.search),
                              hintText: '在其他已安装图源中搜索候选作品',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: searching || otherSourceIds.isEmpty
                              ? null
                              : () => unawaited(runSearch()),
                          icon: const Icon(Icons.search, size: 18),
                          label: const Text('搜索'),
                        ),
                      ],
                    ),
                    if (searching) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                      const SizedBox(height: 4),
                      Text(
                        '正在搜索其他图源（已完成 $completedCount / ${otherSourceIds.length}）…',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Expanded(
                      child: otherSourceIds.isEmpty
                          ? const Center(child: Text('没有其他可用的已安装在线图源可供迁移'))
                          : searchError != null
                              ? Center(
                                  child: Text(
                                    searchError!,
                                    style: TextStyle(
                                      color: Theme.of(ctx).colorScheme.error,
                                    ),
                                  ),
                                )
                              : groups.isEmpty
                                  ? Center(
                                      child: Text(
                                        searching
                                            ? '正在其他图源中搜索候选作品…'
                                            : '未找到其他图源的匹配结果',
                                      ),
                                    )
                                  : ListView.builder(
                                      itemCount: groups.length,
                                      itemBuilder: (ctx, i) {
                                        final entry = groups[i];
                                        final src = entry.source;
                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 12),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${src['name']} · ${src['lang'] ?? ''} (${entry.error != null ? '失败' : '${entry.items.length} 条'})',
                                                style: Theme.of(ctx)
                                                    .textTheme
                                                    .titleSmall,
                                              ),
                                              const SizedBox(height: 4),
                                              if (entry.error != null)
                                                Text(
                                                  entry.error!,
                                                  style: TextStyle(
                                                    color: Theme.of(ctx)
                                                        .colorScheme
                                                        .error,
                                                    fontSize: 12,
                                                  ),
                                                )
                                              else if (entry.items.isEmpty)
                                                Text(
                                                  '无匹配项',
                                                  style: Theme.of(ctx)
                                                      .textTheme
                                                      .bodySmall,
                                                )
                                              else
                                                for (final item in entry.items)
                                                  ListTile(
                                                    dense: true,
                                                    contentPadding:
                                                        EdgeInsets.zero,
                                                    leading: SizedBox(
                                                      width: 36,
                                                      height: 50,
                                                      child: ClipRRect(
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(4),
                                                        child: IgnorePointer(
                                                          child: _Cover(
                                                            key: ValueKey([
                                                              'mc-cand',
                                                              src['id'],
                                                              item['url'],
                                                              item['cover'],
                                                            ].join('|')),
                                                            library: lib,
                                                            book: <String,
                                                                dynamic>{
                                                              ...item,
                                                              'source':
                                                                  src['id'],
                                                            },
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    title: Text(
                                                      (item['title'] ?? '')
                                                          .toString(),
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                    subtitle: Text(
                                                        '${src['name']} · 点击配置迁移选项'),
                                                    trailing: const Icon(
                                                        Icons.swap_horiz),
                                                    onTap: () async {
                                                      final candidate =
                                                          <String, dynamic>{
                                                        ...item,
                                                        'source': src['id'],
                                                      };
                                                      final newId =
                                                          await migrateBookWithOptions(
                                                        oldBook,
                                                        candidate,
                                                      );
                                                      if (newId != null &&
                                                          ctx.mounted) {
                                                        cancelled = true;
                                                        Navigator.of(ctx).pop();
                                                        notice(
                                                            '已迁移「${oldBook['title'] ?? ''}」到「${src['name']}」');
                                                      }
                                                    },
                                                  ),
                                            ],
                                          ),
                                        );
                                      },
                                    ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    cancelled = true;
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('返回'),
                ),
              ],
            );
            },
          ),
        ),
      );
    } finally {
      cancelled = true;
    }
  }

  Future<int?> migrateBookWithOptions(
    JsonMap oldBook,
    JsonMap candidate,
  ) async {
    final sourceNames = <String, String>{
      for (final src in lib.sources)
        src['id'].toString(): src['name'].toString(),
    };
    final oldSourceId = (oldBook['source'] ?? '').toString();
    final targetSourceId = (candidate['source'] ?? '').toString();
    final oldSourceName = sourceNames[oldSourceId] ?? oldSourceId;
    final targetSourceName = sourceNames[targetSourceId] ?? targetSourceId;

    var migrateCategories = true;
    var migrateProgress = true;
    var migrateBookmarks = true;
    var migrateNotes = true;
    var migrateTrackers = true;
    var keepOriginal = false;
    var keepTargetProgressOnConflict = true;
    var migrating = false;
    String? errorText;

    return showDialog<int?>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final cs = Theme.of(ctx).colorScheme;
          return AlertDialog(
            title: const Text('迁移选项'),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '原作品：${oldBook['title'] ?? ''}（$oldSourceName）',
                      style: Theme.of(ctx).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '目标作品：${candidate['title'] ?? ''}（$targetSourceName）',
                      style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: migrateCategories,
                      title: const Text('迁移分类'),
                      onChanged: migrating
                          ? null
                          : (v) => setDialogState(
                              () => migrateCategories = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: migrateProgress,
                      title: const Text('迁移进度与已读状态'),
                      onChanged: migrating
                          ? null
                          : (v) =>
                              setDialogState(() => migrateProgress = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: migrateBookmarks,
                      title: const Text('迁移章节书签'),
                      onChanged: migrating
                          ? null
                          : (v) => setDialogState(
                              () => migrateBookmarks = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: migrateNotes,
                      title: const Text('迁移备注笔记'),
                      onChanged: migrating
                          ? null
                          : (v) =>
                              setDialogState(() => migrateNotes = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: migrateTrackers,
                      title: const Text('迁移 7 大追踪记录'),
                      onChanged: migrating
                          ? null
                          : (v) =>
                              setDialogState(() => migrateTrackers = v ?? true),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: keepOriginal,
                      title: const Text('保留原书（不移出书架）'),
                      onChanged: migrating
                          ? null
                          : (v) =>
                              setDialogState(() => keepOriginal = v ?? false),
                    ),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: keepTargetProgressOnConflict,
                      title: const Text('目标已有进度/绑定时保留目标数据'),
                      onChanged: migrating
                          ? null
                          : (v) => setDialogState(
                              () => keepTargetProgressOnConflict = v ?? true),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color:
                            cs.surfaceContainerHighest.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '• 同号多汉化组章节优先按汉化组名称匹配，其次按规范化标题匹配，避免交叉污染阅读进度。',
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '• 迁移全程受事务保护，若发生任何错误将自动回滚，保留原书及全部追踪器绑定。',
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (migrating) ...[
                      const SizedBox(height: 10),
                      const LinearProgressIndicator(),
                    ],
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: cs.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            color: cs.onErrorContainer,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: migrating ? null : () => Navigator.of(ctx).pop(null),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: migrating
                    ? null
                    : () async {
                        setDialogState(() {
                          migrating = true;
                          errorText = null;
                        });
                        try {
                          final newBookId = await lib.migrateBook(
                            oldBook['id'] as int,
                            candidate,
                            migrateCategories: migrateCategories,
                            migrateProgress: migrateProgress,
                            migrateBookmarks: migrateBookmarks,
                            migrateNotes: migrateNotes,
                            migrateTrackers: migrateTrackers,
                            removeOriginal: !keepOriginal,
                            keepTargetProgressOnConflict:
                                keepTargetProgressOnConflict,
                          );
                          if (ctx.mounted) {
                            Navigator.of(ctx).pop(newBookId);
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            setDialogState(() {
                              migrating = false;
                              errorText = '迁移失败，已自动回滚并保留原书及追踪器绑定：$e';
                            });
                          }
                        }
                      },
                child: Text(migrating ? '迁移中…' : '开始迁移'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RepoSignerPinDialog extends StatefulWidget {
  const _RepoSignerPinDialog({
    required this.repo,
    required this.initialPins,
    required this.installedSuggestions,
    required this.onSave,
  });

  final String repo;
  final List<String> initialPins;
  final List<({String label, String fingerprint})> installedSuggestions;
  final void Function(List<String> signers) onSave;

  @override
  State<_RepoSignerPinDialog> createState() => _RepoSignerPinDialogState();
}

class _RepoSignerPinDialogState extends State<_RepoSignerPinDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialPins.join('\n'));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static ({List<String> pins, String? error}) _parseInput(String raw) {
    final tokens = raw.split(RegExp(r'[,\uFF0C\r\n]+'));
    final result = <String>{};
    for (final token in tokens) {
      final trimmed = token.trim();
      if (trimmed.isEmpty) continue;
      final normalized =
          trimmed.replaceAll(RegExp(r'[:\s]+'), '').toLowerCase();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalized)) {
        return (
          pins: const [],
          error: '无效的 SHA-256 指纹（需为 64 位十六进制字符）：$trimmed',
        );
      }
      result.add(normalized);
    }
    return (pins: result.toList()..sort(), error: null);
  }

  static String _shortFingerprint(String fp) =>
      fp.length > 16 ? '${fp.substring(0, 8)}…${fp.substring(fp.length - 6)}' : fp;

  void _appendSuggestion(String fp) {
    final currentLines = _controller.text
        .split(RegExp(r'[,\uFF0C\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final alreadyPresent = currentLines.any(
      (line) =>
          line.replaceAll(RegExp(r'[:\s]+'), '').toLowerCase() ==
          fp.toLowerCase(),
    );
    if (!alreadyPresent) {
      currentLines.add(fp);
      _controller.text = currentLines.join('\n');
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    }
    if (_error != null) {
      setState(() => _error = null);
    } else {
      setState(() {});
    }
  }

  void _save() {
    final parsed = _parseInput(_controller.text);
    if (parsed.error != null) {
      setState(() => _error = parsed.error);
      return;
    }
    try {
      widget.onSave(parsed.pins);
      Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  void _clear() {
    try {
      widget.onSave(const []);
      Navigator.of(context).pop(true);
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('可信签名指纹'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.repo,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '可选安全设置：仅在自动更新时校验此处固定的 SHA-256 签名指纹；留空时不会阻止手动安装或更新。',
                  style: textTheme.bodySmall?.copyWith(height: 1.4),
                ),
              ),
              if (widget.initialPins.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('当前已固定（${widget.initialPins.length}）',
                    style: textTheme.labelMedium),
                const SizedBox(height: 6),
                for (final pin in widget.initialPins)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: SelectableText(
                      pin,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: cs.primary,
                      ),
                    ),
                  ),
              ],
              if (widget.installedSuggestions.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('来自此仓库已安装插件的签名（点击填入）',
                    style: textTheme.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in widget.installedSuggestions)
                      Tooltip(
                        message: item.fingerprint,
                        child: ActionChip(
                          avatar: const Icon(Icons.add, size: 16),
                          label: Text(
                            '${item.label} (${_shortFingerprint(item.fingerprint)})',
                          ),
                          onPressed: () => _appendSuggestion(item.fingerprint),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: 'SHA-256 签名指纹（每行或逗号分隔）',
                  hintText: '64 位十六进制，支持冒号或空格分隔',
                  errorText: _error,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _clear,
          child: const Text('清除固定'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
