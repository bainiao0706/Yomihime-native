# `.hime` v1 权限模型与扩展点规范

本文档定义 Yomihime `.hime` v1 插件契约中的 **7 项受支持权限**、**受支持扩展点**、**包安全限制** 与 **明确禁止/不支持的能力**。

配套 JSON Schema：

- [manifest.schema.json](./manifest.schema.json)（Draft 2020-12）
- [page.schema.json](./page.schema.json)（Draft 2020-12）
- 零基础中文开发教程：[HIME_PLUGIN_GUIDE_zh-CN.md](../HIME_PLUGIN_GUIDE_zh-CN.md)

---

## 一、受支持的权限（共 7 项）

插件必须在根目录 `manifest.json` 的 `permissions` 数组中显式声明所需的最小权限集合。导入预览时会向用户完整展示权限清单；升级版本若**新增权限**，宿主必须要求用户重新授权后方可生效。运行时每次 RPC / 动作执行都会逐次校验权限。

| 权限 ID | 用途与授权范围 | 缺失/未授权时的行为 |
| :--- | :--- | :--- |
| `theme.write` | 允许应用 `manifest.json` 中的 `theme` 配置（背景图、透明度、强调色、字体） | 忽略 `theme` 配置并记录警告日志 |
| `i18n.extend` | 允许注册 `manifest.json` 中的 `locales` 语言包与词条回退/RTL/字体元数据 | 不加载插件语言包并记录警告日志 |
| `page.register` | 允许在实验性功能拓展插件区注册声明式页面（`pages/*.json`） | 不注册插件页面并记录警告日志 |
| `storage.local` | 允许读写/清空当前插件**独立隔离**的本地键值存储（`persistKeys`、`autoRestoreStorage`、`storage.save` / `storage.load` / `storage.clear`） | 拒绝存储 RPC 并返回权限错误，写入调试日志 |
| `events.read` | 允许通过只读事件接口订阅宿主公开的非敏感状态事件 | 拒绝事件读取并记录权限错误 |
| `nav.open` | 允许通过 `nav.open` 动作跳转到白名单宿主路由（`settings`、`about`、`downloads`、`logs`、`labs`） | 拦截跳转并提示/记录权限错误 |
| `script.run` | 允许在受限解释器沙箱中加载与调用 `hime-script/1` 脚本（`scripts[]`、`script.call`） | 拒绝执行脚本并记录权限错误 |

---

## 二、受支持的扩展点

### 1. 主题与背景（`theme.write`）

- 支持字段：`background`（包内相对路径图片）、`opacity`（`0.0` ~ `1.0`）、`accentColor`（`#RRGGBB` 或 `#AARRGGBB`）、`fontFamily`（字符串或 `null`）。
- 安全边界：背景与主题仅在宿主正常解锁界面内生效，**不得覆盖或穿透应用锁界面**。
- 资源限制：背景图片尺寸不超过 `4096×4096`，单文件不超过 `10 MiB`。

### 2. 多语言包扩展（`i18n.extend`）

- 在 `manifest.json` 的 `locales` 映射中声明，值支持两种格式：
  - 简写字符串：`"locales/zh-HK.json"`
  - 完整对象：`{"file": "locales/zh-HK.json", "name": "繁體中文（香港）", "fallback": "zh_TW", "rtl": false, "fontFamily": null}`
- 支持能力：
  - **回退链（fallback）**：缺词条时回退至指定区域（如 `zh_TW`），再回退至宿主源文本。
  - **占位符**：与宿主 `translation.json` 保持一致（例如 `"已选择 @c 本漫画"` 中的 `@c`）。
  - **RTL**：支持将 `rtl` 设为 `true` 以启用从右到左排版提示。
  - **字体覆盖**：支持可选 `fontFamily`。

### 3. 声明式页面（`page.register`）

- 在 `manifest.json` 的 `pages[]` 注册，每个页面对应一个符合 `page.schema.json`（`schemaVersion: 1`）的 `pages/*.json`。
- 支持的 10 种节点类型：
  - 展示与输入：`text`、`input`、`list`
  - 交互与控制：`button`、`condition`
  - 布局与分隔：`card`、`row`、`column`、`divider`、`spacer`
- 支持的 13 种按钮动作：
  - 状态：`set`、`compute`
  - 隔离存储：`storage.save`、`storage.load`、`storage.clear`
  - 计时器：`timer.start`、`timer.pause`、`timer.reset`
  - 列表：`list.append`、`list.clear`
  - 宿主交互：`nav.open`、`toast`
  - 受限脚本：`script.call`
- 安全表达式（无 `eval` / 无任意代码执行）：
  - 支持四则运算、比较运算、逻辑运算、三元表达式、以及 `{{expr}}` 字符串插值。
  - 11 个内置函数：`formatDuration`、`floor`、`ceil`、`round`、`abs`、`min`、`max`、`len`、`coalesce`、`toString`、`toNumber`。

### 4. 插件独立隔离存储（`storage.local`）

- 每个插件拥有按插件 `id` 严格隔离的键值存储空间。
- 不同插件之间**不可互读/互写**。
- 插件无法读取宿主全局配置、书架、历史记录或备份数据。
- 卸载插件时用户可选择同时清除该插件的独立数据。

### 5. 只读事件读取（`events.read`）

- 允许插件以只读方式获取宿主显式开放的运行时事件摘要。
- 不暴露敏感字段（账号凭据、Cookie、Token、本地绝对路径、外部下载器参数等）。

### 6. 白名单导航（`nav.open`）

仅允许跳转到以下 5 个受控宿主路由，任何其他路由或 URL 一律拒绝：

- `settings`（设置）
- `about`（关于）
- `downloads`（下载队列）
- `logs`（日志）
- `labs`（实验性功能）

### 7. 受限脚本沙箱 `hime-script/1`（`script.run`）

- 在纯解释器沙箱中运行，不执行任意原生代码或 Dart/JS 动态代码。
- 强制资源与执行上限：
  - 单次执行最大步数：`maxSteps = 10000`
  - 单次执行超时：`timeout = 500ms`
- **逐次 RPC 权限校验**：脚本每次调用存储、导航、事件等宿主能力时，运行时都会重新检查对应权限。

---

## 三、归档与资源安全限制

宿主在导入与预览 `.hime` 包时执行以下硬限制，任一项不满足即拒绝安装：

| 检查项 | 上限 / 要求 |
| :--- | :--- |
| 归档包大小（`.hime` 压缩后） | `<= 20 MiB` |
| 解压后总大小 | `<= 64 MiB` |
| 条目数量（文件总数） | `<= 256` |
| 单个文件解压大小 | `<= 10 MiB` |
| 图片分辨率 | `<= 4096 × 4096` |
| 符号链接（Symlink） | 禁止 |
| 路径穿越（`..`、盘符、前导 `/`、反斜杠 `\`） | 禁止 |
| 大小写不敏感重名文件（如 `a.json` 与 `A.json`） | 禁止 |
| 根目录结构 | 必须在包根目录包含 `manifest.json`，**禁止外层包装目录** |

---

## 四、明确禁止与不支持的能力

为保证宿主安全，以下能力在 `.hime` v1 契约中**明确禁止且永久不可通过权限申请获得**：

1. **网络访问**：禁止发起 HTTP/HTTPS/WebSocket/TCP/UDP 请求，禁止抓取网页或下载文件（漫画源网络请求仅属于独立的 APK/JAR 扩展后端边界）。
2. **任意文件系统访问**：禁止读写包外路径、用户下载目录、漫画目录、系统目录或枚举磁盘文件。
3. **SQLite 数据库访问**：禁止直连或查询宿主 SQLite 数据库（书架、收藏、历史、标签、阅读进度、下载任务表等）。
4. **认证凭据与 Token**：禁止读取或修改账号密码、Cookie、OAuth/Bearer Token、WebDAV 凭据或加密密钥。
5. **操作系统进程执行**：禁止拉起子进程、Shell 命令或脚本解释器。
6. **外部下载器可执行路径配置与调用**：禁止读取、设置、覆盖或调用外部下载器可执行文件路径（例如 `IDMan.exe`）；外部下载器适配仅受宿主安全模块（参见 `frontend_flutter/lib/embedded/idm_adapter.dart`）控制。
7. **DLL / FFI / 原生动态库加载**：禁止加载任何 `.dll`、`.so`、`.dylib` 或调用 FFI。
8. **应用锁绕过或覆盖**：禁止覆盖、隐藏或绕过宿主应用锁界面；主题与背景仅在解锁后区域生效。
9. **任意 Dart / Flutter Widget 编译或热加载**：禁止下发或动态编译 Dart 源码、字节码或任意 Flutter Widget 树；自定义界面仅支持声明式 `pages/*.json`。
