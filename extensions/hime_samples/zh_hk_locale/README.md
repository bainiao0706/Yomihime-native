# 繁體中文（香港）語言包 (zh_hk_locale)

Yomihime `.hime` v1 语言包示例插件（`org.yomihime.sample.zh_hk`）。

## 权限
- `i18n.extend`：注册并扩展 `zh-HK` 界面语言

## 包含内容
- `manifest.json`：声明 `locales["zh-HK"]`，回退语言为 `zh_TW`
- `locales/zh-HK.json`：提供 28 个常用 Yomihime UI 词条的香港繁体中文翻译

为验证缺失词条的回退机制，部分词条（如「导出」「分享」「暂停」「重试」等）被刻意省略，在运行时将自动回退至 `zh_TW` 或原始键名。
