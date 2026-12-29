# Yomihime 官方来源与下载校验

| 用途 | 官方地址 |
| --- | --- |
| 官网 | [yomihime.org](https://yomihime.org/) |
| 源码与问题反馈 | [github.com/bainiao0706/Yomihime-native](https://github.com/bainiao0706/Yomihime-native) |
| Windows 发行包 | [GitHub Releases](https://github.com/bainiao0706/Yomihime-native/releases) |

即使在其他平台看到相同的项目名称、头像或这份说明，也请先核对地址栏里的域名、仓库所有者和仓库名。第三方副本不会因复制了这份说明而成为官方渠道。

## 给镜像平台与转载者

本项目谢绝未经维护者同意的自动搬运、全量镜像、定时同步及安装包转存。请 Gitee（码云）、GitCode、CSDN、腾讯旗下平台及其他第三方站点优先链接上方原仓库和发行页。欢迎分享项目链接、撰写评测和使用教程。

如已建立镜像，请考虑停止同步并改为链接原仓库。若继续分发，请在显眼位置标明「非官方镜像」或「第三方修改版」，注明上游、对应版本及修改内容。请勿冒充原作者、官方发布渠道或暗示项目方背书。

这是维护者的请求，不增加许可证限制。代码的使用、修改和再分发遵循各文件适用的许可证。请按相应条款保留许可、版权及归属声明，标识修改并履行适用的源码提供义务。详见 [LICENSE](https://github.com/bainiao0706/Yomihime-native/blob/main/LICENSE)、[NOTICE](https://github.com/bainiao0706/Yomihime-native/blob/main/NOTICE) 和 [第三方许可](https://github.com/bainiao0706/Yomihime-native/tree/main/THIRD_PARTY_LICENSES)。

**Mirror operators** — Please link to [the upstream repository](https://github.com/bainiao0706/Yomihime-native) instead of automatically mirroring this project or rehosting binaries. Please identify independent copies as unofficial and do not imply endorsement. This request does not change any license rights or obligations.

## 校验 Windows 下载包

1. 从上方官方发行页打开与下载包对应的版本。找到 `Yomihime-Windows-x64.zip` 的 SHA-256，或从同一官方页面下载 `Yomihime-Windows-x64.zip.sha256` 并用记事本查看。
2. 在 ZIP 所在文件夹打开 PowerShell，运行下方命令。若下载时改了文件名，请相应调整路径。
3. 核对完整的 64 位十六进制值，忽略大小写。若不一致，先不要运行，请核实版本并从官方发行页重新下载。

```powershell
(Get-FileHash -LiteralPath '.\Yomihime-Windows-x64.zip' -Algorithm SHA256).Hash
```

请独立访问官方发行页。若 ZIP 和校验值都来自同一个第三方站点，两者可能同时被替换。校验值用于比对文件内容，不能代替发布者数字签名。

## 反馈疑似冒充或篡改

请在[原仓库 Issues](https://github.com/bainiao0706/Yomihime-native/issues) 提供页面链接、发现时间和去除个人信息后的截图。下载包有差异时，可附版本、文件名和 SHA-256。请勿公开账号凭据、私人文件或可疑安装包。
