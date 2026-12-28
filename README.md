<div align="center">

<img src="docs/images/icon.png" width="128" alt="Yomihime icon">

# Yomihime-native

**面向 Windows x64 的独立原生漫画阅读器与图源管理客户端**

解压即用，无需安装系统 Java，也无需手动配置后端服务：
多图源聚合搜索、书架与更新管理、桌面阅读、离线下载、同步与隐私保护，一应俱全。

[![Release](https://img.shields.io/badge/release-v1.0.4-ff69b4)](https://github.com/bainiao0706/Yomihime-native/releases/tag/v1.0.4)
[![Platform](https://img.shields.io/badge/platform-Windows%20x64-blue)](#系统要求)
[![Flutter](https://img.shields.io/badge/Flutter-Windows-02569B?logo=flutter)](#技术架构)
[![Backend](https://img.shields.io/badge/backend-Embedded%20SQLite%20%2B%20Java%2021%20worker-orange)](#技术架构)

[下载](#下载与安装) · [v1.0.4 更新](#v104-更新亮点) · [功能](#核心功能) · [截图](#截图) · [构建](#从源码构建) · [致谢](#致谢)

</div>

---

## 简介

Yomihime-native 由 [Yomihime](https://github.com/bainiao0706/Yomihime) 演进而来。旧版采用 Flutter 前端 + 独立 `Suwayomi-Server` 后端的架构；native 版彻底脱离常驻后台服务与本地 HTTP/TCP 端口，改为进程内 Dart + SQLite + 按需启动的随包 Java 21 stdio worker，并使用 Windows WebView2 与原生 WIC AVIF 解码。

它解决桌面端看漫画的三个痛点：

1. **桌面端缺少体验接近移动端 Komikku / Mihon 的原生阅读器**；
2. **多站点看漫要频繁切换网站**，或为单个图源单独写适配代码；
3. **大屏、宽屏、竖屏分屏以及键鼠 / 手柄操作**缺少针对性优化。

安装通用 Tachiyomi / Mihon / Komikku 生态扩展后，即可跨源聚合搜索、统一管理书架与阅读进度；也可以直接导入本地图片目录、CBZ 与 ZIP 漫画。

更细的内置版使用说明见 [EMBEDDED.md](EMBEDDED.md)。

## 截图

> 注：以下界面预览图在沙盒环境中使用原创模拟封面、示例章节与测试数据渲染，不含任何第三方版权图片或真实账号信息。

| 书架 | 漫画详情 |
| --- | --- |
| ![书架](docs/images/library.png) | ![漫画详情](docs/images/detail.png) |

| 双页对开阅读与图像增强 | 单页阅读 |
| --- | --- |
| ![双页对开阅读与图像增强](docs/images/reader-double.png) | ![单页阅读](docs/images/reader-single.png) |

| 图源与聚合搜索 | 实验性功能与 `.hime` 拓展 |
| --- | --- |
| ![图源与聚合搜索](docs/images/search.png) | ![实验性功能与 .hime 拓展](docs/images/settings.png) |

## v1.0.4 更新亮点

相对 `v1.0.3` 及早期原生版基线，`v1.0.4` 完成了一次跨 UI、下载引擎、拓展生态与底层稳定性的大版本升级：

- **经典五栏桌面布局与多语言引导**：恢复经典书架 / 更新 / 浏览 / 插件 / 更多布局；首次引导页与书架自动适配宽/窄窗体并移除内部引擎术语；自动检测系统语言并内置多语言选择与回退机制；统一设置页稳定 ID 导航与搜索。
- **真实高并发下载与本地下载器交接**：内置下载调度器支持 `1–12` 章节 / `1–128` 全局图片并发、流式零 Base64 直写与 HTTP `429 Retry-After` 释放许可退避；支持自由选择本地外部下载器并自定义章节交接参数，集成 Mister Download Manager CLI 顺序 CBZ 流式下载与偏好变更保活，离线章节支持直接在资源管理器打开目录。
- **实验性功能与 `.hime` 应用拓展框架**：在「关于」页连续点击版本号 10 次即可解锁「实验性功能」；新增独立于图源 APK/JAR 的 `.hime` 应用拓展机制，支持主题背景、多语言包扩展、声明式功能页与受限 `hime-script/1` 沙盒，附 3 个可安装示例包（`night_study_bg`、`reading_timer`、`zh_hk_locale`）及 [中文开发教程](docs/HIME_PLUGIN_GUIDE_zh-CN.md)。
- **图像增强升级**：在阅读器内新增快捷面板并与设置页实时联动；新增降噪、明暗（Gamma）、自定义预设（最多 12 组）、重做、预览图平移与长按对比原图。
- **图源生态、备份与引擎稳定性优化**：移除插件仓库信任固定与安装信任弹窗以回归经典操作体验；修复仓库目录拉取与本地 APK/JAR 图标及元数据提取；修复图源设置摘要占位符重叠、重复值显示与数值滑块；恢复 Keiyoushi 扩展所需的具名 OkHttp 拦截器；批量书架查询、SQLite 索引与封面 LRU 缓存；完善 WebView2 能力上报与内联章节 HTML 基址加载；保护共享书库目录并修复 `.tachibk` 备份字段往返完整性；对齐 Windows 版本元数据至 `1.0.4+46210`。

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

### 原生桌面阅读器

- **本地漫画**：图片目录、CBZ、ZIP 就地导入与自然数字排序。
- **阅读体验**：复用成熟阅读器，支持书签、阅读历史与无痕模式；支持 Xbox 手柄（XInput）方向键与肩键（`LB` / `RB`）导航。
- **详情与章节管理**：作者 / 画师 / 连载状态 / 简介 / 标签、个人笔记、重复章节高亮、正序 / 倒序、多选批处理、汉化组屏蔽、刷新封面、离线相关推荐、在浏览器打开原网页、复制标题。

### 桌面端效率

- **全局快速切换（Ctrl+K）**：快速搜索书架作品与图源。
- **右键上下文菜单**与多选批量操作，贴合桌面端操作习惯。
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
- 无需安装系统 Java，也无需单独运行后端服务

应用数据保存在 `%APPDATA%\Yomihime\embedded-v1`，与程序目录解耦；移动程序文件夹不会带走书库。

## 与旧 Yomihime 的区别

| 维度 | 旧 Yomihime | Yomihime-native |
| --- | --- | --- |
| 后端架构 | 依赖独立 `Suwayomi-Server` 常驻后台服务 | 内置 SQLite + 按需随包 Java 21 stdio worker，无常驻守护进程 |
| 网络端口 | 本地监听 HTTP/TCP 端口 | 0 个本地监听端口，纯 stdin/stdout 管道通信 |
| Java 依赖 | 需运行服务器环境 | 随包 `jlink` 裁剪 JRE 21，无需系统安装 Java |
| 浏览器验证 | 后端内置 / 外置流程 | 原生 Windows WebView2，隔离 profile、按域名校验 Cookie |
| AVIF 解码 | `flutter_avif` | 优先 Windows WIC 原生解码，失败安全回退 |
| 安全与隔离 | 基础插件管理 | 受管目录隔离防误删、DPAPI 加密凭据与 PIN、`.hime` 拓展独立权限与受限 `hime-script/1` 沙盒 |
| 远程服务模式 | 支持连接远程 Suwayomi | 聚焦纯本地独立运行；旧版数据可通过 `.tachibk` 单向迁入 |

## 技术架构

```
┌──────────────────────────────┐   stdin/stdout（无监听端口）   ┌──────────────────────────────┐
│  Flutter 前端（Windows x64）   │  ◄────────────────────────►  │  随包 Java 21 worker（按需）   │
│  · 书架 / 阅读器 / 设置        │                              │  · 通用扩展（APK / JAR）运行   │
│  · SQLite 本地书库             │                              │  · 图源抓取 / 网络与 Cookie    │
│  · WebView2 / WIC AVIF 解码    │                              │  · 隔离缓存 / 类加载隔离       │
│  · 键鼠 / Xbox 手柄 / DPAPI    │                              │                              │
└──────────────────────────────┘                              └──────────────────────────────┘
```

- **前端与桌面壳**：Flutter / Dart（Windows x64），XInput 手柄服务、PowerShell WinRT Toast 通知。
- **本地存储与加密**：SQLite（WAL），Windows DPAPI。
- **原生解码与浏览器**：Windows WIC 原生 AVIF 解码（回退 `flutter_avif` / `libavif` + `dav1d`）；系统 Microsoft Edge WebView2。
- **随包图源运行时**（`plugins-jvm/`）：Eclipse Temurin 21 JRE（CI `jlink` 裁剪）、Kotlin、OkHttp、Jsoup、dex2jar、GraalJS、Google `apksig` 等，完整清单见 `THIRD_PARTY_LICENSES/BUNDLED-COMPONENTS.md`。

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

.\tools\bundle-extensions.ps1

$dir = (Resolve-Path frontend_flutter/build/windows/x64/runner/Release).Path
Copy-Item LICENSE,NOTICE,CHANGES.md,EMBEDDED.md,THIRD_PARTY_LICENSES $dir -Recurse -Force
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

- 想在 Windows 上获得类似 Komikku / Mihon 一站式体验、又不想维护独立后端服务的漫画读者；
- 同时管理大量跨图源在线漫画与本地下载章节的重度追更用户；
- 习惯宽屏阅读、右键菜单、键盘快捷键，或用 Xbox 手柄翻页的桌面用户；
- 重视阅读隐私、本地离线备份与多设备进度同步的个人用户。

## 致谢

- [PicaComic](https://github.com/bainiao0706/PicaComic) —— 前端阅读器外壳与部分底层代码来源（MIT）
- [Komikku](https://github.com/komikku-app/komikku) —— 功能与交互设计参考（Apache-2.0）
- [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server) —— 扩展运行时与后端核心来源（MPL-2.0）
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
