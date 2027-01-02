# AI用量 Windows 版（Tauri 2 · 开源双模）

支持两种运行模式，可在应用「设置」中随时切换：

1. **本机完整模式（默认）**
   - 直接在 Windows 调用官方 `agy usage --json` 与 `codex -s read-only -a never app-server`（JSON-RPC），零私有接口、零后台扫号。
   - 继承 Windows 系统注册表代理（`Internet Settings`），子进程隐藏黑框（`CREATE_NO_WINDOW`）。
   - 多账号凭据使用 **Windows DPAPI** 加密存储在 `%USERPROFILE%\.claudebar\antigravity-vault\`，仅当前 Windows 用户可解。
   - 监听 `%USERPROFILE%\.gemini\antigravity-cli\` 目录变化，退出/切号防抖 1.2s 自动补刷刚离开的账号。
   - 应用内「+ 添加账号（已隔离）」支持拦截自动弹浏览器并一键「复制链接」到任意浏览器授权。
   - 多账号台账（`%USERPROFILE%\.claudebar\antigravity-ledger.json`）与 Codex 历史快照（`%USERPROFILE%\.claudebar\codex-history.json`）格式与 macOS 版 100% 兼容。

2. **远程看板模式（零凭据）**
   - 只读访问 Mac 主机 `AI用量` LocalAPI 的 `/ledger` 接口（可配 `ssh -N -L 19848:127.0.0.1:19848 mac` 或 `tailscale serve`）。
   - 不在 Windows 保存任何 OAuth 凭据或登录态，多设备风险最低。

> 另附免编译的 Python 轻量托盘伴侣：[tray-viewer/README.md](tray-viewer/README.md)。

## 本地构建

```powershell
# 前置：Node.js 20+、Rust stable (MSVC)、WebView2 Runtime（Win11 自带）
cd windows
.\scripts\build-windows.ps1
```

产物位于 `windows/src-tauri/target/release/bundle/nsis/`（`-setup.exe`）和 `msi/`（`.msi`）。
