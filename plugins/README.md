# plugins —— 随项目分发的 DSH 插件

本目录存放 DshLauncher 依赖的 DSH 插件。它们随项目一起分发，**用户不必另外去找包**。

| 目录 | 作用 | 必需性 |
|---|---|---|
| `dsh-get-token-url/` | 让托盘直接取得当前 DSH Web 的带 token 地址 | 推荐（缺失时托盘回退到读日志） |

---

## 重要：插件是独立的 git 仓库（submodule）

`plugins/dsh-get-token-url/` 是一个 **git submodule**，指向独立仓库：

> **https://github.com/Anicomig/dsh-get-token-url**

它的文件**不由本仓库跟踪**。本仓库只记录一个指针（gitlink），指向插件的某个提交。

### 为什么拆出去

原先插件作为子目录放在本仓库里，安装要写：

```
github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge
```

**这个形式会静默坏掉。** 实测（pnpm 10.30.3）：

```
pnpm add "github:Anicomig/dsh-web-win-launcher-daemon#path:/plugins/dsh-local-bridge"

# pnpm 写进 package.json 的记录是：
"dsh-local-bridge": "git+https://github.com/Anicomig/dsh-web-win-launcher-daemon.git"
                                                                     ↑ #path: 丢了
```

pnpm 在写 `package.json` 时**丢掉了 `#path:` 后缀**（但 `pnpm-lock.yaml` 里是保留的）。
于是：

- 首次安装正常
- 之后**任何一次**插件装/卸/更新触发依赖重解析，都会按 `package.json` 里那条
  无路径记录重新解析 → 装成**整个仓库根目录**
- 仓库根没有 `package.json` → DSH 报「包不可用」：
  `dsh: cannot resolve profile bundle "dsh-local-bridge"`

实测复现：17:29 卸载另一个插件触发重解析，插件随即失效。

拆成独立仓库后，**仓库根就是插件包本身**：

```
github:Anicomig/dsh-get-token-url
```

没有路径后缀可丢，pnpm 记录成 `git+https://github.com/Anicomig/dsh-get-token-url.git`，
指向仓库根，永远正确。

### 代价与对策

| 代价 | 对策 |
|---|---|
| 克隆本仓库时需要 `--recurse-submodules` 才有插件文件 | `git clone --recurse-submodules <url>`；CI 用 `actions/checkout` 的 `submodules: true` |
| 插件改动要在**插件仓库**提交，本仓库只更新指针 | 改完插件先推插件仓库，再在��仓库 `git add plugins/dsh-get-token-url` 更新指针 |
| 未初始化 submodule 时目录为空，发布包会缺插件 | `scripts/Sync-Release.ps1` 会检查并告警（见下） |

---

## 安装

### 从独立仓库装（推荐）

```bash
dsh plugin --profile web add github:Anicomig/dsh-get-token-url
```

GUI：**插件 → 添加插件**，粘贴

```
github:Anicomig/dsh-get-token-url
```

装完**完整重启 DSH 进程**（不是重载配置）。

### 从本地目录装（离线 / 改代码后）

```bash
dsh plugin --profile web add "<本目录>/dsh-get-token-url"
```

GUI：**插件 → 添加插件 → 选择本地目录**。

### 从发布包装

发布包解压后自带 `plugins/dsh-get-token-url/`：

```bash
dsh plugin --profile web add "<解压目录>/plugins/dsh-get-token-url"
```

---

## 更新插件

```bash
cd plugins/dsh-get-token-url
git pull                      # 插件仓库的更新
cd ../..
git add plugins/dsh-get-token-url   # 本仓库更新指针
git commit -m "chore(plugin): bump dsh-get-token-url"
```

---

## 新增插件时

1. **先建独立仓库**（不要放在本仓库的 `plugins/` 下，理由见上）
2. 建标准包结构（`package.json` 声明 `dsh.bundle.patch`）
3. 至少要补齐官方要求的显示元数据，否则插件列表里是裸包名 + 空白图标：
   - `locale/en.json`（及用户语言版本）里的 `meta.title`、`meta.description`
   - `package.json` 的 `exports` 要声明 `"./locale/*.json"`、`"./icon"`、`"./package.json"`
     —— 漏了会**静默**退回包名（`ERR_PACKAGE_PATH_NOT_EXPORTED`）
   - `files` 里包含 `locale`、`icon.svg`、patch 与全部运行文件
4. 加进本目录，用 `git submodule add` 挂进来
5. `node --test` 跑一遍该包自己的测试
6. 把目录加进上面的表格

> 第 3 条里 `exports` 那行最容易漏。DSH 把"读不到元数据"当作"该插件没有元数据"，
> 静默回退到包名，界面上**不报任何错**。
