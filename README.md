# QuotaPulse

A lightweight, native macOS floating right-edge sidebar widget for real-time AI quota monitoring — powered by [CodexBar](https://github.com/steipete/CodexBar).

一款轻量的原生 macOS 右侧悬浮栏 AI 额度监控小工具，基于 `CodexBar` 提供实时数据。

## Features / 功能特性

- **Right-Edge Floating Dock / 右侧毛玻璃悬浮胶囊**：原生 `NSVisualEffectView` 深色磨砂半透明风格，无外围阴影，贴边常驻，支持上下拖动调整位置。
- **Concentric Dual Progress Rings / 双层同心圆环**：外环显示 5 小时滚动窗口已用百分比，内环显示 7 天（每周）已用百分比，按用量自动变色（绿 / 黄 / 红）。
- **Brand Vector Icons / 品牌矢量图标**：内置 OpenAI (Codex)、Antigravity、Claude、Google Gemini 标志性矢量图标。
- **Hover Popover Detail Card / 悬停展开详情卡片**：10 段式进度条、精确重置倒计时，以及底部 **今日 / 7 天 / 30 天** Token 用量与费用估算。
- **Menu Bar Quick Toggle / 菜单栏快捷控制**：左键点击顶部菜单栏仪表盘图标一键隐藏/显示悬浮栏，右键可立即刷新或退出。

## Requirements / 环境要求

- macOS 14.0+
- [CodexBar](https://github.com/steipete/CodexBar) (`brew install --cask codexbar`)
- Apple Command Line Tools (`swiftc`)

## Build & Install / 编译与安装

```bash
chmod +x build.sh
./build.sh
```

编译完成后会自动安装到 `/Applications/QuotaPulse.app` 并启动。

> 如果需要读取 `Gemini Web` 额度，请确保已在 `CodexBar` 中正常启用，并在 **系统设置 → 隐私与安全性 → 完全磁盘访问权限** 中允许 `QuotaPulse.app` 访问（或允许访问 CodexBar 共享快照）。
