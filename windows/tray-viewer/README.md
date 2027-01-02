# Windows 轻量托盘伴侣（只读看板）

最轻、风控最低的 Windows 方案：**零 OAuth、零凭据、零本地 CLI**。  
只在 Windows 托盘绘制 Mac 主机上的最新剩余百分比，左键直接打开深色网页看板。

## 前置准备

1. 在 Mac 版 **AI用量** 设置中开启 **LocalAPI**（默认监听 `127.0.0.1:19848`）。
2. 在 Windows 通过 SSH 端口转发（推荐，保持 LocalAPI 仅 loopback）把 Mac 端口映到本机：
   ```powershell
   ssh -N -L 19848:127.0.0.1:19848 mac
   ```
   （或使用 `tailscale serve` 暴露内网 HTTPS 入口）

## 运行

```powershell
pip install -r requirements.txt
python ai_usage_tray.py --url http://127.0.0.1:19848
```
