# Refine

macOS 14.0+ 原生英文润色与表达复盘助手：跨应用毛玻璃悬浮窗、词级对比原位写回、即时划词翻译、本机 PII 脱敏、FSRS 间隔复习，自备 API Key（BYOK）。

- **官方网站**：[https://refine.gavwu.top](https://refine.gavwu.top)
- **源码与发布仓库**：[https://github.com/GavinWu1991/refine-app](https://github.com/GavinWu1991/refine-app)
- **分发清单与安装脚本**：[https://refine-dl.gavwu.top](https://refine-dl.gavwu.top)

---

## 安装使用

```bash
curl -fsSL https://refine-dl.gavwu.top/install.sh | bash
```

安装脚本会自动拉取最新 Universal（Apple Silicon & Intel）安装包、校验 SHA-256、安装至 `~/Applications/Refine.app` 并清除 macOS Gatekeeper 隔离属性。也可以从官网下载 `.zip` 手动安装。

> 首次打开请在「系统设置 → 隐私与安全性 → 辅助功能」中授予 Refine 权限，以启用跨应用取词与原位写回。

---

## 核心特性

- **跨应用润色与原位写回**：全局快捷键在 Slack、Teams、Jira、Xcode 等任意应用唤起悬浮窗，流式渲染并支持 `Esc` 秒断，回车确认后原位写回。
- **词级对比与格式保护**：逐词红绿高亮 Diff，自动锁定行内代码、代码块、URL 与工单号等受保护片段。
- **即时翻译与双语语料**：悬浮面板一键切换「润色 / 翻译」，自动沉淀个人双语语料库。
- **本机知识留档与 FSRS 复习**：全部记录留在本机 SQLite（支持 FTS5 全文检索），后台提炼表达知识点并用 FSRS 算法安排复习。
- **零信任本地隐私**：敏感信息（邮箱、密钥、URL、自定义词库）在离机前于本机完成脱敏，写回前无损还原；API Key 仅存当前用户的 macOS 登录钥匙串。
- **多模型预设与动态定价**：内置 OpenAI、Anthropic、DeepSeek、阿里云百炼、硅基流动、智谱、Kimi 与 Ollama 预设，支持快慢双路分流与 4 级动态费用看板。

---

## 本地构建与检查

需要 **macOS 14.0+** 与 **Swift 6.1+**（Xcode 16+）。在仓库根目录执行：

```bash
swift run --package-path Packages/RefineCore RefineCoreChecks
swift run --package-path Packages/RefineStorage RefineStorageChecks
swift run RefineAppChecks
swift build
```

构建并 Ad-Hoc 自签名 `.app`（无需付费开发者账号，不使用沙盒与公证）：

```bash
./Scripts/build_adhoc.sh --build
```

---

## 仓库结构

```text
├── Package.swift / Packages/     # RefineCore, RefineStorage, RefineMacSystem
├── RefineMacApp/                 # macOS SwiftUI + AppKit 应用源码
├── Refine.xcodeproj/             # Xcode 工程与共享 Scheme
├── Tools/                        # 检查可执行目标与 E2E 测试夹具
├── Scripts/                      # 构建、安装、目录采集与 E2E 脚本
└── official-website/             # Astro 官网静态站点源码
```

---

## 参与贡献

欢迎在 [Issues](https://github.com/GavinWu1991/refine-app/issues) 反馈问题或通过 Pull Request 参与改进，详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 开源协议

基于 [MIT License](LICENSE) 开源。
