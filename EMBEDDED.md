# Yomihime-native 内置版（Windows x64）

基于 Windows x64 发布版 v1.0.3（a1addde）重构，脱离 `Suwayomi-Server` 独立运行。将整个 ZIP 解压到一个新文件夹后运行 `Yomihime.exe`，请保留同目录下的 DLL、`data` 和 `plugins-jvm`，不要覆盖旧安装目录。应用数据保存在 `%APPDATA%\Yomihime\embedded-v1`，移动程序文件夹不会带走书库。

## 快速上手

1. 在「书架」点击「导入漫画」选择 CBZ 或 ZIP，或导入包含图片/一级章节子目录的文件夹。图片按自然数字顺序排列，原件就地读取，请保留在原路径。
2. 打开书籍可继续阅读、查看章节、添加书签、刷新目录、刷新封面、查看相关推荐或移出书架（移出保留原文件和进度）。「更新」标签支持日期分组、批量标为已读/下载未读、停止更新、更新日历与更新错误面板。「更多」支持无痕阅读与 Windows 桌面通知开关。
3. 在「浏览」点击「安装 APK / JAR」安装可信插件（插件以当前 Windows 用户权限运行，无操作系统级沙箱隔离）。点击图源可搜索或浏览热门/最新列表；也支持按配置优先级执行跨图源全局搜索，点击结果可先预览详情再决定是否收藏。
4. 在章节右侧点击下载按钮或批量下载未读章节，任务按 FIFO 队列顺序执行，支持暂停/恢复/取消/重试失败、上下调整队列顺序及「重建全库下载」。支持自定义下载目录、CBZ 格式与内嵌 `ComicInfo.xml`（ComicInfo v2.0），以及单章节导出 CBZ / PDF 和全库 CSV 导出。停用图源后仍可离线阅读已下载章节。

## 核心功能清单

- **书架与桌面效率**：支持 `Ctrl+K` 全局快速切换、右键上下文菜单、顶部「继续阅读」条、网格/列表视图、自由列数（自动或 1–10 列）、全景封面模式与卡片角标开关（未读/已下载/图源）；支持 Xbox 手柄（XInput）方向键与肩键导航。
- **分类、筛选与排序**：支持多分类、水平分类栏、三态分类筛选（包含/排除/忽略）、按分类/图源/阅读状态/追踪状态分组、扩展筛选（未读/已下载/已书签/已读完/有历史/NSFW）、扩展排序（新增/标题/最近阅读/章节数/未读数/更新时间/随机）与升降序切换、单分类排序记忆、隐藏分类与可选 PIN 解锁，以及 `includeInUpdate` 开关。
- **详情、阅读与章节管理**：支持作者/画师/连载状态/简介/标签等元数据展示、个人笔记、重复章节高亮、章节正序/倒序与多选批处理（已读/未读/下载/批量删除离线）、汉化组屏蔽（`filteredScanlators`）、导出 CBZ（含可选 `ComicInfo.xml`）与导出 PDF、刷新封面、离线推荐与手动跨源推荐、在浏览器打开原网页、复制标题，以及「阅读统计」（含 近 30 天阅读热力图与分类/状态分布）与「重复漫画检测」。
- **更新与历史**：更新页按日期（今天/昨天/YYYY-MM-DD）分组，提供未读/已下载筛选、更新进度与停止按钮、更新日历、更新错误记录及 Windows Toast 更新汇总通知（`SuwayomiWinNotify`）。历史页支持去重、关键字搜索、未读完/不在书架筛选、一键加入书架与清空历史。
- **图源仓库与插件安全**：支持 HTTPS JSON、gzip JSON 及二进制 ProtoBuf（`.pb`/`.bin`/`.proto` 零依赖 `ProtoWireReader` 解码，16 MiB 上限）仓库索引；仓库面板提供语言筛选、状态筛选（全部/已安装/有更新/未安装）、NSFW 开关与角标、图标头像。后台自动更新核对已安装插件的签名。已有仓库指纹限制时同时遵守该限制。如果没有可用于核对的签名或发布者已变化，保留已安装版本并提示手动处理；支持插件元信息探测（`meta`）与导出为 `.jar`。
- **网络、Cookie 与 WebView2**：内置 `ChildFirstURLClassLoader`、5 MiB OkHttp 磁盘缓存及 `CompressionInterceptor`（Zstd/Brotli/Gzip），支持代理透传、全局自定义 User-Agent 与强制覆盖开关、保守请求节流与瞬态 GET 重试。内置 Windows WebView2 验证窗口（支持任意 HTTPS/HTTP URL 验证、后退/重载、JS 注入、进度与标题回调），并提供 Cookie 管理器（查看、单条删除、手动粘贴导入及一键「清除全部图源 Cookie」）。
- **同步、备份与多服务追踪**：
  - WebDAV 同步：强 ETag + `If-Match` 条件写入、原子回滚、时钟偏移检测、退避调度、连接测试（`PROPFIND`/`MKCOL`）、进度回调及「强制覆盖远端」模式；定时自动备份默认保留最新 10 份 `online-*.json`（不删除手动 `.tachibk`/`.csv`）。
  - 旧版迁移与导出：支持导入和导出 Tachiyomi / Suwayomi `.tachibk` protobuf 备份（gzip，48 MiB 解压上限）及 UTF-8 BOM CSV 与 JSON 书架清单。
  - 7 大追踪服务：`AniList`、`Bangumi`、`MyAnimeList`、`Kitsu`、`MangaUpdates`、`Shikimori`、`MangaBaka`。支持搜索绑定、只进不退上报、远端拉取合并、完整元数据编辑（状态/评分/起止日期/私密）与 OAuth 授权页跳转。
  - KOReader 同步：支持按文件名或文件内容校验（`filename`/`content`），可按页数（`0..50`）或比例（`0..1`）设置容差。远端进度较新和较旧时可分别设置策略。
  - 凭据保护：令牌、WebDAV 密码、KOReader 凭据与导入的站点会话均使用 Windows 当前用户 DPAPI 加密保存。

## 本地验收版补充说明

- 追踪器账户页列出了本机回调地址。使用自己的桌面应用 Client ID 时，请在平台注册相同的地址。在系统浏览器完成授权后，将包含本次 state 的完整回调地址粘贴到授权对话框。回调页可能显示无法连接。不要将回调地址、授权码或令牌发送给他人。平台要求保密客户端密钥时，使用本人已取得的访问令牌。
- 本地备份与 WebDAV 同步可分别选用每周执行。导出的书架列表和可还原的备份用途不同。列表仅导出可见作品，备份可能包含隐藏作品。

- 详情页的「相关推荐」默认使用本地数据。主动选择「跨源推荐」会把作品相关关键词发给可见且启用的图源。结果不会自动加入书架。
- 「从云端恢复」只读取并合并 WebDAV 同步文件，不会回写远端。双向同步仍使用条件写入。请留意 WebDAV 同步文件可能包含私人阅读记录。
- 解绑追踪默认保留远端记录。AniList、MyAnimeList、Kitsu、MangaUpdates、Shikimori 和 MangaBaka 配置令牌后可在确认时另选删除远程记录。该操作不可撤销。可直接输入令牌或含 `access_token` 的授权回调地址，授权码不能当作令牌使用。


- 下载默认为单章节顺序处理，可在「同步、备份与定时任务」设置 1–4 个并行章节。图源 JVM 调用仍按顺序进行。下载支持图源和书名分目录，也可使用 `{source}/{manga}/{scanlatorPrefix}{chapter}` 等模板。每次下载在模板下单独生成唯一的章节目录，启用 CBZ 后目录里只有一个 `chapter.cbz`。修改模板只影响后续下载。
- 切换下载根目录会保留原路径供已下载章节继续使用。删除下载时若检测到额外的用户文件，保留整份目录。启动时不再自动删除未登记的章节文件夹。章节缺失或索引损坏时，重新下载会从在线图源读取。
- 按原版规则，只要一本书属于一个处于锁定状态的隐藏分类，就从书架、历史、更新、统计等视图隐藏。此功能只控制界面显示，备份与同步文件仍可能包含这些作品。请妥善保管备份。
- 历史页可多选加入书架或清除记录。更新页可按书签和屏蔽组筛选，错误列表支持重试。快捷切换支持搜索图源、书架、页面和常用操作，默认按 Ctrl+K 打开。全局导航遵循自定义标签顺序和输入绑定。
- WebDAV 上传先在本机临时计算合并结果。写入成功后再把远端数据合入当前书库。上传过程中本地新增的进度保留到下次同步。仅包含本地作品时，导出旧版备份会提示没有可导出的在线收藏并保留原文件。

## 从旧版迁入

1. 先在旧版导出完整 `.tachibk` 备份并另存旧数据目录。
2. 在新版「更多 → 导入旧书架备份」选择可信 `.tachibk` 文件，仅添加缺失的在线收藏、章节、书签、已读标记、页码、历史与分类（同图源 ID + 同 URL 的已有书籍整本跳过）。
3. 不会迁移账号、插件、离线文件、追踪记录或本地源，需重新导入本地漫画并安装对应图源插件。新版不会修改旧服务器数据库。

新库位于 `%APPDATA%\Yomihime\embedded-v1`。退出软件后可复制整个目录进行备份。

## 架构与已知限制

- **进程架构**：书库、进度、书签、历史、下载队列与离线索引由 Flutter 进程内 Dart + SQLite（WAL + `busy_timeout=5000`）管理；图片目录与压缩包在独立 isolate 读取；在线图源与 `.tachibk` 解析按需调用随包 Java 21 stdio worker 子进程（无常驻后台守护进程，无本地监听端口，无需系统安装 Java）。
- **模块构成**：内置构建通过 `-Pembedded` 排除 Gradle `server` 模块；`backend/extension-api` 存放从原项目迁出的共享图源接口和辅助代码，`backend/AndroidCompat` 提供 Android API 兼容层，`backend/reader-runtime` 实现 stdio worker、`apksig` 验签、`ProtoWireReader`、OkHttp 缓存/压缩与备份读写。原生 AVIF 解码优先使用 Windows WIC（`yomihime_wic.dll`），缺少系统编解码器时安全回退至 `flutter_avif`。
- **实测与边界**：
  - `webview-fixture` 受控端到端测试与真实桌面友好图源 `Pepper & Carrot`（CC BY 4.0）完整链路 E2E 已通过（搜索、章节、图片解码、翻页切换、进度持久化、离线下载、重启离线重读）。
  - **哔哩漫画（Bilimanga）**实站阅读受目标站点桌面浏览器策略拦截（Win32 Chromium WebView2 缺少匹配移动平台 Client Hints），按合规要求**不作绕过**，保持受限状态。
  - **真实账号外网联调**（WebDAV、KOReader 及 7 大追踪服务的个人真实账号登录/同步、Cloudflare 受保护站点）尚未进行实号验收，当前均为本地模拟服务受控测试通过。
  - 手动安装的插件以当前用户权限运行，无操作系统级沙箱隔离，请仅安装可信来源插件。
  - 本机预览构建使用本机 Oracle JDK `21.0.12.1`（NFTC，**仅供本地预览测试，不得公开再分发**）；公开发布版必须通过 GitHub Actions CI 使用 **Eclipse Temurin 21** 构建并附带完整许可声明。

## 从源码构建

环境要求：Windows x64、Flutter、Visual Studio C++ 桌面工具链、JDK 21（公开发布请使用 Eclipse Temurin 21）和 PowerShell 5.1+。

```powershell
$env:JAVA_HOME = '<path-to-jdk-21>'
$env:Path = "$env:JAVA_HOME\bin;$env:Path"

Push-Location backend
.\gradlew.bat -Pembedded :reader-runtime:installDist :reader-runtime:fixtureJar :reader-runtime:test -x ktlintFormat
Pop-Location

Push-Location frontend_flutter
flutter pub get
flutter build windows --release --no-pub -t lib/main.dart
Pop-Location

# Windows 构建会自动打包并启动检查当前配置的 plugins-jvm。

$dir = (Resolve-Path frontend_flutter/build/windows/x64/runner/Release).Path
Copy-Item LICENSE,NOTICE,CHANGES.md,EMBEDDED.md,THIRD_PARTY_LICENSES $dir -Recurse -Force
Remove-Item "$dir\yomihime_wic.lib","$dir\yomihime_wic.exp" -ErrorAction SilentlyContinue

$env:Path = "$dir;$env:Path"
$env:YOMIHIME_PLUGIN_BUNDLE = "$dir\plugins-jvm"
Push-Location frontend_flutter
flutter test --no-pub --reporter expanded
Pop-Location
```

可通过 `YOMIHIME_TEST_APK` 与 `YOMIHIME_TEST_AVIF` 指定本机 APK / AVIF 测试样本以启用相应集成测试。许可证与第三方组件来源详见 `LICENSE`（GPL-3.0）、`NOTICE`、`CHANGES.md`、`THIRD_PARTY_LICENSES/BUNDLED-COMPONENTS.md` 及随包 JVM `legal` 目录。
