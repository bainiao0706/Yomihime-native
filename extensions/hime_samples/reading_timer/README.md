# 阅读计时器 (reading_timer)

Yomihime `.hime` v1 声明式页面与脚本示例插件（`org.yomihime.sample.reading_timer`）。

## 权限
- `page.register`：注册声明式计时器页面 `pages/timer.json`
- `storage.local`：持久化 `elapsedSeconds`、`goalMinutes` 与 `sessions`
- `script.run`：执行 `hime-script/1` 脚本 `scripts/timer_logic.json`
- `events.read`：读取阅读相关事件上下文
- `nav.open`：通过按钮跳转到应用设置页

## 功能
- 实时计时（开始 / 暂停并保存 / 清零）
- 每日阅读目标输入与达成状态条件提示
- 通过 `recordSession` 脚本处理器记录本次阅读会话并持久化到本地存储
- 一键打开应用设置
