part of pica_settings;

void findUpdate(BuildContext context) {
  AutoUpdater().manualCheckForUpdates();
}

class ProxyController extends StateController {
  bool value = appdata.settings[8] == "0";
  late var controller =
      TextEditingController(text: value ? "" : appdata.settings[8]);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}

void setProxy(BuildContext context) {
  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (dialogContext) {
        return StateBuilder(
            init: ProxyController(),
            dispose: (controller) => controller.dispose(),
            builder: (controller) {
              return fluent.ContentDialog(
                title: Text("设置代理".tl),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    fluent.ListTile(
                      title: Text("使用系统代理".tl),
                      trailing: fluent.ToggleSwitch(
                        checked: controller.value,
                        onChanged: (value) {
                          if (value == true) {
                            controller.controller.text = "";
                          }
                          controller.value = !controller.value;
                          controller.update();
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
                      child: fluent.TextBox(
                        readOnly: controller.value,
                        controller: controller.controller,
                        placeholder: controller.value
                              ? "使用系统代理时无法手动设置".tl
                              : "设置代理, 例如127.0.0.1:7890".tl,
                      ),
                    ),
                    if (!controller.value)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 10, 15, 10),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.info_outline,
                              size: 20,
                            ),
                            Text("  ${"留空表示禁用网络代理".tl}")
                          ],
                        ),
                      ),
                  ],
                ),
                actions: [
                  fluent.FilledButton(
                      onPressed: () {
                        if (controller.value) {
                          appdata.settings[8] = "0";
                          appdata.writeData();
                          setNetworkProxy();
                          Navigator.pop(dialogContext);
                        } else {
                          appdata.settings[8] = controller.controller.text;
                          appdata.writeData();
                          setNetworkProxy();
                          Navigator.pop(dialogContext);
                        }
                      },
                      child: Text("确认".tl)),
                  fluent.Button(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text("取消".tl),
                  )
                ],
              );
            });
      });
    return;
  }
  showDialog(
      context: context,
      builder: (dialogContext) {
        return StateBuilder(
            init: ProxyController(),
            dispose: (controller) => controller.dispose(),
            builder: (controller) {
              return SimpleDialog(
                title: Text("设置代理".tl),
                children: [
                  const SizedBox(
                    width: 400,
                  ),
                  ListTile(
                    title: Text("使用系统代理".tl),
                    trailing: AdaptiveSwitch(
                      value: controller.value,
                      onChanged: (value) {
                        if (value == true) {
                          controller.controller.text = "";
                        }
                        controller.value = !controller.value;
                        controller.update();
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 10, 15, 10),
                    child: TextField(
                      readOnly: controller.value,
                      controller: controller.controller,
                      decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          hintText: controller.value
                              ? "使用系统代理时无法手动设置".tl
                              : "设置代理, 例如127.0.0.1:7890".tl),
                    ),
                  ),
                  if (!controller.value)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 15, 10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.info_outline,
                            size: 20,
                          ),
                          Text("  ${"留空表示禁用网络代理".tl}")
                        ],
                      ),
                    ),
                  Center(
                    child: FilledButton(
                        onPressed: () {
                          if (controller.value) {
                            appdata.settings[8] = "0";
                            appdata.writeData();
                            setNetworkProxy();
                            Navigator.pop(dialogContext);
                          } else {
                            appdata.settings[8] = controller.controller.text;
                            appdata.writeData();
                            setNetworkProxy();
                            Navigator.pop(dialogContext);
                          }
                        },
                        child: Text("确认".tl)),
                  )
                ],
              );
            });
      });
}

void setDownloadFolder() async {
  if (DownloadManager().downloading.isNotEmpty) {
    showToast(message: "请在下载任务完成后进行操作".tl);
    return;
  }

  if (App.isAndroid) {
    var directories = await getExternalStorageDirectories();
    var paths = List<String>.generate(
        directories?.length ?? 0, (index) => directories?[index].path ?? "");
    var havePermission = await const MethodChannel("pica_comic/settings")
        .invokeMethod("files_check");
    final ctx = App.globalContext;
    if (ctx == null || !ctx.mounted) return;
    showDialog(
        context: ctx,
        builder: (context) => SetDownloadFolderDialog(
              paths: paths,
              haveManageFilesPermission: havePermission == true,
            ));
  } else {
    final ctx = App.globalContext;
    if (ctx == null || !ctx.mounted) return;
    showDialog(
        context: ctx,
        builder: (context) => const SetDownloadFolderDialog());
  }
}

class SetDownloadFolderDialog extends StatefulWidget {
  const SetDownloadFolderDialog(
      {this.paths, this.haveManageFilesPermission = false, Key? key})
      : super(key: key);
  final List<String>? paths;
  final bool haveManageFilesPermission;

  @override
  State<SetDownloadFolderDialog> createState() =>
      _SetDownloadFolderDialogState();
}

class _SetDownloadFolderDialogState extends State<SetDownloadFolderDialog> {
  final controller = TextEditingController();
  String current = appdata.settings[22];
  bool transform = true;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (App.isFluent) {
      return fluent.ContentDialog(
        title: Text("设置下载目录".tl),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                child: fluent.InfoLabel(
                  label: "路径".tl,
                  child: fluent.TextBox(
                    controller: controller,
                    placeholder: "为空表示使用App数据目录".tl,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                child: fluent.Checkbox(
                  checked: transform,
                  onChanged: (b) => setState(() {
                    transform = b ?? transform;
                  }),
                  content: Text("转移数据".tl),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.info_outline,
                      size: 18,
                    ),
                    const SizedBox(
                      width: 4,
                    ),
                    Expanded(
                      child: SizedBox(
                        child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                      ),
                    )
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                child: Text("${"现在的路径为".tl}: ${DownloadManager().path}"),
              )
            ],
          ),
        ),
        actions: [
          fluent.Button(
            onPressed: () => Navigator.pop(context),
            child: Text("取消".tl),
          ),
          fluent.FilledButton(
            onPressed: () async {
              final nextPath = controller.text;
              if (nextPath == appdata.settings[22]) return;
              var directory = Directory(nextPath);
              if (directory.existsSync() || nextPath == "") {
                final oldPath = appdata.settings[22];
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                final String res;
                try {
                  res = await downloadManager.updatePath(nextPath,
                      transform: transform);
                } catch (e) {
                  appdata.settings[22] = oldPath;
                  showToast(message: e.toString());
                  return;
                }
                if (res == "ok") {
                  appdata.settings[22] = nextPath;
                  appdata.updateSettings();
                  hideAllMessages();
                  if (mounted && context.mounted) {
                    context.pop();
                  }
                  showToast(message: "更新成功".tl);
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                showToast(message: "目录不存在".tl);
              }
            },
            child: Text("提交".tl),
          ),
        ],
      );
    }
    return ContentDialog(
      title: "设置下载目录".tl,
      content: SizedBox(
        width: 400,
        child: (App.isDesktop || widget.haveManageFilesPermission)
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 16, 0, 8),
                    child: TextField(
                      controller: controller,
                      decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          labelText: "路径".tl,
                          hintText: "为空表示使用App数据目录".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
                    child: CheckboxListTile(
                      value: transform,
                      onChanged: (b) => setState(() {
                        transform = b!;
                      }),
                      title: Text("转移数据".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          size: 18,
                        ),
                        const SizedBox(
                          width: 4,
                        ),
                        Expanded(
                          child: SizedBox(
                            child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                          ),
                        )
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                    child: Text("${"现在的路径为".tl}: ${DownloadManager().path}"),
                  )
                ],
              )
            : RadioGroup<String>(
                groupValue: current,
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      current = value;
                    });
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RadioListTile<String>(
                      title: Text("App数据目录".tl),
                      value: "",
                    ),
                    for (int i = 0; i < widget.paths!.length; i++)
                      RadioListTile<String>(
                        title: Text(widget.paths![i]),
                        value: widget.paths![i],
                      ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: ListTile(
                      title: Text("允许储存权限".tl),
                      subtitle: Text("需要储存权限以选取任意目录".tl),
                      onTap: () {
                        const MethodChannel("pica_comic/settings")
                            .invokeMethod("files");
                        if (context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: CheckboxListTile(
                      value: transform,
                      onChanged: (b) => setState(() {
                        transform = b!;
                      }),
                      title: Text("转移数据".tl),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.info_outline,
                          size: 18,
                        ),
                        const SizedBox(
                          width: 2,
                        ),
                        Expanded(
                          child: SizedBox(
                            child: Text("如需还原之前的下载, 将路径填写为下载数据的位置, 并取消勾选转移数据".tl),
                          ),
                        )
                      ],
                    ),
                  ),
                ],
                ),
              ),
      ),
      actions: [
        FilledButton(
          onPressed: () async {
            if (App.isDesktop || widget.haveManageFilesPermission) {
              final nextPath = controller.text;
              if (nextPath == appdata.settings[22]) return;
              var directory = Directory(nextPath);
              if (directory.existsSync() || nextPath == "") {
                final oldPath = appdata.settings[22];
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                final String res;
                try {
                  res = await downloadManager.updatePath(nextPath,
                      transform: transform);
                } catch (e) {
                  appdata.settings[22] = oldPath;
                  showToast(message: e.toString());
                  return;
                }
                if (res == "ok") {
                  appdata.settings[22] = nextPath;
                  appdata.updateSettings();
                  hideAllMessages();
                  if (mounted && context.mounted) {
                    context.pop();
                  }
                  showToast(message: "更新成功".tl);
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                showToast(message: "目录不存在".tl);
              }
            } else {
              if (appdata.settings[22] != current) {
                final oldPath = appdata.settings[22];
                final nextPath = current;
                if (transform) {
                  showToast(message: "正在复制文件".tl);
                  await Future.delayed(const Duration(milliseconds: 200));
                }
                final res = await downloadManager.updatePath(nextPath,
                    transform: transform);
                if (res == "ok") {
                  appdata.settings[22] = nextPath;
                  appdata.updateSettings();
                  if (mounted && context.mounted) {
                    Navigator.pop(context);
                  }
                  showToast(message: "更新成功".tl);
                } else {
                  appdata.settings[22] = oldPath;
                  showToast(message: res);
                }
              } else {
                if (context.mounted) {
                  Navigator.pop(context);
                }
              }
            }
          },
          child: Text("确认".tl),
        ),
      ],
    );
  }
}

void setExplorePages(BuildContext context) {
  final ctx = App.globalContext ?? context;
  showPopUpWidget(ctx, const SetExplorePages());
}

class SetExplorePages extends StatefulWidget {
  const SetExplorePages({Key? key}) : super(key: key);

  @override
  State<SetExplorePages> createState() => _SetExplorePagesState();
}

class _SetExplorePagesState extends State<SetExplorePages> {
  late List<String> _pages;
  var scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _pages = appdata.appSettings.explorePages
        .where((e) => e.trim().isNotEmpty)
        .toSet()
        .toList();
  }

  bool _changed = false;

  void _savePages() {
    _changed = true;
    appdata.appSettings.explorePages = List<String>.from(_pages);
    appdata.updateSettings();
  }

  @override
  void dispose() {
    scrollController.dispose();
    if (_changed) {
      Future.microtask(() {
        MyApp.updater?.call();
      });
    }
    super.dispose();
  }

  Widget buildItem(String i, int index, Set<String> allSet) {
    final displayTitle = allSet.contains(i) ? i.tl : "(无效) ${i.tl}";
    final dragHandle = ReorderableDragStartListener(
      index: index,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          App.isFluent ? fluent.FluentIcons.drag_object : Icons.drag_handle,
        ),
      ),
    );
    if (App.isFluent) {
      Widget removeButton = Padding(
        padding: const EdgeInsets.only(right: 4),
        child: fluent.IconButton(
          onPressed: () {
            setState(() {
              _pages.removeAt(index);
            });
            _savePages();
          },
          icon: const Icon(fluent.FluentIcons.delete),
        ),
      );

      return fluent.ListTile(
        title: Text(displayTitle),
        key: ValueKey('sep_$i'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            removeButton,
            dragHandle,
          ],
        ),
      );
    }
    Widget removeButton = Padding(
      padding: const EdgeInsets.only(right: 4),
      child: IconButton(
        tooltip: "移除".tl,
        onPressed: () {
          setState(() {
            _pages.removeAt(index);
          });
          _savePages();
        },
        icon: const Icon(Icons.delete_outline),
      ),
    );

    return ListTile(
      title: Text(displayTitle),
      key: ValueKey('sep_$i'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          removeButton,
          dragHandle,
        ],
      ),
    );
  }

  Widget buildNotShowPageSelector(String i, BuildContext context) {
    if (App.isFluent) {
      var widget = fluent.ListTile(title: Text(i.tl), key: Key(i));
      return InkWell(
        child: widget,
        onTap: () {
          App.back(context);
          setState(() {
            _pages.add(i);
          });
          _savePages();
        },
      );
    }
    var widget = ListTile(title: Text(i.tl), key: Key(i));
    return InkWell(
      child: widget,
      onTap: () {
        App.back(context);
        setState(() {
          _pages.add(i);
        });
        _savePages();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    var notShowPages = <String>[];
    var allPages = <String>[];
    for (var source in ComicSource.sources) {
      for (var page in source.explorePages) {
        allPages.add(page.title);
      }
    }
    final allSet = allPages.toSet();
    for (var i in allPages) {
      if (!_pages.contains(i)) {
        notShowPages.add(i);
      }
    }
    final hasInvalid = _pages.any((e) => !allSet.contains(e));

    var view = ReorderableListView.builder(
      scrollController: scrollController,
      buildDefaultDragHandles: false,
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + 24,
      ),
      itemCount: _pages.length,
      onReorderItem: (oldIndex, newIndex) {
        setState(() {
          final item = _pages.removeAt(oldIndex);
          _pages.insert(newIndex, item);
        });
        _savePages();
      },
      itemBuilder: (context, index) => buildItem(_pages[index], index, allSet),
    );
    return PopUpWidgetScaffold(
      title: "探索页面".tl,
      tailing: [
        if (hasInvalid)
          Tooltip(
            message: "清理失效项".tl,
            child: IconButton(
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: () {
                setState(() {
                  _pages.removeWhere((e) => !allSet.contains(e));
                });
                _savePages();
              },
            ),
          ),
        if (notShowPages.isNotEmpty)
          IconButton(
            onPressed: () {
              if (App.isFluent) {
                fluent.showDialog(
                  context: context,
                  builder: (context) {
                    return fluent.ContentDialog(
                      title: const Text("Add"),
                      content: SizedBox(
                        height: 300,
                        child: ListView(
                          children: notShowPages
                              .map((e) => buildNotShowPageSelector(e, context))
                              .toList(),
                        ),
                      ),
                      actions: [
                        fluent.Button(
                          onPressed: () => App.back(context),
                          child: Text("取消".tl),
                        )
                      ],
                    );
                  },
                );
                return;
              }
              showDialog(
                context: context,
                builder: (context) {
                  return SimpleDialog(
                    title: const Text("Add"),
                    children: notShowPages
                        .map((e) => buildNotShowPageSelector(e, context))
                        .toList(),
                  );
                },
              );
            },
            icon: const Icon(Icons.add),
          )
      ],
      body: view,
    );
  }
}

void clearUserData(BuildContext context) {
  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (context) => fluent.ContentDialog(
        title: Text("警告".tl),
        content: Text("此操作无法撤销, 是否继续?".tl),
        actions: [
          fluent.Button(
              onPressed: () => App.globalBack(), child: Text("取消".tl)),
          fluent.FilledButton(
              onPressed: () async {
                await clearAppdata();
                App.offAll(() => const WelcomePage());
                MyApp.updater?.call();
              },
              child: Text("继续".tl)),
        ],
      ),
    );
    return;
  }
  showDialog(
      context: context,
      builder: (context) => ContentDialog(
            title: "警告".tl,
            content: Text("此操作无法撤销, 是否继续?".tl).paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.filled(
                  onPressed: () async {
                    await clearAppdata();
                    App.offAll(() => const WelcomePage());
                    MyApp.updater?.call();
                  },
                  child: Text("继续".tl)),
            ],
          ));
}

void exportDataSetting(BuildContext context) {
  final outerContext = context;
  void export(bool includeDownloads) async {
    final hostContext = outerContext.mounted ? outerContext : App.globalContext;
    if (hostContext == null) return;
    var dialog = showLoadingDialog(hostContext, allowCancel: false);
    bool res = false;
    try {
      res = await runExportData(includeDownloads);
    } catch (e) {
      showToast(message: e.toString());
    } finally {
      dialog.close();
    }
    showToast(message: res ? "成功导出".tl : "导出失败".tl);
  }

  if (App.isFluent) {
    fluent.showDialog(
        context: context,
        builder: (dialogContext) => fluent.ContentDialog(
              title: Text("导出用户数据".tl),
              content: Text("将导出设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据".tl),
              actions: [
                fluent.Button(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text("取消".tl)),
                fluent.Button(
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      export(false);
                    },
                    child: Text("导出不含下载的数据".tl)),
                fluent.FilledButton(
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      export(true);
                    },
                    child: Text("导出所有数据".tl))
              ],
            ));
    return;
  }

  showDialog(
      context: context,
      builder: (dialogContext) => ContentDialog(
            title: "导出用户数据".tl,
            content: Text("将导出设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据".tl).paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.text(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    export(false);
                  },
                  child: Text("导出不含下载的数据".tl)),
              Button.filled(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    export(true);
                  },
                  child: Text("导出所有数据".tl))
            ],
          ));
}

void importDataSetting(BuildContext context) {
  final outerContext = context;
  showDialog(
      context: context,
      builder: (dialogContext) => ContentDialog(
            title: "导入用户数据".tl,
            content: Text("${"将导入设置, 账号, 历史记录, 下载内容, 本地收藏, 本地漫画文件夹, 漫画评论, 章节评论等数据, 现在的所有数据将会被覆盖".tl}"
                "\n${"如果导入的数据中包含下载数据, 则当前的下载数据也将被覆盖".tl}").paddingHorizontal(16).paddingVertical(8),
            actions: [
              Button.filled(
                  onPressed: () async {
                    Navigator.of(dialogContext).pop();
                    final hostContext =
                        outerContext.mounted ? outerContext : App.globalContext;
                    if (hostContext == null) return;
                    var dialog = showLoadingDialog(hostContext, allowCancel: false);
                    bool v = false;
                    try {
                      v = await importData();
                    } catch (e) {
                      showToast(message: e.toString());
                    } finally {
                      dialog.close();
                    }
                    showToast(message: v ? "成功导入".tl : "导入失败".tl);
                  },
                  child: Text("继续".tl))
            ],
          ));
}

void syncDataSettings(BuildContext context) {
  if (App.isFluent) {
    fluent.showDialog(
      context: context,
      builder: (_) => const _SyncDataDialog(isFluent: true),
    );
    return;
  }
  showDialog(
    context: context,
    useSafeArea: false,
    builder: (_) => const _SyncDataDialog(isFluent: false),
  );
}

class _SyncDataDialog extends StatefulWidget {
  const _SyncDataDialog({required this.isFluent});

  final bool isFluent;

  @override
  State<_SyncDataDialog> createState() => _SyncDataDialogState();
}

class _SyncDataDialogState extends State<_SyncDataDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _pwdController;
  late final TextEditingController _pathController;
  late final TextEditingController _disableSyncController;
  late bool _autoSync;
  bool _upload = true;
  bool _isTesting = false;
  late final int _configCount;

  @override
  void initState() {
    super.initState();
    final configs = ["", "", "", ""];
    if (appdata.settings[45] != "") {
      final parts = appdata.settings[45].split(';');
      for (int i = 0; i < 4 && i < parts.length; i++) {
        configs[i] = parts[i];
      }
    }
    _configCount = configs.length;
    _urlController = TextEditingController(text: configs[0]);
    _usernameController = TextEditingController(text: configs[1]);
    _pwdController = TextEditingController(text: configs[2]);
    _pathController = TextEditingController(text: configs[3]);
    _disableSyncController = TextEditingController(text: appdata.settings[100]);
    _autoSync = appdata.implicitData[15] == '1';
  }

  @override
  void dispose() {
    _urlController.dispose();
    _usernameController.dispose();
    _pwdController.dispose();
    _pathController.dispose();
    _disableSyncController.dispose();
    super.dispose();
  }

  void _saveConfig() {
    appdata.settings[45] =
        "${_urlController.text};${_usernameController.text};${_pwdController.text};${_pathController.text}";
    appdata.settings[100] = _disableSyncController.text;
    appdata.updateSettings();
  }

  Future<void> _submit() async {
    final url = _urlController.text;
    final username = _usernameController.text;
    final pwd = _pwdController.text;
    final path = _pathController.text;

    if (url.trim().isEmpty && username.trim().isEmpty && pwd.trim().isEmpty) {
      appdata.settings[45] = ";;;";
      appdata.implicitData[15] = '0';
      appdata.writeImplicitData();
      appdata.updateSettings();
      if (mounted) Navigator.pop(context);
      return;
    }

    if (url.contains(';') ||
        username.contains(';') ||
        pwd.contains(';') ||
        path.contains(';')) {
      showToast(message: "WebDAV 配置项不能包含分号 ';'".tl);
      return;
    }

    _saveConfig();
    appdata.implicitData[15] = _autoSync ? '1' : '0';
    appdata.writeImplicitData();

    if (!_autoSync) {
      if (mounted) Navigator.pop(context);
      return;
    }

    setState(() {
      _isTesting = true;
    });
    final configStr = "$url;$username;$pwd;$path";
    bool res = false;
    try {
      res = _upload
          ? await Webdav.uploadData(configStr)
          : await Webdav.downloadData(configStr);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isTesting = false;
      });
      showToast(message: e.toString());
      return;
    }
    if (!mounted) return;
    if (!res) {
      setState(() {
        _isTesting = false;
      });
      showToast(message: "Failed to sync data");
    } else {
      Navigator.pop(context);
    }
  }

  void _showSkipHelp() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text("跳过同步字段".tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("同步数据时跳过某些设置字段，这意味着这些字段不会被上传/覆盖。".tl),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isFluent) {
      return fluent.ContentDialog(
        title: const Text("Webdav"),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              fluent.TextBox(
                  controller: _urlController,
                  placeholder: "A valid WebDav directory URL",
                  prefix: const Padding(
                    padding: EdgeInsets.only(left: 8.0),
                    child: Text("URL"),
                  )),
              const SizedBox(height: 8),
              fluent.TextBox(
                  controller: _usernameController,
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: Text("用户名".tl),
                  )),
              const SizedBox(height: 8),
              fluent.TextBox(
                  controller: _pwdController,
                  obscureText: true,
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: Text("密码".tl),
                  )),
              const SizedBox(height: 8),
              fluent.TextBox(
                  controller: _pathController,
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: Text("储存路径".tl),
                  ),
                  placeholder: "请确保路径存在".tl),
              const SizedBox(height: 8),
              fluent.TextBox(
                  controller: _disableSyncController,
                  prefix: Padding(
                    padding: const EdgeInsets.only(left: 8.0),
                    child: Text("跳过同步字段(可选)".tl),
                  ),
                  placeholder: "field0, field1, field2, ...",
                  suffix: IconButton(
                    icon: const Icon(Icons.help_outline, size: 16),
                    onPressed: _showSkipHelp,
                  )),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.sync, size: 20),
                  const SizedBox(width: 8),
                  Text("自动同步数据".tl),
                  const Spacer(),
                  fluent.ToggleSwitch(
                    checked: _autoSync,
                    onChanged: (v) {
                      setState(() {
                        _autoSync = v;
                      });
                      appdata.implicitData[15] = v ? '1' : '0';
                      appdata.writeImplicitData();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text("操作:".tl),
                  const SizedBox(width: 8),
                  fluent.RadioButton(
                      checked: _upload,
                      content: Text("上传数据".tl),
                      onChanged: (i) => setState(() => _upload = true)),
                  const SizedBox(width: 16),
                  fluent.RadioButton(
                      checked: !_upload,
                      content: Text("下载数据".tl),
                      onChanged: (i) => setState(() => _upload = false)),
                ],
              ),
              const SizedBox(height: 8),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: _autoSync
                    ? Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: fluent.FluentTheme.of(context)
                              .accentColor
                              .lightest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text("操作成功后，应用将自动与服务器同步数据。".tl),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.info_outline, size: 20),
                    const SizedBox(width: 4),
                    if (_configCount == 4)
                      Text("将URL留空以禁用同步".tl)
                    else
                      Text("已禁用".tl)
                  ],
                ),
              )
            ],
          ),
        ),
        actions: [
          fluent.FilledButton(
            onPressed: _isTesting ? null : _submit,
            child: _isTesting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ))
                : Text("继续".tl),
          ),
          fluent.Button(
            onPressed: () => Navigator.pop(context),
            child: Text("取消".tl),
          )
        ],
      ).paddingHorizontal(12);
    }

    return ContentDialog(
      title: "Webdav",
      content: SingleChildScrollView(
        child: Column(
          children: [
            TextField(
                controller: _urlController,
                decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    label: const Text("URL"),
                    hintText: "A valid WebDav directory URL".tl)),
            const SizedBox(height: 8),
            TextField(
                controller: _usernameController,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  label: Text("用户名".tl),
                )),
            const SizedBox(height: 8),
            TextField(
                controller: _pwdController,
                obscureText: true,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  label: Text("密码".tl),
                )),
            const SizedBox(height: 8),
            TextField(
                controller: _pathController,
                decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    label: Text("储存路径".tl),
                    hintText: "请确保路径存在".tl)),
            const SizedBox(height: 8),
            TextField(
                controller: _disableSyncController,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  label: Text("跳过同步字段(可选)".tl),
                  hintText: "field0, field1, field2, ...",
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.help_outline),
                    onPressed: _showSkipHelp,
                  ),
                )),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.sync),
              title: Text("自动同步数据".tl),
              contentPadding: EdgeInsets.zero,
              trailing: AdaptiveSwitch(
                value: _autoSync,
                onChanged: (v) {
                  setState(() {
                    _autoSync = v;
                  });
                  appdata.implicitData[15] = v ? '1' : '0';
                  appdata.writeImplicitData();
                },
              ),
            ),
            const SizedBox(height: 8),
            RadioGroup<bool>(
              groupValue: _upload,
              onChanged: (v) {
                if (v != null) {
                  setState(() => _upload = v);
                }
              },
              child: Row(
                children: [
                  Text("操作:".tl),
                  const Radio<bool>(value: true),
                  Text("上传数据".tl),
                  const Radio<bool>(value: false),
                  Text("下载数据".tl),
                ],
              ),
            ),
            const SizedBox(height: 8),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              child: _autoSync
                  ? Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text("操作成功后，应用将自动与服务器同步数据。".tl),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(height: 8),
            Center(
              child: FilledButton(
                onPressed: _isTesting ? null : _submit,
                child: _isTesting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ))
                    : Text("继续".tl),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.info_outline, size: 20),
                  const SizedBox(width: 4),
                  if (_configCount == 4)
                    Text("将URL留空以禁用同步".tl)
                  else
                    Text("已禁用".tl)
                ],
              ),
            )
          ],
        ).paddingHorizontal(12),
      ),
    );
  }
}

void setCacheLimit() {
  final ctx = App.globalContext;
  if (ctx == null) return;
  if (App.isFluent) {
    fluent.showDialog(
      context: ctx,
      builder: (_) => const _CacheLimitDialog(isFluent: true),
    );
    return;
  }
  showDialog(
    context: ctx,
    useSafeArea: false,
    builder: (_) => const _CacheLimitDialog(isFluent: false),
  );
}

class _CacheLimitDialog extends StatefulWidget {
  const _CacheLimitDialog({required this.isFluent});

  final bool isFluent;

  @override
  State<_CacheLimitDialog> createState() => _CacheLimitDialogState();
}

class _CacheLimitDialogState extends State<_CacheLimitDialog> {
  static const int _minSize = 16;
  late int _size;
  bool _isValid = true;
  late final FocusNode _focusNode;
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _size = appdata.appSettings.cacheLimit;
    _isValid = _size >= _minSize;
    _focusNode = FocusNode();
    _controller = TextEditingController(text: _size.toString());
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_size < _minSize) {
      setState(() {
        _isValid = false;
      });
      return;
    }
    appdata.appSettings.cacheLimit = _size;
    appdata.writeData();
    CacheManager().setLimitSize(_size);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isFluent) {
      return fluent.ContentDialog(
        title: Text("设置缓存限制".tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            fluent.InfoLabel(
              label: "缓存大小".tl,
              child: fluent.TextBox(
                focusNode: _focusNode,
                autofocus: true,
                controller: _controller,
                keyboardType: TextInputType.number,
                onChanged: (s) {
                  final parsed = int.tryParse(s.trim());
                  setState(() {
                    _size = parsed ?? 0;
                    _isValid = parsed != null && parsed >= _minSize;
                  });
                },
                suffix: const Text("MB"),
                placeholder: _isValid ? null : "${"不能小于".tl} $_minSize MB",
                foregroundDecoration: _isValid
                    ? null
                    : WidgetStateProperty.all(BoxDecoration(
                        border: Border.all(color: Colors.red),
                      )),
              ),
            ).paddingHorizontal(16),
          ],
        ),
        actions: [
          fluent.Button(
            onPressed: () => Navigator.pop(context),
            child: Text("取消".tl),
          ),
          fluent.FilledButton(
            onPressed: _confirm,
            child: Text("确认".tl),
          ),
        ],
      );
    }
    return ContentDialog(
      title: "设置缓存限制".tl,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            focusNode: _focusNode,
            autofocus: true,
            controller: _controller,
            keyboardType: TextInputType.number,
            onChanged: (s) {
              final parsed = int.tryParse(s.trim());
              setState(() {
                _size = parsed ?? 0;
                _isValid = parsed != null && parsed >= _minSize;
              });
            },
            decoration: InputDecoration(
              border: OutlineInputBorder(
                borderSide:
                    BorderSide(color: _isValid ? Colors.grey : Colors.red),
              ),
              suffix: const Text("MB"),
              errorText: _isValid ? null : "${"不能小于".tl} $_minSize MB",
            ),
          ).paddingHorizontal(16),
        ],
      ),
      actions: [
        Button.filled(
          onPressed: _confirm,
          child: Text("确认".tl),
        ),
      ],
    );
  }
}
