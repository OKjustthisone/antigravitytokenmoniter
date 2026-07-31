# macOS Antigravity Token Monitor (菜单栏监控工具)

一个原生的 macOS 菜单栏应用，用于实时监控 Google Antigravity 的 **5h 余量**、**周余量** 和 **重置倒计时**。

---

## 🌟 功能特性

1. **菜单栏实时显示**：
   - 顶部菜单栏直接显示 `65% · 3h 17m`（即 Gemini 5h 余量 + 重置剩余时间）。
   - 自动每 30 秒后台静默刷新数据。

2. **点击菜单栏查看图形化面板**：
   - 显示 Gemini Models 的 Weekly Limit 和 Five Hour Limit
   - 显示 Claude and GPT models 的 Weekly Limit 和 Five Hour Limit
   - 每个额度显示环形余量、服务端重置倒计时和具体重置时间
   - 支持手动刷新、登录时启动和退出

---

## 📂 项目结构

```
/Users/nutcracker/Myapp/agvtoken/
├── main.swift              # AppKit 菜单栏状态栏与 UI 控制逻辑
├── AntigravityFetcher.swift # 本地 API 动态抓取与 Token 日志计算器
├── build.sh                 # swiftc 编译与 macOS .app Bundle 打包脚本
├── install.sh               # 安装到 /Applications 并一键启动脚本
└── README.md                # 项目文档
```

---

## 🛠️ 编译与安装

在终端执行以下命令即可一键编译并安装到 `/Applications`：

```bash
cd /Users/nutcracker/Myapp/agvtoken
./install.sh
```

---

## 🔒 隐私与原理

- 纯本地运行，不上传任何数据到第三方服务器。
- 通过访问本地自动分配的 `127.0.0.1:<port>` Antigravity LanguageServer ConnectRPC API 获得最新使用数据。
- 5h 模型额度来自 `GetUserStatus`；Gemini、Claude and GPT 的 weekly/5h 聚合额度来自 `RetrieveUserQuotaSummary`。
- 扫描本地 `~/.gemini/antigravity/brain/` 下的对话 log 实时精准统计 Token。
