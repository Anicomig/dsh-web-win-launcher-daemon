# 与上游的差异

本目录是 [jijiwu3526/dsh-local-bridge](https://github.com/jijiwu3526/dsh-local-bridge)
的**内置副本**（MIT），随 DshLauncher 一起分发，用户不必额外去装一个独立的包。

上游原始说明保留在 [`../README.upstream.md`](../README.upstream.md)。

## 插件逻辑未改

`lib/index.js`、`lib/types/index.d.ts`、`cordis.patch.yml` 与上游**逐字节一致**。
所有改动都在打包层。

## 改动清单

| 改动 | 原因 |
|---|---|
| `exports` 增加 `"./locale/*.json"`、`"./icon"`、`"./package.json"` | **关键修复。** 上游 `exports` 只声明了 `"."`，Node 封死其余子路径，DSH 读到 `ERR_PACKAGE_PATH_NOT_EXPORTED` 后静默回退成包名 + 无图标 |
| 新增 `icon.svg`（包根） | 上游没有图标，插件列表是空白方块 |
| 新增 `locale/en.json`、`locale/zh.json`、`locale/zh-CN.json` | 让列表显示 **Get Token URL** 与一句说明，而不是裸包名 |
| `files` 增加 `locale`、`icon.svg` | 让上述文件进发布包 |
| `package.json` 的 `description` 改写为英文 | 与 locale 里的英文说明保持一致；上游是中文长句 |
| `test/index.test.js` 两个 POSIX 断言加 Windows 跳过 | Windows 没有 group/world-readable 权限位，`mode & 0o777` 恒为 `0o666`，断言无意义。插件仍传 `mode: 0o600`，POSIX 主机上生效 |
| 版本 0.1.2 → 0.1.4 | 标记内置修改版；改动显示元数据也要升版本，否则 `dsh plugin add` 可能跳过更新 |
| 新增 `docs/` | 把技术细节从 README 拆出来，README 留给使用者 |

## 没有改的部分

- 路由路径 `/local-bridge/auth`
- 三层防护（loopback、共享密钥、URL 不落盘）
- 密钥文件位置与生命周期
- `ctx.effect` 的用法与 disposer 契约
- 测试断言本身（除上述 2 条平台跳过）

## 同步上游时的注意事项

如果上游发了新版要合并回来，**逐项确认上面每一条是否仍然需要**：

1. `exports` 三行最容易在覆盖时丢失——丢了不会报错，只会让显示名退回包名
2. `locale/` 与 `icon.svg` 是否还在
3. 两个 Windows 跳过标记是否被覆盖掉（覆盖后 Windows 上测试会失败，但功能正常）
4. 版本号要继续往上加，不要退回上游的号

合并后按 [packaging.md](packaging.md) 的「验证方法」调一次 `readPluginMeta` 确认。
