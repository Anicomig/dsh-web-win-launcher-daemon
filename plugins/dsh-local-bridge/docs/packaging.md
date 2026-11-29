# 打包与显示元数据

面向维护者。用户向说明见 [README](../README.md)。

## DSH 怎么读到标题、说明、图标

DSH 在**不激活插件**的前提下读这些资源，路径是**包子路径**：

```
resolve('<specifier>/locale/en.json')
resolve('<specifier>/icon')
resolve('<specifier>/package.json')
```

（实现：`dsh-app-boot` 的 `readPluginMeta`；优先级与回退见下表。）

| 项 | 优先 | 回退 |
|---|---|---|
| 标题 | `locale/<lang>.json` 的 `meta.title` | `package.json` 的 `name` |
| 说明 | `locale/<lang>.json` 的 `meta.description` | `package.json` 的 `description` |
| 图标 | `exports["./icon"]` | `package.json` 顶层的 `icon` → 都没有则显示默认图 |
| 详情页 | `meta.detail` 指向的文档 | 包根 README |

## 最大的坑：`exports` 会封死未列出的子路径

`package.json` 一旦有 `exports` 字段，Node 就**只允许**其中列出的子路径。没列出的
一律 `ERR_PACKAGE_PATH_NOT_EXPORTED`——而 DSH 把「读不到」当成「没有元数据」，**静默
回退到包名**，界面上没有任何报错。

本插件第一版正是这样：`exports` 只声明了 `"."`，于是插件列表里一直是裸包名
`dsh-local-bridge` + 空白图标，尽管文件都在包里。

实测报错：

```
ERR_PACKAGE_PATH_NOT_EXPORTED: Package subpath './locale/en.json'
is not defined by "exports" in ...\dsh-local-bridge\package.json
```

所以必须有：

```json
"exports": {
  ".":                  "./lib/index.js",
  "./locale/*.json":    "./locale/*.json",
  "./icon":             "./icon.svg",
  "./package.json":     "./package.json"
}
```

`"."` 是运行时代码入口，其余三个是显示元数据。

对照参考：`dsh-minimax-image` 的写法完全一致（`"./locale/*.json"`、`"./icon"`、
`"./package.json"`）。

## locale 文件

```json
{
  "meta": {
    "title": "Get Token URL",
    "description": "...一句话说明..."
  }
}
```

- 文件名必须是**语言 id**（`en.json`、`zh.json`、`zh-CN.json`…），DSH 会校验
- 目录固定为 `locale/`
- 本插件提供 `en` / `zh` / `zh-CN` 三个，覆盖两种常见中文区域写法
- `meta.detail` 可选；不写就回退到包根 README（本插件选择回退）
- 不写 `meta.detail` 时，`docs/` 里的文件不会出现在插件详情页，只是仓库文档

## 图标

- 位置：包根 `icon.svg`（经 `exports["./icon"]` 暴露）
- 格式：SVG / PNG / JPEG / WebP
- 大小：≤ 256 KiB
- 路径：必须是包内**相对**路径；绝对路径、URL、指向包外的符号链接都会被拒
- DSH 会把它内联成 `data:<mime>;base64,...` 再交给界面

`package.json` 顶层的 `icon` 字段也能用（优先级低于 `exports["./icon"]`），但既然要走
`exports`，把图标放包根更直接——本插件就是这么做的。

## 验证方法

改完后不要靠猜，直接调 DSH 自己的函数：

```js
const boot = await import('file:///.../@deepseek-ai/dsh-app-boot/lib/index.js')

const meta = boot.readPluginMeta(
  'dsh-local-bridge',
  'file:///C:/Users/<user>/.dsh/profiles/web/package.json'
)
console.log(meta)
```

期望输出（本插件实测）：

```json
{
  "title": { "en": "Get Token URL", "zh-cn": "Get Token URL", "zh": "Get Token URL" },
  "description": { "en": "...", "zh-cn": "...", "zh": "..." },
  "icon": "data:image/svg+xml;base64,PHN2ZyB4bWxucz0i..."
}
```

`icon` 是 `undefined` 或 `title` 只有一层字符串（而不是多语言对象）时，说明资源没读到。

## 发布包的 `files`

`files` 决定打包时带上什么。漏了 `locale` 或 `icon.svg`，本地链接安装能看到、正式
发布就丢：

```json
"files": ["lib", "locale", "icon.svg", "cordis.patch.yml", "README.md", "LICENSE"]
```

注意：`dsh plugin add` 从 git 安装时走的是 checkout，`files` **不过滤**；只有正式
打包发布时 `files` 才生效。两种场景都要保证文件在位。

## 版本

改动显示元数据也要升版本号（本插件 0.1.2 → 0.1.4），否则：

- `dsh plugin add` 可能认为内容没变而跳过更新
- 排查时无法从版本号判断跑的是哪一版
