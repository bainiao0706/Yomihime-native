<div align="center">

<img src="docs/images/icon.png" width="128" alt="Yomihime icon">

# Yomihime-native

**面向 Windows x64 的独立原生漫画阅读器与图源管理客户端**

解压即用，无需安装系统 Java，也无需手动配置后端服务：
多图源聚合搜索、书架与更新管理、桌面阅读、离线下载、同步与隐私保护，一应俱全。

[![Platform](https://img.shields.io/badge/platform-Windows%20x64-blue)](#系统要求)
[![Flutter](https://img.shields.io/badge/Flutter-Windows-02569B?logo=flutter)](#技术架构)
[![Backend](https://img.shields.io/badge/backend-Embedded%20SQLite%20%2B%20Java%2021%20worker-orange)](#技术架构)

[下载](#下载与安装) · [功能](#核心功能) · [截图](#截图) · [构建](#从源码构建) · [致谢](#致谢)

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

<!-- 配图待补充：截图公开前须打码敏感信息与不适宜字眼，未打码原图不要上传。 -->

| 书架 | 漫画详情 |
| --- | --- |
| _截图待补充_ | _截图待补充_ |

| 双页对开阅读 | 单页阅读 |
| --- | --- |
| _截图待补充_ | _截图待补充_ |

| 全局搜索 | 外观设置 |
| --- | --- |
| _截图待补充_ | _截图待补充_ |

## 核心功能

### 书架与追更

- **书架**：水平分类栏、网格 / 列表视图、自由列数（自动或 1–10 列）、全景封面模式、卡片角标开关（未读 / 已下载 / 图源）、顶部「继续阅读」条、右键上下文菜单、多选批量收藏 / 改分类。
- **分类、筛选、排序与统计**：多分类、三态分类筛选（包含 / 排除 / 忽略）、按分类 / 图源 / 阅读状态分组、扩展筛选与扩展排序、单分类排序记忆、隐藏分类与 DPAPI 加密 PIN 解锁、阅读统计（14 天趋势 + 12 周热力图 + 状态 / 分类分布）与重复漫画检测。
- **更新与通知**：按日期分组、未读 / 已下载筛选、批量标为已读 / 下载未读、更新进度与停止按钮、更新日历、更新错误记录、Windows Toast 更新汇总通知。
- **历史**：去重、搜索、未读完 / 不在书架筛选、一键加入书架、清空历史；支持无痕阅读模式，无痕期间阻止写入阅读元数据。

### 图源与扩展

- **聚合全局搜索**：自定义图源选择与优先级顺序，结果顺序可控。
- **扩展仓库与插件安全**：支持 HTTPS JSON、gzip JSON 与二进制 ProtoBuf 索引；仓库面板支持语言 / 状态 / NSFW 筛选。自动更新使用 Google `apksig` 执行 APK / JAR 密码学验签与发行者 SHA-256 指纹固定，校验失败时拒绝安装（fail-closed）。
- **网络与验证**：每 worker 隔离 OkHttp 磁盘缓存、Zstd / Brotli / Gzip 压缩、代理透传、全局自定义 User-Agent、保守请求节流与瞬态 GET 重试；内置 Windows WebView2 验证窗口与 Cookie 管理器。

> 插件以当前 Windows 用户权限运行，无操作系统级沙箱隔离，请仅安装来自可信源的插件。

### 原生桌面阅读器

- **本地漫画**：图片目录、CBZ、ZIP 就地导入与自然数字排序。
- **阅读体验**：复用成熟阅读器，支持书签、阅读历史与无痕模式；支持 Xbox 手柄（XInput）方向键与肩键（`LB` / `RB`）导航。
- **详情与章节管理**：作者 / 画师 / 连载状态 / 简介 / 标签、个人笔记、重复章节高亮、正序 / 倒序、多选批处理、汉化组屏蔽、刷新封面、离线相关推荐、在浏览器打开原网页、复制标题。

### 桌面端效率

- **全局快速切换（Ctrl+K）**：快速搜索书架作品与图源。
- **右键上下文菜单**与多选批量操作，贴合桌面端操作习惯。
- **AVIF 原生解码**：优先使用 Windows WIC（`yomihime_wic.dll`），缺少系统编解码器时安全回退。

### 下载、同步与隐私

- **离线下载与导出**：FIFO 队列（暂停 / 恢复 / 取消 / 重试失败 / 清空 / 上下重排 / 重建全库下载）、受管目录隔离防误删、自定义下载目录、可选 CBZ 存储与内嵌 `ComicInfo.xml`、单章节导出 CBZ / PDF、全库 CSV 导出、已安装插件导出为 `.jar`。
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
| 安全与验签 | 基础插件管理 | `apksig` 验签 + 指纹固定 fail-closed、受管目录隔离、DPAPI 加密凭据与 PIN |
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
- WebDAV、KOReader 与追踪服务的真实个人账号联调状态以各服务实际可用性为准。
- 插件无操作系统级沙箱隔离，请仅安装可信来源的插件。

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
