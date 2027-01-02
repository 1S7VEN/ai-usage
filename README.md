# AI用量

> **来源与二次开发声明**：本项目基于开源项目 [tddworks/ClaudeBar](https://github.com/tddworks/ClaudeBar)（Apache License 2.0）进行二次开发，主要面向中文界面、品牌图标、Antigravity 多账号自动刷新池与本地进销存/开发场景定制；完整保留上游版权声明与 [NOTICE](NOTICE)。

一站式 macOS 菜单栏 AI 编程助手额度与用量监控工具，基于开源项目 [tddworks/ClaudeBar](https://github.com/tddworks/ClaudeBar)（Apache-2.0）进行 UI、图标、多账号增强与全量简体中文化二次定制。

## 下载与安装（macOS Apple Silicon）

1. 前往 [Releases 最新版本](https://github.com/1S7VEN/ai-usage/releases/latest) 下载 **`AI-Usage-macOS-arm64.zip`**。
2. 解压后将 `AI用量.app` 拖入 `/Applications`（应用程序）目录。
3. 本构建采用本机 ad-hoc 签名，首次打开如遇 macOS 提示“无法验证开发者/已损坏”，在终端执行一次：

```bash
xattr -cr /Applications/AI用量.app
open -a /Applications/AI用量.app
```

> 仅支持 macOS（Apple Silicon `arm64`）。应用内部名称与凭据与原版完全隔离，可与原版 `ClaudeBar.app` 共存互不覆盖。

## 核心定制特性

- **全量简体中文界面**：主弹窗、总览页、排行榜、用量回顾报表、HTML 导出报告与全部 12 个设置面板及弹窗均已中文化。
- **独立标识与钥匙串隔离**：Bundle ID 为 `com.one7.ai-usage`（URL Scheme：`aiusage://`，兼容 `claudebar://`），独立钥匙串服务 `com.one7.ai-usage.credentials`。
- **菜单栏智能切换**：总览模式下默认显示 **AI** 图标；选中具体服务商后立即切换为对应服务商图标与配额读数。
- **全新品牌图标与配色**：使用 `scripts/generate-brand-icons.swift` 生成专属 **AI用量** 圆角矩形图标与菜单栏矢量图标，优化默认深色（Obsidian Slate）/ 浅色（Porcelain Cool）主题与进度条配色。
- **多账号与 Antigravity 支持**：
  - 支持 Claude / Codex 原生多账号浏览器登录；
  - 优先使用 `agy` CLI 凭据（`service: "gemini", account: "antigravity"`），自动识别并拦截 VS Code 凭据返回 `GOOGLE_TOS_NOT_SUPPORTED_BY_CLIENT` 的假 100% 占位数据；
  - 支持弹窗内一键拉起终端登录 `agy` 并在授权后自动轮询刷新；
  - 内置 **Antigravity 多账号自动刷新池**：点「`+ 添加账号`」无需手动 `/logout`，每个账号绑定一次即安全存入 macOS 钥匙串专属保险库（`com.one7.ai-usage.antigravity-vault`，硬盘不落明文 Token），此后每次打开弹窗、手动刷新或后台轮询都会自动同步所有已绑定账号的实时余量与重置倒计时（Token 过期自动静默续期）；非敏感台账快照保存在 `~/.claudebar/antigravity-ledger.json`。

## 从源码构建

需要 macOS + Xcode + [Tuist](https://tuist.io)：

```bash
./scripts/build-local.sh
```

如需重新生成品牌图标：

```bash
swift scripts/generate-brand-icons.swift
```

GitHub 仅用于源码同步、版本管理和 Release 发布。推送到 main 不触发编译。脚本在 Apple Silicon Mac 本地完成 Release 构建、临时签名和校验，在 dist/ 中生成 AI-Usage-macOS-arm64.zip 和 AI-Usage-macOS-arm64.dmg。发布时手动选择对应提交并上传本地生成的文件。脚本不会推送、发布或公证。

## 开源协议与致谢

本项目基于 [tddworks/ClaudeBar](https://github.com/tddworks/ClaudeBar) 开发，继续遵循 [Apache License 2.0](LICENSE) 开源协议，保留原始版权声明与 [NOTICE](NOTICE)。

## Windows 支持（开源双模 + 轻量托盘伴侣）

- **Tauri 2 完整 Windows 版**（`windows/`）：支持「本机完整模式」（官方 `agy` / `codex` CLI + DPAPI 多号加密保险箱 + 目录监听自动补刷）与「远程看板模式」（只读连接 Mac 主机 LocalAPI `/ledger`）。详见 [windows/README.md](windows/README.md)。
- **轻量 Python 托盘伴侣**（`windows/tray-viewer/`）：零凭据、零 OAuth，托盘直接显示剩余百分比，点击打开 Mac LocalAPI `/dashboard` 网页看板。详见 [windows/tray-viewer/README.md](windows/tray-viewer/README.md)。
- **Mac 只读网页看板**：开启 LocalAPI 后访问 `http://127.0.0.1:19848/dashboard`（数据接口 `/ledger`）。
- **Windows 自动打包**：`.github/workflows/build-windows.yml` 仅在打 `v*` 标签或手动触发（`workflow_dispatch`）时运行（公开仓免费）。
