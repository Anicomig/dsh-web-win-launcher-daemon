# plugins —— 随项目分发的 DSH 插件

本目录存放 DshLauncher 依赖的 DSH 插件。它们随项目一起分发，**用户不必另外去找包**。

| 目录 | 作用 | 必需性 |
|---|---|---|
| `dsh-local-bridge/` | 让托盘直接取得当前 DSH Web 的带 token 地址 | 推荐（缺失时托盘回退到读日志） |

---

## 重要：仓库根不是 npm 包

本仓库是多内容仓库（C# 托盘 + WebView2 配置窗口 + PowerShell 脚本 + 这里的内置插件），
**仓库根没有 `package.json`**。

因此从 GitHub 安装插件时，spec 必须带 `#path:` 指到子目录：

```bash
# ✅ 正确
dsh plugin --profile web add \
  "github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge"

# ❌ 错误：仓库根不是包
dsh plugin --profile web add github:Anicomig/dsh-web-win-launcher-daemon
```

`#path:` 是 pnpm 的 git spec 语法，实测有效（pnpm 10.30.3）。
DSH 的 `parseInstallSpec` 会把这类 spec 原样交给 pnpm，不做额外解释。

安装后装进来的包是完整的：`package.json`、`cordis.patch.yml`、`lib/`、`locale/`、
`assets/` 全部在位。

---

## 安装单个插件

```bash
dsh plugin --profile web add "<本目录>/dsh-local-bridge"
# 然后完整重启 DSH 进程（不是重载配置）
```

GUI 也行：**插件 → 添加插件 → 选择本地目录**。

---

## 为什么插件不做成仓库根

如果把某个插件提到仓库根当成 npm 包，另外两个直接后果：

1. 托盘的 C# 源码、ConfigHost、脚本全都会被打进包（`files` 能过滤，但 `dsh plugin add`
   从 git 安装时走的是 checkout，`files` 不生效）
2. 仓库就只有一个插件，DshLauncher 自己的源码没有地方放

所以选择「多内容仓库 + 子目录插件 + `#path:` 安装」。这也是 pnpm 生态里 monorepo
的常规做法。

---

## 新增插件时

1. 在 `plugins/<name>/` 建标准包结构（`package.json` 声明 `dsh.bundle.patch`）
2. 至少要补齐官方要求的显示元数据，否则插件列表里是裸包名 + 空白图标：
   - `locale/en.json`（及用户语言版本）里的 `meta.title`、`meta.description`
   - `package.json` 的 `icon`（SVG/PNG/JPEG/WebP，≤256 KiB，包内相对路径）
   - `files` 里包含 `locale`、`assets`、patch 与全部运行文件
3. 把目录加进上面的表格
4. `node --test` 跑一遍该包自己的测试
