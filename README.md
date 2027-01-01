<div align="center">

<img src="docs/images/icon.png" width="120" alt="Yomihime icon">

# Yomihime-native

Windows 上的桌面漫画阅读器，解压就能用。

[![Release](https://img.shields.io/badge/release-v0.0.2-ff69b4)](https://github.com/bainiao0706/Yomihime-native/releases/tag/v0.0.2)
[![Platform](https://img.shields.io/badge/platform-Windows%20x64-blue)](#系统要求)
[![License](https://img.shields.io/badge/license-Apache--2.0-green)](LICENSE)

[官网](https://yomihime.org/) · [下载](https://github.com/bainiao0706/Yomihime-native/releases/tag/v0.0.2) · [截图](#截图) · [v0.0.2 变化](#v002-变化) · [功能](#功能) · [从源码构建](#从源码构建)

</div>

> **官方来源**：请从 [GitHub 原仓库](https://github.com/bainiao0706/Yomihime-native) 或 [yomihime.org](https://yomihime.org/) 下载，谢绝自动镜像搬运。下载后建议用同页的 `.sha256` 文件核对校验值，详情见 [OFFICIAL.md](OFFICIAL.md)。

## 简介

Yomihime-native 是由旧版 [Yomihime](https://github.com/bainiao0706/Yomihime) 重写而来的桌面版。旧版需要另外跑一个 `Suwayomi-Server` 服务端，从 `v0.0.1` 开始改成单应用运行：书架、本地 SQLite 库、阅读器、下载队列、WebDAV 和追踪同步都在程序内部完成，不占本地监听端口，也不需要你自己装 Java。

为了兼容 Tachiyomi / Mihon / Komikku 社区的 APK / JAR 图源插件，包里带了一份裁剪后的 Java 运行时（`plugins-jvm/`），只在加载图源插件时按需启动。不装插件的话，直接导入本地图片目录、CBZ 或 ZIP 也能用。更多底层说明见 [EMBEDDED.md](EMBEDDED.md)。

## 截图

下面所有截图均在测试环境里用原创模拟封面和示例数据渲染，不含第三方版权图片或个人账号信息。

### 键鼠模式

| 书架 | 漫画详情 |
| --- | --- |
| ![书架](docs/images/library.png) | ![漫画详情](docs/images/detail.png) |

| 双页对开与图像增强 | 单页阅读 |
| --- | --- |
| ![双页对开与图像增强](docs/images/reader-double.png) | ![单页阅读](docs/images/reader-single.png) |

| 图源与聚合搜索 | 设置与 `.hime` 拓展 |
| --- | --- |
| ![图源与聚合搜索](docs/images/search.png) | ![设置与 .hime 拓展](docs/images/settings.png) |

### 手柄模式与新页面

| 手柄书架 | 详情页与试读 |
| --- | --- |
| ![手柄书架](docs/images/console-library.png) | ![详情页与试读](docs/images/console-detail.png) |

| 社区推荐 | 阅读统计 |
| --- | --- |
| ![社区推荐](docs/images/community-recommendations.png) | ![阅读统计](docs/images/console-stats.png) |

| 外观设置 | 手柄与系统设置 |
| --- | --- |
| ![外观设置](docs/images/console-appearance.png) | ![手柄与系统设置](docs/images/console-settings.png) |

## v0.0.2 变化

相比 `v0.0.1`，这一版主要改了下面这些地方：

- **手柄大屏模式**：书架、详情、快捷预览、阅读器、统计、更新日历、文件浏览和设置页都适配了 Xbox 手柄操作。加了快捷轮盘（`LT / RT`）、返回原焦点位置记忆、水平同行优先导航、长列表继续往下滑不弹回顶部；`LB / RB` 在详情页优先翻试读页，在主界面切页签时焦点框会先隐藏，推方向键进内容再显示。
- **Bangumi / AniList 评分卡片**：详情页可以看评分、排名和标签，也能手动搜条目换绑；展开和收起加了平滑过渡，随时可以打断。
- **相关推荐重做**：参考 Komikku 改成「社区推荐 / 书架相似 / 跨源搜索」三种模式。社区推荐合并了 Bangumi 关联条目、同标签高分作品和 AniList 投票推荐，默认隐藏书架里已有的，点开未收藏的作品直接跳全局搜源。本地推荐改成了按作者、归一化题材和简介匹配，不再拿无关同图源漫画凑数。
- **AI 漫画翻译与图像增强**：加了本地视觉 CLI 和 MCP 翻译流程，附带独立的翻译进度窗口；补了 DirectML GPU 加速准备脚本；继续修了一些阅读器加载和图片缓存问题。
- **日常体验与修复**：弹窗、抽屉、菜单和页面切换动画更跟手，也支持系统减弱动态效果。加了语言国旗角标、仓库名识别、备份完整性校验和日志脱敏。

完整代码差异见 [v0.0.1...v0.0.2](https://github.com/bainiao0706/Yomihime-native/compare/v0.0.1...v0.0.2)。

## 功能

**书架与追更**
- 网格 / 列表视图，列数自动或手动 `1–10` 列，可选全景封面和未读/已下载/图源角标
- 顶部「继续阅读」条、右键菜单、多选批量收藏与改分类
- 三态分类筛选（包含 / 排除 / 忽略）、隐藏分类与 PIN 锁（DPAPI 加密）、单分类排序记忆
- 更新页按日期分组，带更新日历、更新错误记录和 Windows Toast 通知
- 历史页去重、搜索、无痕阅读（期间不写阅读记录）
- 阅读统计（连续打卡天数、30 天热力图、阅读状态与标签分布）和重复漫画检测

**手柄大屏模式**
- 连接 Xbox 手柄后可切到大屏界面，保留按键提示栏和 `LT / RT` 快捷轮盘
- 顶栏页签和底栏提示不参与焦点选中，减少误操作
- 详情页支持双页试读，阅读器里按 `L3` 可以临时切回光标拖拽模式
- 快捷菜单、导航栏顺序和按键映射都能自定义

**图源、推荐与扩展**
- 支持 HTTPS JSON、gzip JSON、ProtoBuf 仓库索引，也能直接导入本地 APK / JAR 并提取图标和元数据
- 聚合全局搜索可自选图源和顺序
- 内置 WebView2 验证窗口与 Cookie 管理器，支持自定义 User-Agent 和代理透传
- 详情页查 Bangumi / AniList 评分与标签，推荐页支持社区推荐、本地相似和跨源搜索
- 实验性 `.hime` 应用拓展（在「设置 → 关于」连点版本号 10 次开启）：与图源插件分开管理，可做主题背景、语言包和受限脚本页面，教程见 [docs/HIME_PLUGIN_GUIDE_zh-CN.md](docs/HIME_PLUGIN_GUIDE_zh-CN.md)

> 图源插件（APK / JAR）以当前 Windows 用户权限运行，没有系统级沙箱，请只装你信任的来源。

**阅读器、翻译与图像增强**
- 本地支持图片目录、CBZ、ZIP，章节自动按自然数字排序
- 单页、双页对开、条漫模式，支持书签、重复章节提示、汉化组屏蔽、个人笔记、浏览器打开原页
- 实时图像增强内置 6 套预设，可存最多 12 组自定义预设（锐化、降噪、清晰度、对比度、明暗、鲜艳度），支持拖动对比和长按看原图
- 支持本地视觉 CLI / MCP 漫画翻译，带翻译活动进度窗
- AVIF 优先走 Windows WIC（`yomihime_wic.dll`），缺编解码器时自动回退

**下载、同步与隐私**
- 离线下载队列支持暂停、恢复、重排、重试失败、自定义目录、存为 CBZ 并写入 `ComicInfo.xml`
- 实验性并发下载最高 `12` 章节 / `128` 图片并发，也支持把任务交给本地外部下载器（含 Mister Download Manager CLI）
- 单章导出 CBZ / PDF，全库导出 CSV，已安装插件导出 `.jar`
- WebDAV 同步与定时自动备份（默认保留最新 10 份）；支持从 Tachiyomi / Suwayomi `.tachibk` 备份迁入
- 支持 AniList、Bangumi、MyAnimeList、Kitsu、MangaUpdates、Shikimori、MangaBaka 追踪服务和 KOReader 进度同步
- 令牌、WebDAV / KOReader 密码、站点会话和分类 PIN 全部用 Windows DPAPI 加密

## 下载与安装

前往 [Releases](https://github.com/bainiao0706/Yomihime-native/releases) 下载 `Yomihime-Windows-x64.zip`，完整解压到新文件夹后双击 `Yomihime.exe`。请保留同目录下的 DLL、`data/` 和 `plugins-jvm/`，不要直接覆盖旧版本目录。

- 用户数据默认存放在 `%APPDATA%\Yomihime\embedded-v1`，移动程序文件夹不会影响书库。
- 正式发行包使用 Eclipse Temurin 21 构建；如果自己用 Oracle JDK 编译，仅限本地自用测试，不要公开转发。

### 系统要求

- Windows 10 / 11（x64）
- 系统已安装 Microsoft Edge WebView2 运行时（用于图源验证窗口）

## 和旧版 Yomihime 的区别

| | 旧版 Yomihime（已归档） | Yomihime-native |
| --- | --- | --- |
| 架构 | 界面 + 独立 `Suwayomi-Server` | 单应用本地运行 |
| 本地端口 | 需要 HTTP/TCP 监听端口 | 不监听本地端口 |
| Java 环境 | 需自行准备服务端环境 | 自带裁剪版 JRE 21，仅在跑插件时启动 |
| 站点验证 | 服务端转发 | 系统原生 WebView2 |
| AVIF | `flutter_avif` | 优先 Windows WIC，缺失时回退 |
| 数据 | 服务端数据库 | 本地 SQLite（WAL），旧版可用 `.tachibk` 迁入 |

## 从源码构建

需要 Windows x64、Flutter、Visual Studio C++ 桌面工具链、JDK 21（公开发布用 Eclipse Temurin 21）和 PowerShell 5.1+。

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

$dir = (Resolve-Path frontend_flutter/build/windows/x64/runner/Release).Path
Copy-Item LICENSE,NOTICE,CHANGES.md,EMBEDDED.md,OFFICIAL.md,THIRD_PARTY_LICENSES $dir -Recurse -Force
Remove-Item "$dir\yomihime_wic.lib","$dir\yomihime_wic.exp" -ErrorAction SilentlyContinue
```

跑测试时把 `$dir` 加进 `Path`，设置 `YOMIHIME_PLUGIN_BUNDLE=$dir\plugins-jvm`（可选 `YOMIHIME_TEST_APK`、`YOMIHIME_TEST_AVIF`），然后在 `frontend_flutter/` 执行 `flutter test --no-pub`。CI 构建配置见 [.github/workflows/build.yml](.github/workflows/build.yml)。

## 已知限制

- 个别站点会拦截桌面端 WebView2，这部分图源没法保证可用，项目也不做绕过。
- Windows 版 `flutter_inappwebview_windows` 对 `WebResourceRequested` 固定返回 `isForMainFrame = true`，JS Bridge 也是异步 `Promise`，没有隔离脚本世界。
- `.hime` 拓展目前是受限解释器沙盒（禁止 Dart/FFI、网络、文件、SQLite、令牌和外部进程调用），不是操作系统进程级隔离。
- WebDAV、KOReader、各追踪服务和外部下载器在不同账号与站点下的实际表现以实测为准。
- APK / JAR 图源插件没有操作系统级沙箱，请只安装可信插件。

## 致谢

- [PicaComic](https://github.com/bainiao0706/PicaComic) —— 阅读器外壳和部分基础代码（MIT）
- [Komikku](https://github.com/komikku-app/komikku) —— 交互和推荐功能参考（Apache-2.0）
- [Suwayomi-Server](https://github.com/Suwayomi/Suwayomi-Server) —— AndroidCompat 和扩展运行核心（MPL-2.0）
- [Yomihime（旧版）](https://github.com/bainiao0706/Yomihime) —— 前代仓库（已归档）
- Tachiyomi / Mihon 生态和所有扩展作者

## 声明与许可证

Yomihime-native 本身不提供任何漫画内容，所有内容都来自用户自行安装的第三方扩展或本地文件，版权归原作者和权利方所有。

自有代码以 **Apache License 2.0** 发布（见 [LICENSE](LICENSE)）。上游组件各自遵循原有协议，明细见 [NOTICE](NOTICE)、[CHANGES.md](CHANGES.md)、[EMBEDDED.md](EMBEDDED.md) 和 `THIRD_PARTY_LICENSES/`：

- **PicaComic**（MIT）：`frontend_flutter/LICENSE`、`THIRD_PARTY_LICENSES/PicaComic-MIT.txt`
- **Suwayomi-Server**（MPL-2.0）：`backend/LICENSE`、`THIRD_PARTY_LICENSES/Suwayomi-Server-MPL-2.0.txt`
- **Komikku**（Apache-2.0）：`THIRD_PARTY_LICENSES/Komikku-Apache-2.0.txt`
- **Eclipse Temurin 21 JRE**（GPL-2.0 with Classpath Exception）：`plugins-jvm/jre/legal/`
