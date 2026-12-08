# Planet Dive · 从太空飞进星球

一个数字生成一颗星球。从太空一路飞到草地，全程不读条。

这是 B站 / 抖音「机制拆解」第 7 期《从太空一头扎进星球，为什么不用读条？》的配套演示。思路参考了无人深空（No Man's Sky）在 GDC 2017 上公开讲过的做法：

- 一颗星球只靠一个种子生成；
- 用噪声叠出地形；
- 地面切成小块，近处细、远处粗，边飞边在后台线程里生成。

**它不是无人深空的复刻，代码和美术都是原创的。** 代码由 Claude Opus 编写。

![地面](docs/ground.jpg)

## 怎么玩

1. 安装 [Godot 4.5 或更新版本](https://godotengine.org/download)，标准版即可，不需要 .NET。
2. 下载本仓库：点 Code → Download ZIP，或者 `git clone`。
3. 打开 Godot，点「导入」，选择本仓库里的 `project.godot`。
4. 按 F5 运行。

第一次打开时，Godot 会导入模型和编译着色器，可能要等几十秒。

| 按键 | 作用 |
|---|---|
| 鼠标 | 转向（点一下窗口锁定鼠标，按 Esc 释放） |
| W / S | 加速 / 减速 |
| A / D | 横滚 |
| Space / Ctrl | 上升 / 下降 |
| Shift | 加力 |
| **R** | 随机换一颗星球 |
| **Enter** | 输入种子：同一个数字，永远是同一颗星球 |
| **F1** | 给地块按 LOD 等级上色，看它们一层层变细 |
| F2 | 线框模式 |
| H | 帮助 |

![LOD 着色](docs/lod.jpg)
![不同种子](docs/seeds.jpg)

## 里面有什么

| 目录 | 内容 |
|---|---|
| `scripts/planet/` | 立方体球的四叉树地块；`WorkerThreadPool` 后台建网格；地形高度函数；植被散布 |
| `scripts/core/` | 浮动原点（飞船离原点太远时，把整个世界挪回来，避免浮点数精度不够导致的抖动）；录像模式 |
| `scripts/ship/` | 飞船操控和自动驾驶镜头 |
| `scripts/look/` + `shaders/` | 卡通渲染：地形色带、大气散射、两层云、海洋、星空、植被随风摆动 |
| `assets/` | Kenney 的 CC0 模型，见 `assets/LICENSES.md` |

几个数字：星球半径 40 km，一共 5 套配色（草地、秋天、外星、沙丘、冰原），由种子决定用哪一套。

### 命令行参数（录视频用）

```bash
godot --path . -- --seed=42 --debug-lod --hud
godot --path . --write-movie out.avi --fixed-fps 30 -- --shot=dive
```

`--shot` 可选 `dive`、`lod`、`ground`、`orbit`、`seeds`。

## 许可

- 代码：MIT，见 `LICENSE`
- 模型：Kenney，CC0
- 「无人深空 / No Man's Sky」是 Hello Games 的商标。本项目与 Hello Games 无关，不包含其任何素材。

作者：粑粑柑（梭哈ai版）· B站 / 抖音
