# Yomihime `.hime` 插件零基础开发指南（v1）

本指南面向零基础插件开发者，带你从零完成第一个 Yomihime `.hime` 拓展插件（背景主题、多语言包、持久化阅读计时器页面与受限脚本），并掌握打包、解锁实验性功能、导入预览、调试恢复、升级回滚与卸载的全流程。

规范与 Schema 参考：

- [manifest.schema.json](./hime/manifest.schema.json)（Draft 2020-12）
- [page.schema.json](./hime/page.schema.json)（Draft 2020-12）
- [权限模型与扩展点规范](./hime/PERMISSIONS_AND_EXTENSION_POINTS.md)

---

## 一、先分清：`.hime` 拓展插件 vs 漫画源（APK/JAR）

Yomihime 将「界面与轻量化拓展插件」和「漫画源扩展」彻底隔离：

| 维度 | `.hime` 拓展插件（本指南） | 漫画源扩展（APK / JAR） |
| :--- | :--- | :--- |
| 定位 | 主题背景、语言包、声明式工具页面、轻量受限逻辑 | 图源解析、目录/章节/图片抓取与网络请求 |
| 运行位置 | Flutter 宿主内的受限沙箱 | 独立的 JVM 插件运行时 |
| 文件格式 | ZIP 重命名为 `.hime`，根目录含 `manifest.json` | 编译打包的 APK / JAR |
| 能否访问网络 | **禁止** | 允许（由后端运行时统一管控与限速） |
| 能否读写任意文件/DB | **禁止**（仅限独立键值存储） | 不允许直接操作宿主 UI / 应用锁 |
| 能否调用外部下载器（如 `IDMan.exe`） | **禁止** | **禁止** |
| 能否动态执行 Dart / DLL / 进程 | **禁止** | 不适用于 Flutter 宿主 |

> **安全边界提示**：`.hime` 插件仅保存在本机设备实验性功能中，不会随备份自动导出或自动启用；主题与背景不会覆盖应用锁界面。

### 包与资源硬限制速查

- 压缩后 `.hime` 包体积：`<= 20 MiB`
- 解压后总体积：`<= 64 MiB`
- 归档条目总数：`<= 256`
- 单个文件解压体积：`<= 10 MiB`
- 图片分辨率：`<= 4096 × 4096`
- 路径安全：禁止符号链接、禁止 `..`、禁止绝对路径与反斜杠、禁止大小写不敏感重名文件
- 目录结构：根目录必须直接包含 `manifest.json`，**禁止套外层目录**

---

## 二、第 1 步：建立目录结构

在本地工作区新建一个插件源目录（例如 `my_first_plugin/`），内部结构如下：

```text
my_first_plugin/
├── manifest.json            # 必填，必须位于最终 .hime 压缩包的根目录
├── assets/
│   └── night.png            # 可选：背景图（<= 4096x4096，<= 10 MiB）
├── locales/
│   └── zh-HK.json           # 可选：语言包词典
├── pages/
│   └── timer.json           # 可选：声明式页面
└── scripts/
    └── timer_logic.json     # 可选：hime-script/1 受限脚本
```

> **重要提醒**：`my_first_plugin/` 只是你开发时用的文件夹名。打包成 `.hime` 时，要把**里面的内容**压到压缩包根目录，而不是把 `my_first_plugin/` 这一层文件夹本身压进去。

---

## 三、第 2 步：填写 `manifest.json`

`manifest.json` 描述插件的身份、版本、声明权限与入口文件。字段必须符合 [manifest.schema.json](./hime/manifest.schema.json)。

### 2.1 最小 `manifest.json` 示例

下面是最简合法的 `manifest.json`：

```json
{
  "id": "example.hello_hime",
  "name": "你好 Yomihime",
  "publisher": "example-dev",
  "version": "1.0.0",
  "apiVersion": 1
}
```

必填字段说明：

- `id`：匹配 `^[a-z0-9]+(\.[a-z0-9_-]+)+$`，至少包含一个 `.`，全部小写字母/数字/`_`/`-`。
- `name`：非空显示名称。
- `publisher`：发布者名称字符串。
- `version`：语义化版本号 `x.y.z`（如 `1.0.0`）。
- `apiVersion`：固定为整数 `1`。

### 2.2 完整 `manifest.json` 示例

下面是一个同时启用主题、语言包、声明式页面、存储、事件读取、白名单跳转与受限脚本的完整 `manifest.json`：

```json
{
  "id": "example.full_showcase",
  "name": "完整示例插件",
  "publisher": "yomihime-docs",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "演示 .hime v1 全部受支持权限与扩展点的完整清单。",
  "permissions": [
    "theme.write",
    "i18n.extend",
    "page.register",
    "storage.local",
    "events.read",
    "nav.open",
    "script.run"
  ],
  "theme": {
    "background": "assets/night.png",
    "opacity": 0.18,
    "accentColor": "#7E57C2",
    "fontFamily": null
  },
  "locales": {
    "zh_HK": {
      "file": "locales/zh-HK.json",
      "name": "繁體中文（香港）",
      "fallback": "zh_TW",
      "rtl": false,
      "fontFamily": null
    }
  },
  "pages": [
    {
      "id": "timer",
      "title": "阅读计时器",
      "icon": "timer",
      "file": "pages/timer.json"
    }
  ],
  "scripts": [
    {
      "id": "logic",
      "file": "scripts/timer_logic.json",
      "entry": "hime-script/1"
    }
  ]
}
```

---

## 四、第 3 步：制作背景与主题插件（`night_study_bg`）

背景主题插件只需要声明 `theme.write` 权限，并准备一张分辨率不超过 `4096 × 4096`、文件大小不超过 `10 MiB` 的图片放到 `assets/night.png`。

目录结构：

```text
night_study_bg/
├── manifest.json
└── assets/
    └── night.png
```

示例 `night_study_bg/manifest.json`：

```json
{
  "id": "sample.night_study_bg",
  "name": "夜间自习室背景",
  "publisher": "yomihime-docs",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "柔和紫色强调色与低透明度夜间学习背景，仅在应用锁解锁后生效。",
  "permissions": [
    "theme.write"
  ],
  "theme": {
    "background": "assets/night.png",
    "opacity": 0.18,
    "accentColor": "#7E57C2",
    "fontFamily": null
  }
}
```

字段说明：

- `background`：包内相对路径图片，设为 `null` 或省略表示只修改颜色/字体。
- `opacity`：背景透明度，范围 `0.0` ~ `1.0`（推荐 `0.12` ~ `0.25`，避免影响文字可读性）。
- `accentColor`：十六进制强调色 `#RRGGBB` 或 `#AARRGGBB`。
- `fontFamily`：字体名称或 `null`（跟随宿主默认字体）。
- 应用锁安全：无论 `opacity` 如何设置，插件背景与主题都不会覆盖或穿透应用锁界面。

---

## 五、第 4 步：制作语言包插件（`zh_hk_locale`）

语言包插件声明 `i18n.extend` 权限。`locales` 的值支持**简写字符串**或**完整对象**两种格式。

### 4.1 简写形式 `manifest.json`

当只需要指定词典文件路径时，可直接使用简写字符串：

```json
{
  "id": "sample.zh_hk_locale_min",
  "name": "香港繁體語言包（簡寫）",
  "publisher": "yomihime-docs",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "使用简写路径注册繁体中文（香港）词典。",
  "permissions": [
    "i18n.extend"
  ],
  "locales": {
    "zh_HK": "locales/zh-HK.json"
  }
}
```

### 4.2 完整对象形式 `manifest.json`（含回退、RTL、字体）

需要控制语言显示名、缺词回退链（`fallback`）、从右到左排版（`rtl`）或字体时，使用对象形式：

```json
{
  "id": "sample.zh_hk_locale",
  "name": "香港繁體語言包",
  "publisher": "yomihime-docs",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "提供香港繁體常用詞條，缺失詞條自動回退至 zh_TW。",
  "permissions": [
    "i18n.extend"
  ],
  "locales": {
    "zh_HK": {
      "file": "locales/zh-HK.json",
      "name": "繁體中文（香港）",
      "fallback": "zh_TW",
      "rtl": false,
      "fontFamily": null
    }
  }
}
```

### 4.3 词典文件 `locales/zh-HK.json` 与占位符规则

Yomihime 宿主 `frontend_flutter/assets/translation.json` 使用 `@参数名` 作为占位符（例如 `@c`）。翻译时必须**原样保留占位符**，否则动态数字或文本将无法正确替换：

```json
{
  "下载管理器": "下載管理員",
  "保存": "儲存",
  "打开日志": "開啟日誌",
  "已选择 @c 本漫画": "已揀選 @c 本漫畫",
  "使用配置文件": "使用設定檔",
  "新建收藏夹": "新增收藏夾"
}
```

回退顺序：`zh_HK` 插件词条 → `fallback`（`zh_TW`）→ 宿主源文本（键名本身）。

> **RTL 提示**：若制作阿拉伯语等从右到左语言包（例如 `ar_SA`），将 `"rtl": true` 即可向宿主声明文字方向；若需特定字体覆盖，填写 `"fontFamily"` 字段。

---

## 六、第 5 步：制作持久化阅读计时器页面与受限脚本（`reading_timer`）

本示例结合声明式页面（`page.register`）、独立隔离存储（`storage.local`）、只读事件（`events.read`）、白名单跳转（`nav.open`）与受限脚本（`script.run`）。

目录结构：

```text
reading_timer/
├── manifest.json
├── pages/
│   └── timer.json
└── scripts/
    └── timer_logic.json
```

### 5.1 `reading_timer/manifest.json`

```json
{
  "id": "sample.reading_timer",
  "name": "阅读计时器",
  "publisher": "yomihime-docs",
  "version": "1.0.0",
  "apiVersion": 1,
  "description": "带目标设定、计时控制、历史记录持久化与 hime-script/1 脚本的示例插件。",
  "permissions": [
    "page.register",
    "storage.local",
    "events.read",
    "nav.open",
    "script.run"
  ],
  "pages": [
    {
      "id": "timer",
      "title": "阅读计时器",
      "icon": "timer",
      "file": "pages/timer.json"
    }
  ],
  "scripts": [
    {
      "id": "logic",
      "file": "scripts/timer_logic.json",
      "entry": "hime-script/1"
    }
  ]
}
```

### 5.2 声明式页面 `pages/timer.json`

页面 JSON 必须符合 [page.schema.json](./hime/page.schema.json)（`schemaVersion: 1`）：

```json
{
  "schemaVersion": 1,
  "title": "阅读计时器",
  "initialState": {
    "elapsedSeconds": 0,
    "goalMinutes": 25,
    "running": false,
    "note": "",
    "sessions": [],
    "statusText": "就绪"
  },
  "persistKeys": [
    "elapsedSeconds",
    "goalMinutes",
    "sessions"
  ],
  "autoRestoreStorage": true,
  "script": "logic",
  "body": [
    {
      "type": "card",
      "title": "当前计时",
      "children": [
        {
          "type": "text",
          "text": "{{formatDuration(elapsedSeconds)}}",
          "style": "display"
        },
        {
          "type": "text",
          "text": "状态：{{coalesce(statusText, '就绪')}} · 进度：{{min(100, round(elapsedSeconds / max(1, toNumber(goalMinutes) * 60) * 100))}}%",
          "style": "caption"
        },
        {
          "type": "condition",
          "expr": "elapsedSeconds >= max(1, toNumber(goalMinutes) * 60)",
          "then": [
            {
              "type": "text",
              "text": "已达成今日阅读目标！",
              "style": "bold"
            }
          ],
          "else": [
            {
              "type": "text",
              "text": "距离目标还剩 {{formatDuration(max(0, toNumber(goalMinutes) * 60 - elapsedSeconds))}}",
              "style": "body"
            }
          ]
        },
        {
          "type": "spacer",
          "height": 8
        },
        {
          "type": "row",
          "spacing": 8,
          "wrap": true,
          "children": [
            {
              "type": "button",
              "label": "开始",
              "variant": "filled",
              "icon": "play",
              "actions": [
                {
                  "type": "set",
                  "key": "running",
                  "value": true
                },
                {
                  "type": "set",
                  "key": "statusText",
                  "value": "计时中"
                },
                {
                  "type": "timer.start",
                  "key": "elapsedSeconds",
                  "intervalMs": 1000
                }
              ]
            },
            {
              "type": "button",
              "label": "暂停",
              "variant": "outlined",
              "icon": "pause",
              "actions": [
                {
                  "type": "set",
                  "key": "running",
                  "value": false
                },
                {
                  "type": "set",
                  "key": "statusText",
                  "value": "已暂停"
                },
                {
                  "type": "timer.pause",
                  "key": "elapsedSeconds"
                },
                {
                  "type": "storage.save"
                }
              ]
            },
            {
              "type": "button",
              "label": "重置",
              "variant": "text",
              "icon": "refresh",
              "actions": [
                {
                  "type": "timer.reset",
                  "key": "elapsedSeconds"
                },
                {
                  "type": "set",
                  "key": "running",
                  "value": false
                },
                {
                  "type": "set",
                  "key": "statusText",
                  "value": "已重置"
                },
                {
                  "type": "storage.save"
                }
              ]
            }
          ]
        }
      ]
    },
    {
      "type": "spacer",
      "height": 12
    },
    {
      "type": "card",
      "title": "目标与记录",
      "children": [
        {
          "type": "input",
          "bind": "goalMinutes",
          "label": "目标分钟数",
          "placeholder": "例如 25"
        },
        {
          "type": "input",
          "bind": "note",
          "label": "本次备注",
          "placeholder": "例如：第 3 卷"
        },
        {
          "type": "row",
          "spacing": 8,
          "wrap": true,
          "children": [
            {
              "type": "button",
              "label": "记录本次",
              "variant": "filled",
              "actions": [
                {
                  "type": "list.append",
                  "key": "sessions",
                  "value": "{{formatDuration(elapsedSeconds)}} - {{coalesce(note, '无备注')}}"
                },
                {
                  "type": "compute",
                  "key": "goalMinutes",
                  "expr": "max(1, floor(abs(toNumber(goalMinutes))))"
                },
                {
                  "type": "script.call",
                  "handler": "onRecordSaved",
                  "args": {
                    "minSeconds": 10
                  }
                },
                {
                  "type": "storage.save"
                },
                {
                  "type": "toast",
                  "message": "已保存（共 {{len(sessions)}} 条记录）"
                }
              ]
            },
            {
              "type": "button",
              "label": "恢复存档",
              "variant": "outlined",
              "actions": [
                {
                  "type": "storage.load"
                },
                {
                  "type": "toast",
                  "message": "已读取本地存档"
                }
              ]
            },
            {
              "type": "button",
              "label": "清空历史",
              "variant": "text",
              "actions": [
                {
                  "type": "list.clear",
                  "key": "sessions"
                },
                {
                  "type": "storage.clear",
                  "keys": [
                    "sessions"
                  ]
                },
                {
                  "type": "toast",
                  "message": "已清空历史记录"
                }
              ]
            }
          ]
        },
        {
          "type": "divider"
        },
        {
          "type": "list",
          "bind": "sessions",
          "emptyText": "暂无阅读记录",
          "itemTemplate": "{{item}}"
        }
      ]
    },
    {
      "type": "spacer",
      "height": 12
    },
    {
      "type": "column",
      "spacing": 6,
      "children": [
        {
          "type": "text",
          "text": "快捷入口（仅支持白名单路由）",
          "style": "subtitle"
        },
        {
          "type": "row",
          "spacing": 8,
          "wrap": true,
          "children": [
            {
              "type": "button",
              "label": "打开日志",
              "variant": "outlined",
              "actions": [
                {
                  "type": "nav.open",
                  "route": "logs"
                }
              ]
            },
            {
              "type": "button",
              "label": "下载队列",
              "variant": "outlined",
              "actions": [
                {
                  "type": "nav.open",
                  "route": "downloads"
                }
              ]
            }
          ]
        }
      ]
    }
  ]
}
```

### 5.3 安全表达式与内置函数速查

- 支持语法：四则运算（`+ - * / %`）、比较运算（`== != < <= > >=`）、逻辑运算（`&& || !`）、三元运算符（`cond ? a : b`）、字符串模板插值（`{{expr}}`）。
- 11 个内置函数：

| 函数 | 说明 | 示例 |
| :--- | :--- | :--- |
| `formatDuration(seconds)` | 格式化秒数为可读时长 | `formatDuration(125)` → `02:05` |
| `floor(n)` | 向下取整 | `floor(2.9)` → `2` |
| `ceil(n)` | 向上取整 | `ceil(2.1)` → `3` |
| `round(n)` | 四舍五入 | `round(2.5)` → `3` |
| `abs(n)` | 绝对值 | `abs(-5)` → `5` |
| `min(a, b)` | 较小值 | `min(120, 100)` → `100` |
| `max(a, b)` | 较大值 | `max(0, -3)` → `0` |
| `len(x)` | 字符串或数组长度 | `len(sessions)` |
| `coalesce(a, b)` | 若 `a` 为空/`null`/空串则返回 `b` | `coalesce(note, '无备注')` |
| `toString(x)` | 转换为字符串 | `toString(goalMinutes)` |
| `toNumber(x)` | 转换为数值 | `toNumber(goalMinutes)` |

- 允许的 `nav.open` 白名单路由：`settings`、`about`、`downloads`、`logs`、`labs`。

### 5.4 受限脚本 `scripts/timer_logic.json`（`hime-script/1`）

脚本运行在纯解释器沙箱中，强制执行以下限制：

- 最大执行步数：`maxSteps = 10000`
- 单次调用超时：`timeout = 500ms`
- **逐次 RPC 权限校验**：脚本内每次调用存储/事件/导航等宿主 RPC，都会重新校验 `manifest.json` 已授权的对应权限。
- **绝对禁止**：网络、任意文件、SQLite、Token、系统进程、DLL、外部下载器路径。

示例 `scripts/timer_logic.json`：

```json
{
  "schema": "hime-script/1",
  "handlers": {
    "onRecordSaved": [
      {
        "type": "compute",
        "key": "durationText",
        "expr": "formatDuration(elapsedSeconds)"
      },
      {
        "type": "if",
        "when": "elapsedSeconds >= 10",
        "then": [
          {
            "type": "set",
            "key": "statusText",
            "value": "已完成有效记录（{{len(sessions)}} 条）"
          },
          {
            "type": "log",
            "message": "Recorded session: {{durationText}}"
          },
          {
            "type": "return",
            "value": "saved"
          }
        ],
        "else": [
          {
            "type": "set",
            "key": "statusText",
            "value": "时长较短，已暂存"
          },
          {
            "type": "return",
            "value": "short"
          }
        ]
      }
    ]
  }
}
```

---

## 七、第 6 步：正确打包 `.hime`（不要套外层目录！）

正确与错误的压缩包结构对比：

```text
✅ 正确（manifest.json 在根目录）          ❌ 错误（多了一层外层目录）
├── manifest.json                         └── reading_timer/
├── pages/                                    ├── manifest.json
│   └── timer.json                            ├── pages/
└── scripts/                                  │   └── timer.json
    └── timer_logic.json                      └── scripts/
                                                  └── timer_logic.json
```

### 方法 A：使用 Dart 打包工具 `pack_hime_samples.dart`

如果仓库或工作区提供了 `pack_hime_samples.dart`（通常位于 `frontend_flutter/tool/pack_hime_samples.dart`），可直接运行它批量打包并校验示例插件：

```powershell
cd frontend_flutter
dart run tool/pack_hime_samples.dart
```

### 方法 B：使用 Windows PowerShell `Compress-Archive`（推荐独立打包）

务必使用 `-Path "插件目录\*"`（带通配符 `\*`），才能保证 `manifest.json` 直接位于压缩包根目录而不套外层目录：

```powershell
$pluginDir = ".\reading_timer"
$zipPath   = ".\reading_timer.zip"
$himePath  = ".\reading_timer.hime"

if (Test-Path $zipPath)  { Remove-Item $zipPath -Force }
if (Test-Path $himePath) { Remove-Item $himePath -Force }

Compress-Archive -Path "$pluginDir\*" -DestinationPath $zipPath -CompressionLevel Optimal
Rename-Item -Path $zipPath -NewName (Split-Path $himePath -Leaf)
```

### 打包后自检（检查根目录是否直接存在 `manifest.json`）

```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path ".\reading_timer.hime"))
$zip.Entries | Select-Object FullName, Length
$zip.Dispose()
```

输出第一层条目中必须能直接看到 `manifest.json`（而不是 `reading_timer/manifest.json`），且不能包含 `..` 或大小写重复文件名。

---

## 八、第 7 步：解锁实验性功能并导入预览确认

1. 打开 Yomihime，进入 **设置 → 关于**。
2. 在 **「版本」** 一行连续点击 **10 次**（相邻两次点击间隔 `<= 3s`）。
   - 最后 3 次会有提示：`再点击 X 次即可开启实验性功能（测试）`。
   - 完成后提示：`已开启实验性功能（测试）`（本机状态键 `labs.unlocked`）。
3. 返回设置菜单，进入 **「实验性功能（测试）」**。
4. 找到 **「拓展插件（.hime）」** 卡片，选择本地 `.hime` 文件。
5. **导入预览与授权确认**：
   - 仔细核对插件 ID、名称、发布者、版本号、包体积与条目校验结果。
   - 逐项审查插件申请的 `permissions` 列表（仅允许那 7 项受支持权限）。
   - 点击确认安装，按需启用插件。

> **提示**：实验性功能入口仅保存在本机，不会随备份导出或自动启用。

---

## 九、第 8 步：查看调试日志与安全模式崩溃恢复

### 查看调试日志

- 可在 **设置 → 调试** 或通过页面白名单路由 `nav.open` → `logs` 打开日志视图。
- 常见插件日志包含：包校验失败原因、缺失权限拦截记录、`hime-script/1` 超步/超时中止信息、语言包缺键回退警告。

### 安全模式崩溃恢复

如果某个插件导致启动异常或页面渲染反复出错：

1. 在安全模式或实验性功能管理页中，宿主可暂停加载所有已启用插件，避免宿主界面不可用。
2. 定位出错插件后，可单独**禁用**或**卸载**该插件。
3. 若需要一次性回到干净默认状态，可在 **「实验性功能（测试）」** 页面点击 **「关闭并恢复默认」**：
   - 会隐藏实验性功能入口并重置实验性下载与插件配置。
   - **不会删除**你的任何漫画、书架、下载文件或普通用户数据。

---

## 十、第 9 步：更新升级、新增权限重新授权与版本回滚

### 更新升级与新增权限重新授权

1. 保持插件的 `id` 不变，递增 `version`（如从 `1.0.0` 升至 `1.1.0`），重新打包为 `.hime`。
2. 在 **「拓展插件（.hime）」** 中导入新版本包。
3. 如果新版本**未新增权限**，可直接完成升级。
4. 如果新版本在 `permissions` 中**新增了权限**（例如从仅 `page.register` 新增 `storage.local`），宿主会弹出**新增权限差异提示**，必须经用户**重新授权**后新版本才会生效。

### 版本回滚

- 当新版本出现兼容性问题或不符合预期时，可在保留旧版本 `.hime` 包或宿主保留的上一版本快照上执行回滚。
- 回滚后插件权限会收窄回目标版本所声明的集合；插件独立存储数据默认保留（建议在代码中使用 `coalesce(...)` 处理可能新增/缺失的字段，保证向前/向后兼容）。

---

## 十一、第 10 步：卸载与清除独立数据

1. 进入 **设置 → 实验性功能（测试）→ 拓展插件（.hime）**。
2. 选择目标插件并点击 **卸载**。
3. 根据提示选择：
   - **仅卸载插件**：保留该插件的独立键值存储，便于后续重新安装时恢复设置或计时记录。
   - **卸载并清除独立数据**：彻底移除该插件包及其隔离存储空间内的全部键值。
4. 无论选择哪种方式，均**不会影响**宿主漫画库、书架、下载记录或其他插件的数据。

---

## 十二、常见打包与导入错误排查

| 错误现象 | 常见原因 | 修复方式 |
| :--- | :--- | :--- |
| 找不到根目录 `manifest.json` | 压缩时多套了一层外层文件夹 | 使用 `Compress-Archive -Path "$pluginDir\*"` 仅压缩目录内部内容 |
| 非法路径 / 路径穿越 | 使用了 `..`、盘符、`\` 或前导 `/` | 全部改为相对正斜杠路径，如 `assets/night.png` |
| 重复文件名（大小写冲突） | 同时存在 `Timer.json` 与 `timer.json` | 统一为小写并去重 |
| 归档/文件超限 | 包 `> 20 MiB`、解压 `> 64 MiB`、单文件 `> 10 MiB`、条目 `> 256` | 压缩图片、移除无用开发文件（`.git`、源 PSD 等） |
| 图片尺寸超限 | 背景图超过 `4096 × 4096` | 缩放到 `4096 × 4096` 以内 |
| 权限被拒绝 | 调用了 `storage.*` / `nav.open` / `script.call` 但未在 `manifest.json` 声明 | 在 `permissions` 中补齐对应权限并重新导入授权 |
| 脚本被中止 | `hime-script/1` 超过 `10000` 步或 `500ms` | 精简循环与分支，避免高频递归 |
| JSON 校验失败 | 含注释 `//`、尾随逗号或未知字段 | 移除注释与尾逗号，对照 `manifest.schema.json` 与 `page.schema.json` |

---

## 十三、未实现 API 与演进路线图

`.hime` v1 聚焦于「安全可控、零网络、零任意代码」的轻量化扩展。以下能力在当前 v1 契约中**尚未实现**（其中部分出于安全红线永久禁止，部分列入后续演进评估）：

### 尚未实现但列入后续评估的方向

1. **包内数字签名与信任链校验**（如发布者签名、证书固定与吊销列表）。
2. **自定义字体文件随包加载**（当前 `fontFamily` 仅支持引用系统或宿主已安装字体名称，不支持加载随包 `.ttf`/`.otf` 二进制）。
3. **更丰富的声明式控件与图表节点**（如开关 `switch`、滑块 `slider`、进度条 `progress`、下拉选择 `select`、简易折线/柱状图）。
4. **插件设置表单自动生成 API**（从 schema 自动生成设置项 UI）。
5. **插件间显式消息总线 / 共享契约**（目前各插件完全隔离，无跨插件通信 API）。
6. **更细粒度的宿主只读事件清单**（如章节切换、阅读完成、下载完成等标准化事件载荷版本化定义）。
7. **受控主题 Token 扩展**（更精细的卡片圆角、边框、暗色/亮色分套配色定义）。
8. **阅读器内浮层小组件注入位**（需在安全与性能评估后决定是否开放）。

### 出于安全边界明确不计划实现的能力

- 网络请求 API（HTTP/HTTPS/WebSocket/Socket）
- 任意文件系统读写 API
- 宿主 SQLite 数据库直连查询 API
- 账号 Cookie / Token / 凭据读取 API
- 系统进程 / Shell 执行 API
- 外部下载器可执行路径（如 `IDMan.exe`）配置与调用 API
- DLL / FFI / 原生代码加载 API
- 应用锁绕过或覆盖 API
- 任意 Dart / Flutter Widget 动态编译与执行 API
