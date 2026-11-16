# Refine
Refine 是一款专为跨国团队员工打造的 macOS 原生生产力工具。它旨在消除沟通中的语言隔阂，通过“无感唤起、精准润色、原位替换”的核心链路，帮助用户在 Microsoft Teams 等即时通讯工具中输出专业、得体的商务沟通内容。

## 编译

需要 Swift 6.1 或更新的工具链。在仓库根目录：

```bash
swift run --package-path Packages/RefineCore RefineCoreChecks
swift run --package-path Packages/RefineStorage RefineStorageChecks
swift build
swift run RefineMacApp
```

`swift build` 生成的是可执行文件，不是 `.app`。Ad-Hoc 签名脚本见 `Scripts/build_adhoc.sh`，它在有 `Refine.app` 之后使用。MVP 不使用 Developer ID、公证或 App Sandbox。架构红线见 `AGENTS.md`。
