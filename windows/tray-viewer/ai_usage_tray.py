#!/usr/bin/env python3
"""Lightweight Windows tray viewer for AI用量 (read-only companion).

Reads the host Mac's LocalAPI `/ledger` endpoint (zero OAuth, zero credentials,
zero local CLI execution) and renders the remaining percentage directly in the
system tray icon. Clicking "打开看板" opens `<base>/dashboard` in the browser.

Usage:
    pip install -r requirements.txt
    python ai_usage_tray.py --url http://127.0.0.1:19848
"""

from __future__ import annotations

import argparse
import json
import os
import threading
import time
import urllib.request
import webbrowser
from datetime import datetime, timezone

from PIL import Image, ImageDraw, ImageFont
import pystray


def pick_percent(payload: dict) -> tuple[int | None, str]:
    ledger = payload.get("antigravityLedger") or {}
    active = (ledger.get("activeEmail") or "").lower()
    entries = ledger.get("entries") or []
    chosen = next((e for e in entries if (e.get("email") or "").lower() == active), None)
    if not chosen and entries:
        chosen = entries[0]
    if not chosen:
        return None, "AI用量（无数据）"

    now = datetime.now(timezone.utc)
    sess = None
    week = None
    for q in chosen.get("quotas") or []:
        pct = q.get("percentRemaining")
        resets_at = q.get("resetsAt")
        if resets_at:
            try:
                dt = datetime.fromisoformat(resets_at.replace("Z", "+00:00"))
                if now >= dt:
                    pct = 100
            except ValueError:
                pass
        if pct is None:
            continue
        if q.get("id") == "session":
            sess = int(round(float(pct)))
        elif q.get("id") == "weekly":
            week = int(round(float(pct)))

    if sess is None and week is None:
        return None, "AI用量"
    primary = sess if sess is not None else week
    parts = []
    if sess is not None:
        parts.append(f"会话 {sess}%")
    if week is not None:
        parts.append(f"每周 {week}%")
    return primary, "AI用量 — " + " · ".join(parts)


def make_icon(percent: int | None) -> Image.Image:
    size = 64
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    if percent is None:
        bg = (71, 85, 105, 255)
        text = "--"
    elif percent < 15:
        bg = (220, 38, 38, 255)
        text = f"{percent}"
    elif percent < 40:
        bg = (217, 119, 6, 255)
        text = f"{percent}"
    else:
        bg = (16, 185, 129, 255)
        text = f"{percent}"

    draw.rounded_rectangle((2, 2, size - 2, size - 2), radius=14, fill=bg)
    try:
        font = ImageFont.truetype("arialbd.ttf", 28 if len(text) <= 2 else 22)
    except OSError:
        font = ImageFont.load_default()
    bbox = draw.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    draw.text(((size - tw) / 2, (size - th) / 2 - 2), text, fill=(255, 255, 255, 255), font=font)
    return img


class TrayViewer:
    def __init__(self, base_url: str, interval_secs: int) -> None:
        self.base_url = base_url.rstrip("/")
        self.interval_secs = max(15, interval_secs)
        self.stop_event = threading.Event()
        self.icon = pystray.Icon(
            "ai-usage-viewer",
            make_icon(None),
            "AI用量（正在连接…）",
            menu=pystray.Menu(
                pystray.MenuItem("打开看板", self.open_dashboard, default=True),
                pystray.MenuItem("立即刷新", lambda *_: threading.Thread(target=self.refresh_once, daemon=True).start()),
                pystray.Menu.SEPARATOR,
                pystray.MenuItem("退出", self.quit),
            ),
        )

    def refresh_once(self) -> None:
        url = f"{self.base_url}/ledger"
        try:
            with urllib.request.urlopen(url, timeout=8) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            pct, title = pick_percent(data)
            self.icon.icon = make_icon(pct)
            self.icon.title = title
        except Exception as exc:  # noqa: BLE001
            self.icon.icon = make_icon(None)
            self.icon.title = f"AI用量（离线：{exc}）"[:120]

    def open_dashboard(self, *_) -> None:
        webbrowser.open(f"{self.base_url}/dashboard")

    def quit(self, *_) -> None:
        self.stop_event.set()
        self.icon.stop()

    def _loop(self) -> None:
        while not self.stop_event.is_set():
            self.refresh_once()
            self.stop_event.wait(self.interval_secs)

    def run(self) -> None:
        threading.Thread(target=self._loop, daemon=True).start()
        self.icon.run()


def main() -> None:
    parser = argparse.ArgumentParser(description="AI用量 轻量只读托盘伴侣")
    parser.add_argument(
        "--url",
        default=os.environ.get("AI_USAGE_API_URL", "http://127.0.0.1:19848"),
        help="Mac/主机 LocalAPI 地址（默认 http://127.0.0.1:19848）",
    )
    parser.add_argument("--interval", type=int, default=60, help="刷新间隔（秒，默认 60）")
    args = parser.parse_args()
    TrayViewer(args.url, args.interval).run()


if __name__ == "__main__":
    main()
