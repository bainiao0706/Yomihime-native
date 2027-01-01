part of pica_settings;

class EhSettings extends StatefulWidget {
  const EhSettings(this.popUp, {Key? key}) : super(key: key);
  final bool popUp;

  @override
  State<EhSettings> createState() => _EhSettingsState();
}

class _EhSettingsState extends State<EhSettings> {
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const ListTile(
          title: Text("E-Hentai"),
        ),
        ListTile(
          leading: const Icon(Icons.dns),
          title: Text("画廊站点".tl),
          trailing: components.Select(
            initialValue: (int.tryParse(appdata.settings[20]) ?? 0).clamp(0, 1),
            width: 150,
            values: const [
              "e-hentai.org",
              "exhentai.org",
            ],
            onChange: (i) {
              appdata.settings[20] = i.toString();
              appdata.updateSettings();
            },
          ),
          //onTap: () => setEhDomain(context),
        ),
        ListTile(
          leading: const Icon(Icons.image),
          title: Text("优先加载原图".tl),
          subtitle: Text("可能导致加载失败".tl),
          trailing: AdaptiveSwitch(
            value: appdata.settings[29] == "1",
            onChanged: (b) {
              setState(() {
                appdata.settings[29] = b ? "1" : "0";
              });
              appdata.updateSettings();
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.notifications_off_outlined),
          title: Text("忽略警告".tl),
          trailing: AdaptiveSwitch(
            value: appdata.settings[47] == "1",
            onChanged: (b) {
              setState(() {
                appdata.settings[47] = b ? "1" : "0";
              });
              appdata.updateSettings();
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.notes),
          title: Text("优先显示副标题".tl),
          subtitle: Text("适用于已下载的画廊".tl),
          trailing: AdaptiveSwitch(
            value: appdata.settings[78] == "1",
            onChanged: (b) {
              setState(() {
                appdata.settings[78] = b ? "1" : "0";
              });
              appdata.updateSettings();
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.request_page_rounded),
          title: Text("配置文件".tl),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => App.to(context, () => const EhProfileSelectPage()),
        )
      ],
    );
  }
}

class EhProfileSelectPage extends StatefulWidget {
  const EhProfileSelectPage({super.key});

  @override
  State<EhProfileSelectPage> createState() => _EhProfileSelectPageState();
}

class _EhProfileSelectPageState extends State<EhProfileSelectPage> {
  bool loading = true;

  Map<String, String>? profiles;

  String? error;

  @override
  void initState() {
    super.initState();
    loadData();
  }

  void loadData() async {
    if (!loading && mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    var res = await EhNetwork().getProfiles();
    if (!mounted) return;
    if (res.error) {
      setState(() {
        loading = false;
        error = res.errorMessageWithoutNull;
      });
    } else {
      setState(() {
        loading = false;
        profiles = res.data;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Profile"),
        actions: [
          IconButton(
            onPressed: loading ? null : loadData,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: loading
          ? const Center(
              child: CircularProgressIndicator(),
            )
          : error != null
              ? Center(child: Text(error!))
              : profiles == null
                  ? const Center(child: Text("Unknown Error"))
                  : buildBody(),
    );
  }

  Widget buildBody() {
    final map = <String, String>{...?profiles, "": "Do not modify"};
    final keys = map.keys.toList()..sort();
    return RadioGroup<String>(
      groupValue: appdata.settings[75],
      onChanged: (value) async {
        if (value == null) return;
        setState(() {
          appdata.settings[75] = value;
        });
        appdata.updateSettings();
      },
      child: ListView.builder(
        itemCount: keys.length,
        itemBuilder: (context, index) {
          var key = keys[index];
          var value = map[key] ?? '';
          return RadioListTile<String>(
            title: Text(value),
            value: key,
          );
        },
      ),
    );
  }
}
