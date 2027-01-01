part of pica_settings;

class LocalFavoritesSettings extends StatefulWidget {
  const LocalFavoritesSettings({super.key});

  @override
  State<LocalFavoritesSettings> createState() => _LocalFavoritesSettingsState();
}

class _LocalFavoritesSettingsState extends State<LocalFavoritesSettings> {
  @override
  Widget build(BuildContext context) {
    final folderNames = LocalFavoritesManager().folderNames;
    final folderIndex = folderNames.indexOf(appdata.settings[51]);
    const pageOptions = ["1", "2", "3", "4", "5", "10", "99"];
    final pageIndex = pageOptions.indexOf(appdata.settings[71]);
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.book),
          title: Text("快速收藏".tl),
          subtitle: Text("长按收藏按钮执行快速收藏".tl),
          trailing: components.Select(
            initialValue: folderIndex >= 0 ? folderIndex : 0,
            onChange: (i) {
              if (i < 0 || i >= folderNames.length) return;
              appdata.settings[51] = folderNames[i];
              appdata.updateSettings();
            },
            values: folderNames,
          ),
        ),
        SelectSettingWithAppdata(
          icon: const Icon(Icons.bookmark_add),
          title: "新收藏添加至".tl,
          options: ["最后".tl, "最前".tl],
          settingsIndex: 53,
        ),
        SelectSettingWithAppdata(
          icon: const Icon(Icons.move_up),
          title: "阅读后移动本地收藏至".tl,
          options: ["无操作".tl, "最后".tl, "最前".tl],
          settingsIndex: 54,
        ),
        SelectSettingWithAppdata(
          icon: const Icon(Icons.touch_app),
          title: "点击漫画时".tl,
          options: ["查看信息".tl, "阅读".tl],
          settingsIndex: 60,
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: Text("下拉更新拉取页数".tl),
          trailing: components.Select(
            initialValue: pageIndex >= 0 ? pageIndex : 0,
            values: pageOptions,
            onChange: (i) {
              if (i < 0 || i >= pageOptions.length) return;
              appdata.settings[71] = pageOptions[i];
              appdata.updateSettings();
            },
            width: 140,
          ),
        ),
        Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom))
      ],
    );
  }
}
