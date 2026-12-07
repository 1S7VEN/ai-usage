# AI用量

一站式 macOS 菜单栏 AI 编程助手额度与用量监控工具，基于开源项目 [tddworks/ClaudeBar](https://github.com/tddworks/ClaudeBar)（Apache-2.0）进行 UI、图标与品牌中文化二次定制。

## 定制内容

- **应用名称与标识**：应用显示名称改为 **AI用量**，Bundle ID 为 `com.one7.ai-usage`（URL Scheme：`aiusage://`，同时兼容 `claudebar://`），可与原版独立共存。
- **全新图标与视觉风格**：
  - 使用 `scripts/generate-brand-icons.swift` 生成全新 **AI用量** 圆角矩形 macOS 图标与菜单弹窗 Logo（深海曜石底色 + 青翠渐变弧形配额环 + 阶梯用量柱 + 星芒标识）。
  - 重新调校默认深色（Obsidian Slate）与浅色（Porcelain Cool）主题色板，采用青绿（Cyan/Emerald）遥测风格与更清晰的进度条比例。
- **中文界面**：弹窗主操作区、总览页、设置侧边栏及常用设置面板（通用、外观、菜单栏、更新、关于）已中文化。
- **自动构建**：通过 `.github/workflows/build-macos.yml` 在 GitHub Actions (`macos-26`) 自动完成 Tuist + Xcode Release (`arm64`) 构建并打包 `AI用量.app`。

## 本地重新生成图标

```bash
swift scripts/generate-brand-icons.swift
```

## 构建与安装

每次推送到 `main` 分支会触发 GitHub Actions 工作流 **Build AI用量 (macOS)**，构建产物为 `AI-Usage-macOS-arm64.zip`（内含 `AI用量.app`）。

下载解压后移入 `/Applications/AI用量.app`，如首次打开遇到隔离属性提示可运行：

```bash
xattr -cr /Applications/AI用量.app
open -a /Applications/AI用量.app
```

## 开源协议与致谢

本项目基于 [tddworks/ClaudeBar](https://github.com/tddworks/ClaudeBar) 开发，继续遵循 [Apache License 2.0](LICENSE) 开源协议，保留原始版权声明与 [NOTICE](NOTICE)。
