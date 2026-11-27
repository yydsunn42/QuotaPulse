# QuotaPulse

**QuotaPulse** 是一款轻量、原生的 macOS **右侧常驻悬浮栏 AI 额度监控小工具**，基于 [CodexBar](https://github.com/steipete/CodexBar) 获取实时数据。

不用每次去点顶部菜单栏或切浏览器，抬头扫一眼屏幕右侧的半透明毛玻璃圆环，就能直观看到 **Codex (ChatGPT Plus)、Gemini Web、Antigravity (Gemini / Claude / GPT)** 的剩余额度、重置倒计时与 Token 费用。

---

## 效果预览

<p align="center">
  <img src="docs/preview.png" alt="QuotaPulse 效果预览" width="460" />
</p>

- **右侧贴边悬浮胶囊**：原生 `NSVisualEffectView` 深色半透明磨砂玻璃风格，无外围阴影，紧贴屏幕右侧边缘，平时收起宽度仅 `62pt`，不遮挡工作区。
- **双层同心进度圆环**：
  - **外环**：5 小时滚动窗口已用百分比
  - **内环**：7 天（每周）已用百分比
  - **智能变色**：`< 50%` 翠绿、`50% ~ 80%` 琥珀黄、`≥ 80%` 珊瑚红
- **标志性品牌矢量图标**：内置 OpenAI (Codex)、Google Gemini、Antigravity 彩虹拱形、Claude 星芒矢量图标，一眼区分各平台。
- **悬停展开详情卡片**：鼠标移到任意圆环上（或点击），向左侧弹出详情卡片，展示 10 段式进度条、统一 `MM/dd HH:mm` 重置倒计时，以及 **今日 / 7 天 / 30 天** Token 消耗与费用统计。

---

## 环境要求

- **macOS 14.0+**（Apple Silicon / Intel 均可）
- 已安装并启用 [**CodexBar**](https://github.com/steipete/CodexBar)（提供底层多平台实时额度与本地日志费用统计）：
  ```bash
  brew install --cask codexbar
  ```

---

## 安装方式

### 方式一：直接下载预编译包（推荐）

1. 前往 [Releases 页面](https://github.com/yydsunn42/QuotaPulse/releases/latest) 下载 `QuotaPulse-v1.0.0-macOS.zip`。
2. 解压后将 **`QuotaPulse.app`** 拖入 **`/Applications`（应用程序）** 文件夹并打开。
3. 首次打开如遇 macOS 提示“无法验证开发者”，可右键 `QuotaPulse.app` → **打开**，或在终端执行：
   ```bash
   xattr -cr /Applications/QuotaPulse.app
   ```

### 方式二：从源码一键编译安装

需已安装 Apple Command Line Tools（自带 `swiftc`）：

```bash
git clone https://github.com/yydsunn42/QuotaPulse.git
cd QuotaPulse
chmod +x build.sh
./build.sh
```

脚本会自动编译、签名、安装到 `/Applications/QuotaPulse.app` 并立即启动。

---

## 使用方法

| 操作 | 效果 |
| :--- | :--- |
| **鼠标悬停 / 点击右侧圆环** | 向左弹出对应平台的详细额度、重置倒计时与 Token/费用卡片 |
| **上下拖动右侧悬浮栏** | 沿屏幕右边缘自由调整悬浮栏的垂直高度 |
| **左键点击顶部菜单栏仪表盘图标** | 一键 **隐藏 / 显示** 右侧悬浮栏 |
| **右键点击顶部菜单栏仪表盘图标** | 打开菜单：**立即刷新额度** / **显示隐藏** / **退出 QuotaPulse** |
| **点击卡片右上角 `↻`** | 手动立即刷新所有平台数据（默认每 3 分钟后台自动刷新） |

### 关于 Gemini Web 额度读取说明

- 请先确保在 **CodexBar** 中已能正常读取 `Gemini`（网页版）额度。
- `QuotaPulse` 会自动复用 CodexBar 写入的本地共享快照（`widget-snapshot.json`），首次启动时如弹出 **“允许访问其他 App 数据”** 请点允许；若仍提示权限不足，可在 **系统设置 → 隐私与安全性 → 完全磁盘访问权限** 中添加 `QuotaPulse.app` 后重启即可。

### 设置开机自启

打开 macOS **系统设置 → 通用 → 登录项与扩展**，点击 `+` 将 **`QuotaPulse.app`** 加入登录项即可（建议同时开启 `CodexBar` 开机自启）。
