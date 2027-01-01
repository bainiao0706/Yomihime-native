<div align="center">

<img src="docs/images/icon.png" width="128" alt="Yomihime icon">

# Yomihime-native

**面向 Windows x64 的一体化原生桌面漫画阅读器**

开箱即用，告别前后端分离架构：
界面、本地书库、阅读器、下载、同步与扩展运行全部集成在同一款原生桌面应用中，无需安装系统 Java，也无需单独启动或配置任何服务端。

[![Release](https://img.shields.io/badge/release-v0.0.2-ff69b4)](https://github.com/bainiao0706/Yomihime-native/releases/tag/v0.0.2)
[![Platform](https://img.shields.io/badge/platform-Windows%20x64-blue)](#系统要求)
[![Architecture](https://img.shields.io/badge/architecture-一体化原生桌面应用-orange)](#系统架构)

[官网 · yomihime.org](https://yomihime.org/) · [下载](#下载与安装) · [v0.0.2 特性](#v002-版本特性) · [功能](#核心功能) · [截图](#截图) · [构建](#从源码构建) · [致谢](#致谢)

</div>

> **官方来源 · 谢绝自动镜像**
>
> 请认准 [原仓库 bainiao0706/Yomihime-native](https://github.com/bainiao0706/Yomihime-native) 和 [官方发行页](https://github.com/bainiao0706/Yomihime-native/releases)。欢迎分享原链接，请勿自动搬运或冒充官方。此请求不改变开源许可。
>
> [查看镜像说明与 SHA-256 下载校验](https://github.com/bainiao0706/Yomihime-native/blob/main/OFFICIAL.md)

---

## 简介

**Yomihime-native** 由原版 [Yomihime](https://github.com/bainiao0706/Yomihime) 全面重构而来。

旧版采用“桌面端 + 独立服务端（`Suwayomi-Server`）”的前后端分离架构；从 **Yomihime-native v0.0.1** 开始，项目彻底放弃前后端分离，重构为**完全一体化的纯原生桌面应用**：

- 书架管理、本地 SQLite 数据库、桌面阅读器、实时图像增强、多任务下载、WebDAV 与多平台追踪同步，全部内嵌运行于应用自身之中，无任何本地 HTTP/TCP 监听端口或常驻后台服务。
- 为兼容 Tachiyomi / Mihon / Komikku 社区庞大的第三方 APK / JAR 图源扩展生态，应用仅随包附带按需调起的本地扩展组件运行库（`plugins-jvm/`），用于加载与执行图源插件，并非独立服务端。

它解决桌面端看漫画的三个核心痛点：

1. **桌面端缺少体验接近移动端 Komikku / Mihon 的一体化原生阅读器**；
2. **多站点看漫要频繁切换网站**，或为单个图源单独写适配代码；
3. **大屏、宽屏、竖屏分屏以及键鼠 / 手柄操作**缺少针对性优化。

安装兼容扩展后即可跨源聚合搜索、统一管理书架与阅读进度；也可以直接导入本地图片目录、CBZ 与 ZIP 漫画。更多技术细节见 [EMBEDDED.md](EMBEDDED.md)。

## 截图

> 注：以下界面预览图在沙盒环境中使用原创模拟封面、示例章节与测试数据渲染，不含任何第三方版权图片或真实账号信息。

### 桌面键鼠模式

| 书架 | 漫画详情 |
| --- | --- |
| ![书架](docs/images/library.png) | ![漫画详情](docs/images/detail.png) |

| 双页对开阅读与图像增强 | 单页阅读 |
| --- | --- |
| ![双页对开阅读与图像增强](docs/images/reader-double.png) | ![单页阅读](docs/images/reader-single.png) |

| 图源与聚合搜索 | 实验性功能与 `.hime` 拓展 |
| --- | --- |
| ![图源与聚合搜索](docs/images/search.png) | ![实验性功能与 .hime 拓展](docs/images/settings.png) |

### v0.0.2 主机手柄与新特性预览

| 主机级手柄大屏书架 | 主机详情页 · 试读翻页与评分 |
| --- | --- |
| ![主机级手柄大屏书架](docs/images/console-library.png) | ![主机详情页 · 试读翻页与评分](docs/images/console-detail.png) |

| Komikku 风格双源社区推荐 | 阅读统计与热力图 |
| --- | --- |
| ![Komikku 风格双源社区推荐](docs/images/community-recommendations.png) | ![阅读统计与热力图](docs/images/console-stats.png) |

| 主机外观与背景跟随封面 | 主机手柄与快捷设置 |
| --- | --- |
| ![主机外观与背景跟随封面](docs/images/console-appearance.png) | ![主机手柄与快捷设置](docs/images/console-settings.png) |

## v0.0.2 版本特性

基于 `v0.0.1` 一体化原生架构持续演进，主要变化如下：

- **主机级 Xbox / PS5 / Switch 手柄大屏模式（新增）**：完整推出大屏主机态书架、详情页、快捷预览、阅读器、文件浏览器与设置页；配备物理弹簧焦点环、页签切换隐身驻留、顶栏/底栏防误选、多导航器路由与页签焦点记忆、水平同行优先与同列防回顶续滑、`LT / RT` 快捷轮盘、详情页 `LB / RB` 试读翻页以及 `L3` 光标模式切换。
- **全链路统一动效内核（`AppMotion`）与桌面交互升级**：统一评分面板原位展开、弹窗、抽屉、上下文菜单、筛选面板与页面转场手感，支持随时打断反向与减弱动态效果模式；新增语言国旗标签与图源仓库名称识别。
- **Bangumi / AniList 评分与 Komikku 风格双源社区推荐（新增）**：详情页新增 Bangumi / AniList 评分、排名与社区标签卡片（支持智能标题清洗与手动换绑）；相关推荐重构为「社区推荐 / 书架相似 / 跨源搜索」三模式，融合 Bangumi 关联作品/高分同标签与 AniList 社区投票推荐，默认隐藏已在书架作品并支持点击一键跨源全局搜源。
- **AI 漫画翻译、MCP 工具链与 DirectML 图像增强（新增）**：新增本地视觉 CLI / MCP 漫画翻译支持与独立翻译活动监控窗口，新增 DirectML GPU 加速准备脚本，优化离线实时图像增强与阅读器加载竞态及图片缓存。
- **Windows 原生稳定性、备份与隐私加固**：修复 Windows 窗口帧与渲染细节、强化扩展运行时下载调度与网络容错、增强备份文件完整性检查与合并回归保护、补齐日志隐私脱敏与百余项自动化回归测试。

## v0.0.1 版本特性

作为彻底脱离前后端分离架构的首个统一版本（`v0.0.1`），整合了全部桌面原生能力与新版扩展系统：

- **纯原生一体化与经典五栏桌面布局**：告别独立服务端与前后端分离；完整提供经典书架 / 更新 / 历史 / 浏览 / 更多五栏布局与交互流程，首次引导与书架按窗体宽度自适应，支持系统语言自动检测与多语言切换。
- **高并发内置下载引擎与本地下载器交接**：内置流式并发下载调度器支持 `1–12` 章节 / `1–128` 全局图片并发与 HTTP `429 Retry-After` 退避；支持自由选择本地外部下载器并自定义章节交接参数（内置 Mister Download Manager CLI 顺序 CBZ 流式支持），离线章节支持在资源管理器一键直开。
- **实验性功能与 `.hime` 应用拓展框架**：在「关于」页连续点击版本号 10 次即可解锁「实验性功能」；新增独立于图源 APK/JAR 的 `.hime` 应用拓展体系，支持主题背景、多语言包扩展、声明式功能页与受限 `hime-script/1` 沙盒，附 3 个可安装示例包（`night_study_bg`、`reading_timer`、`zh_hk_locale`）及 [中文开发教程](docs/HIME_PLUGIN_GUIDE_zh-CN.md)。
- **实时图像增强**：支持阅读器内快捷面板与设置页联动，内置 6 套预设、自定义预设（最多 12 组）、锐化 / 降噪 / 清晰度 / 对比度 / 明暗调节 / 色彩鲜艳度、拖动对比与长按看原图。
- **图源生态与本地性能**：内置 SQLite WAL 索引与封面 LRU 缓存，支持本地 APK/JAR 图标与元数据提取、图源参数动态配置、Keiyoushi 扩展所需的具名 OkHttp 拦截器、原生 WebView2 站点验证、DPAPI 凭据加密与 `.tachibk` 旧版备份安全迁入。

## 核心功能

### 书架与追更

- **书架**：水平分类栏、网格 / 列表视图、自由列数（自动或 1–10 列）、全景封面模式、卡片角标开关（未读 / 已下载 / 图源）、顶部「继续阅读」条、右键上下文菜单、多选批量收藏 / 改分类。
- **分类、筛选、排序与统计**：多分类、三态分类筛选（包含 / 排除 / 忽略）、按分类 / 图源 / 阅读状态分组、扩展筛选与扩展排序、单分类排序记忆、隐藏分类与 DPAPI 加密 PIN 解锁、阅读统计（14 天趋势 + 12 周热力图 + 状态 / 分类分布）与重复漫画检测。
- **更新与通知**：按日期分组、未读 / 已下载筛选、批量标为已读 / 下载未读、更新进度与停止按钮、更新日历、更新错误记录、Windows Toast 更新汇总通知。
- **历史**：去重、搜索、未读完 / 不在书架筛选、一键加入书架、清空历史；支持无痕阅读模式，无痕期间阻止写入阅读元数据。

### 图源与扩展

- **聚合全局搜索**：自定义图源选择与优先级顺序，结果顺序可控。
- **扩展仓库与插件管理**：支持 HTTPS JSON、gzip JSON 与二进制 ProtoBuf 索引；仓库面板支持语言 / 状态 / NSFW 筛选与本地 APK / JAR 导入（自动提取图标与元数据）。已回归经典 Yomihime 交互体验，移除仓库信任固定与安装信任弹窗。
- **`.hime` 应用拓展框架**（实验性功能）：与漫画图源 APK/JAR 分开管理，支持自定义主题背景、多语言包扩展、声明式页面与受限 `hime-script/1` 沙盒脚本（逐次 RPC 权限门控），提供安装预览、权限变更重授、回滚、安全模式自动停用与日志查看。开发文档见 [docs/HIME_PLUGIN_GUIDE_zh-CN.md](docs/HIME_PLUGIN_GUIDE_zh-CN.md)，规范见 `docs/hime/`。
- **网络与验证**：每 worker 隔离 OkHttp 磁盘缓存、Zstd / Brotli / Gzip 压缩、代理透传、全局自定义 User-Agent、保守请求节流与瞬态 GET 重试；恢复 Keiyoushi 扩展所需的具名 OkHttp 拦截器；内置 Windows WebView2 验证窗口与 Cookie 管理器，支持内联章节 HTML 基址加载。

> 图源插件（APK / JAR）以当前 Windows 用户权限运行，无操作系统级沙箱隔离，请仅安装来自可信源的插件。

### 主机级手柄大屏模式（Xbox / PS5 / Switch）

- **全流程主机大屏界面（`PadShell`）**：覆盖书架、更新、历史、浏览、更多、详情页、快捷预览、阅读器、阅读统计、更新日历、文件浏览器与设置页；配备悬浮式 `LB / RB` 主页签栏、底部按键功能提示栏与可自定义的 `LT / RT` 快捷轮盘。
- **主机级焦点导航与防误操作**：物理弹簧焦点环（含轻盈抬升、呼吸光晕与确认按压脉冲），`LB / RB` 切换页签时虚标隐身驻留、进入内容后才显现；顶栏与底栏通过 `PadFocusExclude` 排除防误选；支持水平同行优先、长列表同列防回顶续滑、以及多导航器路由与页签焦点记忆（从子页按 `B` 返回原位置）。
- **详情页内联试读与阅读器手柄控制**：详情页内置双页试读区并优先响应 `LB / RB` 翻试读页；阅读器支持 `L3` 光标拖拽模式与手柄菜单/返回动画同栈同步。

### Bangumi / AniList 评分与 Komikku 风格社区推荐

- **详情页评分卡片（`BangumiCard`）**：内置 Bangumi / AniList 评分、排名与社区标签展示，支持标题智能清洗、繁简归一化与手动搜索换绑；评分面板采用原位阻尼展开动画，支持随时打断反向。
- **三模式相关推荐**：
  - **社区推荐（默认）**：参考 Komikku 架构，融合 **Bangumi** 关联作品（续集/前传/番外）及同标签高分榜单与 **AniList** 社区投票推荐，自动去重合并并对双源共同推荐项叠加共识加权；未在书架作品支持点击**一键全局搜源**（长按 / `X` 支持按中文名或原文名搜源）。
  - **书架相似**：基于多作者/画师拆分、繁简归一化 + 噪声过滤、IDF 加权题材余弦相似度、简介与标题相关性排序，避免无关同图源刷屏。
  - **跨源搜索**：实时聚合已启用在线图源并默认开启「隐藏已在书架」筛选，快速发现新漫画。

### AI 漫画翻译与实时图像增强

- **AI 漫画翻译与 MCP 工具链**：支持本地视觉 CLI 与 MCP 漫画翻译工作流，提供独立翻译活动监控窗口（`translation_activity_window`）跟踪进度与状态。
- **DirectML 与实时图像增强**：新增 DirectML GPU 加速准备脚本（`tools/prepare-onnx-directml.ps1`）；阅读器内置 6 套预设与最多 12 组自定义预设，支持锐化、降噪、清晰度、对比度、明暗调节、鲜艳度调节及拖动对比 / 长按看原图。

### 原生桌面阅读器

- **本地漫画**：图片目录、CBZ、ZIP 就地导入与自然数字排序。
- **阅读体验**：支持单页、双页对开与条漫模式，内置书签、阅读历史、无痕模式与章节加载竞态防护。
- **详情与章节管理**：作者 / 画师 / 连载状态 / 简介 / 标签、个人笔记、重复章节高亮、正序 / 倒序、多选批处理、汉化组屏蔽、刷新封面、在浏览器打开原网页与复制标题。

### 桌面端效率

- **统一动效内核（`AppMotion`）**：融合物理弹簧阻尼与原位容器形变，覆盖评分面板、弹窗、抽屉、上下文菜单、筛选面板与路由转场，全面支持随时打断反向与减弱动态效果模式。
- **便捷交互与识别**：全局快速切换（`Ctrl+K`）、右键上下文菜单、多选批量操作、语言国旗标签、图源仓库名称识别以及阅读统计与连续打卡热力图。
- **AVIF 原生解码**：优先使用 Windows WIC（`yomihime_wic.dll`），缺少系统编解码器时安全回退。

### 下载、同步与隐私

- **离线下载与导出**：FIFO 队列（暂停 / 恢复 / 取消 / 重试失败 / 清空 / 上下重排 / 重建全库下载）、受管目录隔离防误删、自定义下载目录、可选 CBZ 存储与内嵌 `ComicInfo.xml`、在资源管理器打开离线章节目录、单章节导出 CBZ / PDF、全库 CSV 导出、已安装插件导出为 `.jar`。实验性并发下载支持 `1–12` 章节 / `1–128` 全局图片并发与流式直写，并支持交接本地外部下载器（含 Mister Download Manager CLI 顺序 CBZ 流式下载）。
- **WebDAV 同步与备份**：强 ETag + `If-Match` 条件写入、原子回滚、时钟偏移检测、指数退避、连接测试与进度回调；定时自动备份默认保留最新 10 份。
- **旧版迁移**：导入 / 导出 Tachiyomi / Suwayomi `.tachibk` 备份，仅新增不覆盖。
- **追踪服务**：AniList、Bangumi、MyAnimeList、Kitsu、MangaUpdates、Shikimori、MangaBaka 共 7 大服务，支持搜索绑定、进度上报与远端拉取合并；另支持 KOReader 进度同步。
- **凭据保护**：令牌、WebDAV 密码、KOReader 凭据、站点会话与分类 PIN 均使用 Windows 当前用户 DPAPI 加密。

## 下载与安装

正式公开构建由 GitHub Actions CI 使用 Eclipse Temurin 21 构建，请前往 [Releases](https://github.com/bainiao0706/Yomihime-native/releases) 查看可用版本。下载完整 ZIP 后解压到新目录，保留同级 DLL、`data/` 与 `plugins-jvm/`，双击 `Yomihime.exe` 即可，不要覆盖旧安装目录。

> 本地用 Oracle JDK 构建的预览包仅限个人测试，不得公开再分发；公开发布包必须使用 Eclipse Temurin 21 构建并附带完整许可声明。

### 系统要求

- Windows 10 / 11（x64）
- 系统 Microsoft Edge WebView2 运行时（用于图源验证窗口）
- **单应用直接启动**：无需安装系统 Java，也无需任何服务端程序

应用数据保存在 `%APPDATA%\Yomihime\embedded-v1`，与程序目录解耦；移动程序文件夹不会带走书库。

## 与旧版 [Yomihime](https://github.com/bainiao0706/Yomihime) 的区别

| 维度 | 旧版 Yomihime（已归档） | Yomihime-native（当前主力版） |
| --- | --- | --- |
| 运行架构 | 前后端分离（界面 + 独立 `Suwayomi-Server` 服务） | **一体化原生桌面应用**，全部功能内嵌运行，无常驻服务进程 |
| 网络端口 | 依赖本地 HTTP/TCP 监听端口通信 | **0 个监听端口**，纯本地调用 |
| Java 环境 | 需要配置和运行服务端 Java 环境 | 随包裁剪 JRE 21（`plugins-jvm/`）仅按需服务兼容扩展，无需系统安装 Java |
| 浏览器验证 | 服务端托管 / 转发流程 | 原生系统 WebView2，独立 profile、按域名校验 Cookie |
| AVIF 解码 | `flutter_avif` | 优先 Windows WIC 原生硬件/系统解码，缺失时自动回退 |
| 安全与拓展 | 基础插件管理 | 受管目录隔离防误删、DPAPI 加密凭据与 PIN、`.hime` 拓展独立权限与受限 `hime-script/1` 沙盒 |
| 数据迁移 | 服务端数据库存储 | 本地 SQLite（WAL）存储；旧版数据可通过 `.tachibk` 单向迁入 |

## 系统架构

**Yomihime-native 不采用前后端分离架构。** 整个软件是一个自包含的 Windows 原生桌面程序：

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    Yomihime-native（一体式 Windows 原生应用）             │
│                                                                         │
│  · 桌面界面、书架、阅读器、实时图像增强（Flutter / Dart + 着色器）        │
│  · 本地书库、队列与凭据（内嵌 SQLite WAL + Windows DPAPI）               │
│  · 原生解码与浏览器（Windows WIC AVIF / XInput 手柄 / Microsoft WebView2）│
│  · 按需扩展示宿主（随包裁剪 Temurin 21 Runtime，仅运行兼容 APK/JAR 图源） │
└─────────────────────────────────────────────────────────────────────────┘
```

- **桌面应用主体**：Flutter / Dart（Windows x64），集成 Xbox 手柄（XInput）与 Windows 原生 Toast 通知。
- **本地存储与加密**：内嵌 SQLite（WAL 模式）与 Windows DPAPI。
- **原生媒体与浏览器**：Windows WIC 原生 AVIF 解码（回退 `flutter_avif` / `libavif` + `dav1d`）；系统 Microsoft Edge WebView2。
- **随包扩展运行库**（`plugins-jvm/`）：仅在运行 Android 图源 APK / JAR 时按需加载（Eclipse Temurin 21 JRE、AndroidCompat 兼容层、OkHttp、Jsoup、dex2jar、GraalJS 等），完整组件见 `THIRD_PARTY_LICENSES/BUNDLED-COMPONENTS.md`。

## 从源码构建

环境要求：Windows x64、Flutter、Visual Studio C++ 桌面工具链、JDK 21（公开发布请使用 Eclipse Temurin 21）、PowerShell 5.1+。

```powershell
$env:JAVA_HOME = '<path-to-jdk-21>'
$env:Path = "$env:JAVA_HOME\bin;$env:Path"

Push-Location backend
.\gradlew.bat -Pembedded :reader-runtime:clean :reader-runtime:installDist :reader-runtime:fixtureJar -x ktlintFormat
Pop-Location

Push-Location frontend_flutter
flutter pub get
flutter build windows --release --no-pub -t lib/main.dart
Pop-Location

# Debug、Profile 和 Release 构建均会自动编译、打包并检查 plugins-jvm。

$dir = (Resolve-Path frontend_flutter/build/windows/x64/runner/Release).Path
Copy-Item LICENSE,NOTICE,CHANGES.md,EMBEDDED.md,OFFICIAL.md,THIRD_PARTY_LICENSES $dir -Recurse -Force
Remove-Item "$dir\yomihime_wic.lib","$dir\yomihime_wic.exp" -ErrorAction SilentlyContinue
```

运行测试时，设置 `YOMIHIME_PLUGIN_BUNDLE=$dir\plugins-jvm`（可选 `YOMIHIME_TEST_APK`、`YOMIHIME_TEST_AVIF`），将 `$dir` 加入 `Path` 后在 `frontend_flutter/` 执行 `flutter test --no-pub`。

CI 正式构建见 `.github/workflows/build.yml`：固定使用 Eclipse Temurin 21，并随包附带 `LICENSE`、`NOTICE`、`CHANGES.md`、`EMBEDDED.md` 与 `THIRD_PARTY_LICENSES`。

## 已知限制

- 个别站点可能对桌面端 WebView2 执行拦截，相关图源的实站阅读可能受限；本项目不做绕过处理。
- Windows WebView2（`flutter_inappwebview_windows`）对 `WebResourceRequested` 硬编码 `isForMainFrame = true`（已标记 `mainFrameReliable: false`），JS Bridge 为异步 `Promise`，无隔离脚本世界。
- `.hime` 拓展当前为解释器级 `hime-script/1` 受限沙盒（非完整 QuickJS VM 或 OS 进程级沙盒），按设计禁止任意 Dart/DLL/FFI、网络、文件系统、SQLite、令牌与系统进程调用。
- WebDAV、KOReader、7 大追踪服务与真实 `IDMan.exe` / 外部下载器在真实个人账号与实站环境下的联调状态以实际环境为准。
- 图源插件（APK / JAR）无操作系统级沙箱隔离，请仅安装可信来源的插件。

## 适合谁

- 想在 Windows 上获得类似 Komikku / Mihon 一站式体验、告别复杂配置的一体化软件使用者；
- 同时管理大量跨图源在线漫画与本地下载章节的重度追更用户；
- 习惯宽屏阅读、右键菜单、键盘快捷键，或用 Xbox 手柄翻页的桌面用户；
- 重视阅读隐私、本地离线备份与多设备进度同步的个人用户。

## 致谢

- [PicaComic](https://github.com/bainiao0706/PicaComic) —— 阅读器外壳与部分底层代码来源（MIT）
- [Komikku](https://github.com/komikku-app/komikku) —— 功能与交互设计参考（Apache-2.0）
- [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server) —— AndroidCompat 与图源扩展运行核心来源（MPL-2.0）
- [Yomihime（旧版）](https://github.com/bainiao0706/Yomihime) —— 前代仓库（已归档，现已整体演进至本仓库）
- Tachiyomi / Mihon 生态与所有扩展作者

## 声明

Yomihime-native 本身不提供任何漫画内容。所有内容均由用户自行安装的第三方扩展提供，内容的合法性与版权归其各自权利人所有，请在遵守当地法律法规的前提下使用。

## 许可证

Yomihime-native 自有代码以 **Apache License 2.0** 发布（见根目录 [LICENSE](LICENSE)）。项目同时基于多个开源项目构建，各上游部分遵循其原始许可证，完整归属见 [NOTICE](NOTICE)、[CHANGES.md](CHANGES.md)、[EMBEDDED.md](EMBEDDED.md) 与 `THIRD_PARTY_LICENSES/`：

- **PicaComic**（MIT）：原始版权与许可声明保留在 `frontend_flutter/LICENSE` 与 `THIRD_PARTY_LICENSES/PicaComic-MIT.txt`。
- **Suwayomi-Server**（MPL-2.0）：`backend/` 下衍生文件保留 MPL-2.0，许可文本见 `backend/LICENSE` 与 `THIRD_PARTY_LICENSES/Suwayomi-Server-MPL-2.0.txt`。
- **Komikku**（Apache-2.0）：许可文本见 `THIRD_PARTY_LICENSES/Komikku-Apache-2.0.txt`。
- **Eclipse Temurin 21 JRE**（GPL-2.0 with Classpath Exception）：正式构建随包附带 `plugins-jvm/jre/legal/` 许可文件。

---

<div align="center">
<sub>Yomihime-native —— 在桌面上，好好读漫画。</sub>
</div>
