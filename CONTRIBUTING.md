# Contributing to Refine

感谢关注并参与 **Refine**（`GavinWu1991/refine-app`）的改进！

## 开发环境要求

- macOS 14.0+
- Xcode 16+ / Swift 6.1+
- Node.js 20+（仅在修改 `official-website/` 时需要）

## 本地构建与检查

在仓库根目录执行：

```bash
swift run --package-path Packages/RefineCore RefineCoreChecks
swift run --package-path Packages/RefineStorage RefineStorageChecks
swift run RefineAppChecks
swift build
```

构建并 Ad-Hoc 自签名本地 `.app`：

```bash
./Scripts/build_adhoc.sh --build
```

## 提交 Issue 与 Pull Request

1. 提交 Bug 反馈时，请附上 macOS 版本、Refine 版本及复现步骤；请勿上传个人 API Key 或敏感日志。
2. 提交 Pull Request 前，请确保上述自动化检查全部通过；若修改了 `official-website/`，请在 `official-website/` 目录运行 `npm run build` 验证静态站点可正常生成。
3. PR 合入后，安装包与官网将在 `main` 分支或发布标签触发后自动构建并同步。
