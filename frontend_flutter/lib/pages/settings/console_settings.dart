part of 'settings_page.dart';

extension _ConsoleSettings on _SettingsPageState {
  Widget _consoleSettings(List<_SettingsSectionSpec> sections) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final selected = _findVisibleSettingsSection(_currentSectionId);
    final query = _searchQuery.trim();
    final entries = query.isEmpty
        ? const <_SettingsSearchEntry>[]
        : _matchSettingsSearch(query);
    final count = query.isEmpty ? sections.length : entries.length;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    Widget back() => PadTile(
        onTap: () {
          if (selected == null) {
            Navigator.maybePop(context);
          } else {
            final inner = _settingsNavigators.values.firstOrNull?.currentState;
            if (inner != null && inner.canPop()) {
              inner.maybePop();
            } else {
              _openConsoleCategory(null);
            }
          }
        },
        child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
                color: c.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.arrow_back, color: c.onSurface),
              const SizedBox(width: 8),
              Text('返回'.tl, style: theme.textTheme.titleMedium)
            ])));
    return PadShell(
        child: Column(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(26, 20, 26, 14),
          child: Row(children: [
            back(),
            const SizedBox(width: 20),
            Expanded(
                child: Text(selected?.title.tl ?? '设置'.tl,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis)),
            if (selected == null && wide)
              SizedBox(width: 400, child: buildSearchField()),
          ])),
      if (selected == null && !wide) buildSearchField(),
      Expanded(
          child: AnimatedSwitcher(
        duration: InteractionTheme.reduced(context)
            ? Duration.zero
            : AppMotion.quick(context),
        switchInCurve: AppMotion.morphIn,
        switchOutCurve: AppMotion.morphOut,
        transitionBuilder: (child, anim) {
          if (InteractionTheme.reduced(context)) {
            return FadeTransition(opacity: anim, child: child);
          }
          return FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.985, end: 1.0).animate(anim),
              child: child,
            ),
          );
        },
        child: selected != null
            ? Padding(
                key: ValueKey('pad-settings-section-${selected.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: buildRight()))
            : count == 0
                ? Center(
                    key: const ValueKey('pad-settings-empty'),
                    child: Text('没有匹配的设置', style: theme.textTheme.titleLarge))
                : GridView.builder(
                    key: PageStorageKey('pad-settings-$query'),
                    padding: const EdgeInsets.fromLTRB(26, 8, 26, 20),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: wide ? 430 : 340,
                        mainAxisExtent: wide ? 132 : 114,
                        mainAxisSpacing: 18,
                        crossAxisSpacing: 18),
                    itemCount: count,
                    itemBuilder: (_, i) {
                      final entry = query.isEmpty ? null : entries[i];
                      final section = entry == null
                          ? sections[i]
                          : _findVisibleSettingsSection(entry.sectionId)!;
                      final first = _lastConsoleCategory == null ||
                              !sections
                                  .any((s) => s.id == _lastConsoleCategory) ||
                              entry != null
                          ? i == 0
                          : _lastConsoleCategory == section.id;
                      final isDark = theme.brightness == Brightness.dark;
                      return PadTile(
                          key: ValueKey('pad-settings-${section.id}-$i'),
                          preferred: first,
                          borderRadius: 18,
                          focusScale: 1.022,
                          focusElevation: true,
                          onTap: () {
                            if (entry == null) {
                              _openConsoleCategory(section.id);
                            } else {
                              _openSettingsResult(entry);
                            }
                          },
                          child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color.lerp(c.surfaceContainerHigh,
                                          c.primaryContainer, isDark ? 0.16 : 0.10)!,
                                      c.surfaceContainerHigh
                                          .withValues(alpha: isDark ? 0.90 : 0.98),
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: Colors.white
                                        .withValues(alpha: isDark ? 0.10 : 0.45),
                                    width: 0.9,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                          alpha: isDark ? 0.24 : 0.07),
                                      blurRadius: 14,
                                      offset: const Offset(0, 5),
                                    ),
                                  ]),
                              child: Row(children: [
                                Container(
                                    width: 52,
                                    height: 52,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: c.primaryContainer
                                          .withValues(alpha: 0.85),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: c.primary.withValues(alpha: 0.28),
                                        width: 1,
                                      ),
                                    ),
                                    child: Icon(section.icon,
                                        size: 26, color: c.onPrimaryContainer)),
                                const SizedBox(width: 16),
                                Expanded(
                                    child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                      Text(
                                          entry?.title.tl ?? section.title.tl,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      Text(
                                          entry == null
                                              ? section.description.tl
                                              : section.title.tl,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                  color: c.onSurfaceVariant))
                                    ]))
                              ])));
                    }),
      )),
    ]));
  }

  Widget _consoleSection(
      BuildContext context, _SettingsSectionSpec section, Widget body) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final config = InputControlConfig.instance;
    return Theme(
        data: theme.copyWith(
            visualDensity: VisualDensity.comfortable,
            listTileTheme: theme.listTileTheme.copyWith(
                minTileHeight: 76,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                titleTextStyle: theme.textTheme.titleMedium
                    ?.copyWith(fontSize: 18, color: c.onSurface),
                subtitleTextStyle: theme.textTheme.bodyMedium
                    ?.copyWith(color: c.onSurfaceVariant),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14))),
            filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(minimumSize: const Size(96, 50))),
            outlinedButtonTheme: OutlinedButtonThemeData(
                style:
                    OutlinedButton.styleFrom(minimumSize: const Size(96, 50)))),
        child: MediaQuery.withClampedTextScaling(
            minScaleFactor:
                MediaQuery.sizeOf(context).width >= 900 ? 1.14 : 1.0,
            child: CustomScrollView(primary: false, slivers: [
              SliverToBoxAdapter(
                  child: Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1080),
                          child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (section.id ==
                                        SettingsSectionIds.appearance)
                                      ListenableBuilder(
                                          listenable: config,
                                          builder: (_, child) => PadSwitchRow(
                                              icon: Icons.gradient,
                                              title: '书架背景跟随漫画封面',
                                              subtitle:
                                                  '仅在手柄界面生效。关闭后使用外观主题配色。',
                                              value: config.coverTint,
                                              onChanged: (v) =>
                                                  config.coverTint = v)),
                                    body,
                                  ]))))),
            ])));
  }
}
