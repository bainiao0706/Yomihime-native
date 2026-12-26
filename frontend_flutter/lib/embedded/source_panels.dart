part of 'bookshelf.dart';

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

  static bool _isReadOnlyPreference(JsonMap item) {
    if (item['readOnly'] == true || item['readonly'] == true) return true;
    final type = (item['type'] ?? '').toString().toLowerCase();
    return type == 'info' || type == 'readonly' || type == 'readonlyinfo';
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

  Future<void> repositories() async {
    String term = '';
    String? selected;
    var items = <JsonMap>[];
    String langFilter = '全部';
    String statusFilter = '全部';
    int limit = 40;
    await panel('图源仓库', (s) {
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
        const Text('仅添加信任的仓库。插件将以当前用户权限执行代码。自动更新需同时开启仓库授权和定时任务。'),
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
            leading: const Icon(Icons.system_update_alt),
            title: const Text('检查并更新全部'),
            onTap: () => s.work(() async {
                  final result = await lib.updateAllRepos();
                  if (result.errors.isEmpty) {
                    return '已检查 ${result.checked} 个，更新 ${result.updated} 个';
                  }
                  return '已检查 ${result.checked} 个，更新 ${result.updated} 个，失败 ${result.errors.length} 个：${result.errors.first}';
                })),
        for (final r in lib.repos)
          ListTile(
              selected: selected == r['url'],
              title:
                  Text(r['url'], maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(() {
                final pins = lib.repoPinnedSigners(r['url']);
                if (r['automatic'] != 1) {
                  return pins.isEmpty
                      ? '手动更新 · 未固定签名'
                      : '手动更新 · 已固定 ${pins.length} 个签名';
                }
                return pins.isEmpty
                    ? '自动更新已暂停（未固定签名）'
                    : '允许自动更新 · 已固定 ${pins.length} 个签名';
              }()),
              onTap: () => s.work(() => open(r['url'])),
              trailing: Wrap(children: [
                IconButton(
                    tooltip: '固定发布者签名 (SHA-256)',
                    icon: const Icon(Icons.verified_user_outlined),
                    onPressed: () => s.work(() async {
                          final current =
                              lib.repoPinnedSigners(r['url']).join(', ');
                          final input = await prompt('固定发布者 SHA-256 签名指纹',
                              help:
                                  '多个指纹用逗号分隔；留空将清除并阻止自动更新。当前：${current.isEmpty ? "未设置" : current}');
                          if (input == null) return null;
                          final items = input
                              .split(RegExp(r'[,;\s]+'))
                              .where((x) => x.isNotEmpty);
                          lib.pinRepoSigners(r['url'], items);
                          return items.isEmpty ? '已清除固定签名' : '已更新固定签名';
                        })),
                Switch(
                    value: r['automatic'] == 1,
                    onChanged: (v) => s.work(() async {
                          if (v && lib.repoPinnedSigners(r['url']).isEmpty) {
                            return '请先点击盾牌图标固定该仓库的可信发布者 SHA-256 签名指纹';
                          }
                          if (!v ||
                              await confirm('信任此仓库后续版本？',
                                  '允许自动下载并运行同时满足以下条件的新版本：包名/版本/可用校验和/图源 ID 匹配，且 JAR v1 或 APK v1/v2/v3/v3.1 签名经 apksig 密码学校验通过并匹配已固定的发布者 SHA-256 指纹。')) {
                            lib.autoUpdate(r['url'], v);
                          }
                          return null;
                        })),
                IconButton(
                    tooltip: '移除仓库',
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () {
                      if (selected == r['url']) {
                        items = [];
                        selected = null;
                        langFilter = '全部';
                      }
                      lib.removeRepo(r['url']);
                    })
              ])),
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
              decoration: const InputDecoration(
                  labelText: '语言筛选', isDense: true),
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
                              if (!await confirm('安装 ${e["name"]}？',
                                  '${e["pkg"]}\n${e["url"]}\n\n请确认来源可信，插件将以当前 Windows 用户权限运行。')) {
                                return null;
                              }
                              await lib.installEntry(e);
                              return '已安装 ${e["name"]}';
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
    });
  }

  Widget optionControl(
      JsonMap item, dynamic value, void Function(dynamic) change) {
    final String name = (item['name'] ?? '').toString();
    final String rawSummary = (item['summary'] ?? '').toString().trim();
    final String? summary = rawSummary.isEmpty ? null : rawSummary;

    if (_isReadOnlyPreference(item)) {
      final valueText = value?.toString().trim() ?? '';
      final details = <String>[
        if (summary != null) summary,
        if (valueText.isNotEmpty && valueText != summary) valueText,
      ];
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.info_outline),
        title: Text(name.isEmpty ? '信息' : name),
        subtitle: details.isEmpty ? null : Text(details.join('\n')),
      );
    }

    final labels = (item['labels'] as List? ?? []).map((e) => '$e').toList();
    final values =
        item['values'] as List? ?? List.generate(labels.length, (i) => i);
    switch (item['type']) {
      case 'text':
        final sensitive = RegExp('密码|密碼|令牌|cookie|token|password|secret',
                caseSensitive: false)
            .hasMatch(name);
        return TextFormField(
            key: ValueKey(item['key']),
            initialValue: value?.toString() ?? '',
            obscureText: sensitive,
            decoration: InputDecoration(
                labelText: name,
                helperText: summary,
                helperMaxLines: 3),
            onChanged: change);
      case 'bool':
        return SwitchListTile(
            title: Text(name),
            subtitle: summary == null ? null : Text(summary),
            value: value == true,
            onChanged: change);
      case 'choice':
        final n = values.indexOf(value);
        return DropdownButtonFormField<int>(
            key: ValueKey((item['key'], value)),
            isExpanded: true,
            initialValue: n >= 0 && n < labels.length ? n : null,
            decoration: InputDecoration(
                labelText: name,
                helperText: summary,
                helperMaxLines: 3),
            items: [
              for (var i = 0; i < labels.length && i < values.length; i++)
                DropdownMenuItem(
                    value: i,
                    child: Text(labels[i], overflow: TextOverflow.ellipsis))
            ],
            onChanged: (i) {
              if (i != null) change(values[i]);
            });
      case 'multi':
        final current =
            value is List ? List.of(value) : const <dynamic>[];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _heading(name),
          if (summary != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(summary,
                    style: Theme.of(context).textTheme.bodySmall)),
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
      default:
        if (name.isEmpty && summary == null) return const Divider();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (name.isNotEmpty) _heading(name),
          if (summary != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(summary,
                    style: Theme.of(context).textTheme.bodySmall)),
        ]);
    }
  }

  List<Widget> _buildFilterWidgets(
    List<JsonMap> items,
    JsonMap draft,
    _PanelState s,
  ) {
    Widget buildSingle(JsonMap item) {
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
          final changedCount = groupedChildren
              .where((c) => draft.containsKey(c['key']))
              .length;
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
      widgets.add(buildSingle(item));
      i++;
    }
    return widgets;
  }

  Future<void> filters() async {
    final id = source!;
    final fields = <JsonMap>[];
    await run(() async {
      fields.addAll(await lib.options(id));
    });
    if (!mounted || id != source) return;
    final draft = JsonMap.from(criteria);
    bool apply = false;
    await panel(
        '图源筛选',
        (s) => [
              Row(children: [
                TextButton(
                    onPressed: () {
                      criteria = {};
                      latest = false;
                      apply = true;
                      s.close();
                    },
                    child: const Text('重置')),
                const Spacer(),
                FilledButton(
                    onPressed: () {
                      criteria = draft;
                      latest = false;
                      apply = true;
                      s.close();
                    },
                    child: const Text('应用筛选'))
              ]),
              if (fields.isEmpty) const Text('没有可用的筛选项'),
              ..._buildFilterWidgets(fields, draft, s),
            ]);
    if (apply && mounted && id == source) await search();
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
                if (_isReadOnlyPreference(item))
                  optionControl(item, item['value'], (_) {})
                else
                  AbsorbPointer(
                      absorbing: item['enabled'] != true,
                      child: Column(children: [
                        optionControl(
                            item, draft[item['key']] ?? item['value'], (v) {
                          draft[item['key']] = v;
                          s.update();
                        }),
                        if (draft.containsKey(item['key']))
                          Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                  onPressed: () => s.work(() async {
                                        await lib.savePreference(
                                            id, item, draft[item['key']]);
                                        criteria = {};
                                        draft.remove(item['key']);
                                        fields = await lib.options(id,
                                            settings: true);
                                        return '已保存并重新加载图源';
                                      }),
                                  child: const Text('保存此项')))
                      ]))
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
          .map((c) => '${c['name']}=${c['value']}@${c['path'] ?? '/'}')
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
        if (!_matches(allowedHost, target.host)) return;
        final current = await window.getCookies(target.toString());
        final filtered = <JsonMap>[
          for (final c in current)
            if (c.name.isNotEmpty &&
                c.value != null &&
                _matches(allowedHost, c.domain))
              {
                'name': c.name,
                'value': c.value.toString(),
                'path': (c.path ?? '').startsWith('/') ? c.path : '/',
                if (c.expiresDate != null && c.expiresDate! > 0)
                  'expires': c.expiresDate
              }
        ];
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
    final initialFilter =
        (sourceId != null && sourceId.trim().isNotEmpty) ? sourceId.trim() : null;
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
        if (onlySelectedSource && initialFilter != null && id != initialFilter) {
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
        await lib.setSession(targetId, {'url': site['url'], 'cookies': cookies});
        return '已为 ${sourceNames[targetId] ?? targetId} 导入 ${cookies.length} 个 Cookie';
      }

      Future<void> clearSessionAndProfile(String targetId) async {
        final oldProfile = lib.option('profile.$targetId', '0');
        await lib.setSession(targetId, null);
        lib.setOption('profile.$targetId',
            DateTime.now().microsecondsSinceEpoch.toString());
        final oldDir =
            Directory(p.join(lib.home.path, 'webview', '$targetId-$oldProfile'));
        if (await oldDir.exists()) {
          try {
            await oldDir.delete(recursive: true);
          } catch (_) {
            // File lock if still closing; profile rotation isolates next login.
          }
        }
      }

      Future<String?> deleteSourceSession(String targetId, String label) async {
        if (!await confirm('清除 $label 的 Cookie？',
            '将移除此图源保存的会话，并在下次登录时使用新的浏览器配置。')) {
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
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (initialFilter != null)
            FilterChip(
              label: Text(
                  onlySelectedSource ? '仅当前图源' : '全部图源'),
              selected: onlySelectedSource,
              onSelected: (v) {
                onlySelectedSource = v;
                s.update();
              },
            ),
          if (activeTargetId != null && sourceNames.containsKey(activeTargetId))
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
                      contentPadding:
                          const EdgeInsets.only(left: 16, right: 4),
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
        if (!hidden.contains(src['id'])) src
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
                    lib.setSearchSourceConfig(selectedIds);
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
        final cleanUa = (uaCfg?.ua ?? '').replaceAll(RegExp(r'[\r\n]'), '').trim();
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
            final filtered = <JsonMap>[
              for (final c in current)
                if (c.name.isNotEmpty &&
                    c.value != null &&
                    _matches(url.host, c.domain))
                  {
                    'name': c.name,
                    'value': c.value.toString(),
                    'path': (c.path ?? '').startsWith('/') ? c.path : '/',
                    if (c.expiresDate != null && c.expiresDate! > 0)
                      'expires': c.expiresDate
                  }
            ];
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

  bool _matches(String host, String? domain) {
    final h = host.toLowerCase();
    final raw = (domain ?? h).toLowerCase().trim();
    if (raw.contains('..') || raw.contains(' ')) return false;
    final d = raw.replaceFirst(RegExp(r'^\.'), '');
    if (d.isEmpty) return false;
    final isIp = RegExp(r'^[\d.]+$').hasMatch(h) || h.contains(':');
    return isIp ? h == d : (h == d || h.endsWith('.$d'));
  }
}
