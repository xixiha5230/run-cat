# 桌宠皮肤包方案（Pet Skin Pack v1）

## 1. 目标

桌宠的**形象、每个状态的动画、交互动画、气泡/徽章等表现**全部由皮肤包提供。
代码里只保留两样东西：

1. 状态机：什么时候进入 `idle / busy / attention / done / sleep`；
2. 事件：什么时候触发 `hover / poke / drag / wake` 等交互。

其余全部是数据。新增一只宠物 = 新增一个文件夹，不需要改代码、不需要重新编译。

### 非目标

- 不执行脚本（无 JS / Lua / Swift 插件）；
- 不做任意程序化绘制或物理模拟；
- 不改变现有功能：hook、气泡文案、睡眠判定、拖拽跟手、锁屏/遮挡暂停。

### v1 已实现范围

- 状态 / 部件 / 动画 / 特效实例 / 交互 / 气泡 / 徽章 / 专注环 / 地面阴影；
- 单图、序列帧、雪碧图；
- 皮肤列表、实时切换、导入（文件夹或 zip）、导出 zip、删除用户皮肤；
- FSEvents 热重载、schema 校验、旧版 `Pet/*.png` 兼容包；
- 调试：`RUNCAT_PET_SKIN=<id>` 强制皮肤、`--validate-pet-skins` 校验全部包。

以下字段为 schema 预留，v1 不生效：`effects[].spawn`、`ui.bubble.tail.image`、
`state.transition.style`、`interaction.then`。

---

## 2. 架构

```
Agent Hook / 鼠标事件 / 定时器
        │
        ▼
PetSessionStore（状态机，代码固定）
        │  PetViewState(state, text, sub)
        ▼
PetSkinRuntime（通用播放器）
        │
        ├── PetSkinPack（JSON，数据）
        ├── Part 图层树（建一次）
        └── CAAnimation（GPU 合成，零 Timer）
```

模块划分：

| 文件 | 职责 |
|---|---|
| `Pet/PetSkinPack.swift` | Codable 模型、schema 版本 |
| `Pet/PetSkinLoader.swift` | 查找、解析、校验、缓存、热重载 |
| `Pet/PetSkinAssets.swift` | 图片解码、序列帧、sprite sheet、9-slice |
| `Pet/PetSkinRuntime.swift` | 图层构建、状态切换、动画安装 |
| `Pet/PetSkinInteraction.swift` | 交互优先级、冷却、打断、恢复 |
| `Pet/PetSkinStore.swift` | 安装/删除/导入/导出/示例包 |
| `UI/PetSettingsView.swift` | 皮肤列表、静态预览、导入导出、删除 |

`PetCanvasView` 保留：窗口命中测试、拖拽、气泡文字排版、睡眠/遮挡暂停。
其中写死的 `PetKeyframes`、`PetAssets`、`petWrap` 动画全部迁出到默认包。

---

## 3. 固定契约

### 3.1 状态

| 状态 | 触发 |
|---|---|
| `idle` | 没有活动会话 |
| `busy` | 会话进行中（含工具调用、模型输出） |
| `attention` | 等待用户确认（PermissionRequest） |
| `done` | 任务完成，短暂停留后回 idle |
| `sleep` | idle/done 超过用户设定的睡眠时间 |

`busy` / `attention` 永不自动睡眠——这条规则在代码里，不在包里。

### 3.2 交互事件

| 事件 | 触发 |
|---|---|
| `hoverEnter` / `hoverExit` | 鼠标进入/离开 |
| `poke` | 单击 |
| `doubleClick` | 双击 |
| `dragStart` / `dragEnd` | 开始/结束拖动 |
| `wake` | 睡眠中被点击 |
| `stateEnter.<state>` | 进入状态时的一次性动画 |
| `bubbleShow` / `bubbleHide` | 气泡出现/消失 |

事件名固定，`play` 指向包内任意动画。

### 3.3 优先级与打断

- 交互 > 状态。交互期间由交互动画接管同一 part 的同一属性，结束后回到当前状态动画。
- 交互播放中状态变化：交互播完直接对齐新状态，不闪回。
- `interrupt`: `restart`（默认）/ `ignore` / `queue`。
- `cooldown`: 秒，运行时计时；冷却内重复触发按 `interrupt` 处理。
- 包未定义的交互 → 静默忽略，不影响核心功能。

---

## 4. 皮肤包目录

```
orange/
  skin.json
  body/
    idle.png
    busy.png
    done.png
    sleep.png
  fx/
    sweat.png
    flower.png
    zee.png
  bubble/
    bubble.png
    tail.png
```

查找顺序：

1. `~/Library/Application Support/RunCat/PetSkins/<id>/`
2. `RunCat.app/Contents/Resources/PetSkins/<id>/`
3. 旧目录兼容：`~/Library/Application Support/RunCat/Pet/pet*.png` → 自动包装成 `legacy` 包

路径规则：只允许相对路径；禁止 `..`；解析后必须仍在包目录内；拒绝符号链接。

---

## 5. skin.json 完整定义

### 5.1 顶层

```json
{
  "schema": 1,
  "id": "orange",
  "name": "橘猫",
  "author": "RunCat",
  "version": "1.0.0",
  "minAppVersion": "1.1.0",

  "stage": {},
  "parts": {},
  "animations": {},
  "effects": {},
  "states": {},
  "interaction": {},
  "ui": {}
}
```

`schema` 必须为 `1`；`id` 必填且唯一；`name` 必填。

### 5.2 stage

```json
"stage": {
  "size": [240, 270],
  "contentBox": [120, 120],
  "contentBottom": 10,
  "background": "transparent"
}
```

| 字段 | 说明 |
|---|---|
| `size` | 窗口逻辑尺寸（点） |
| `contentBox` | 角色主体可用区域，用于气泡和落点 |
| `contentBottom` | 主体距窗口底部距离 |
| `background` | `transparent` 或 `#RRGGBBAA` |

### 5.3 parts

每个 part 是一个独立图层。层级按 `z` 升序；同 z 按声明顺序。

```json
"parts": {
  "wrap": {
    "box": [120, 120],
    "anchor": [0.5, 0],
    "position": [60, 10],
    "z": 1
  },
  "body": {
    "asset": "body/idle.png",
    "box": [120, 120],
    "anchor": [0.5, 0],
    "position": [60, 10],
    "z": 2,
    "shadow": { "dy": 4, "blur": 6, "alpha": 0.28 }
  },
  "shadow": {
    "asset": "shadow.png",
    "box": [84, 12],
    "position": [60, 0],
    "z": 0,
    "opacity": 0.9
  }
}
```

| 字段 | 默认 | 说明 |
|---|---|---|
| `parent` | 无 | 父 part；子图层继承父图层的变换（如 `wrap` 跳跃 + `body` 摇摆叠加） |
| `asset` | 无 | 单图 / 序列 / 雪碧图，见 5.4；省略则为空图层 |
| `box` | 必填 | 该 part 的逻辑尺寸 |
| `anchor` | `[0.5, 0.5]` | 锚点，影响缩放/旋转中心 |
| `position` | `[0, 0]` | 相对 stage 左下角 |
| `z` | `0` | 层级 |
| `opacity` | `1` | 初始不透明度 |
| `hidden` | `false` | 初始隐藏 |
| `shadow` | 无 | 预渲染投影参数；`false` 关闭 |
| `blend` | `normal` | `normal` / `plusLighter` |
| `rasterize` | `false` | 静态图层可开启，减少重复绘制 |

### 5.4 素材

单图：

```json
"asset": "body/idle.png"
```

序列帧：

```json
"asset": {
  "sequence": {
    "files": ["run/01.png", "run/02.png", "run/03.png"],
    "fps": 12,
    "loop": true
  }
}
```

雪碧图（推荐，单张纹理）：

```json
"asset": {
  "sheet": {
    "file": "run.png",
    "frameSize": [64, 64],
    "count": 8,
    "direction": "horizontal",
    "fps": 12,
    "loop": true
  }
}
```

序列/雪碧图由 `CAKeyframeAnimation`（`contents` 或 `contentsRect`，`.discrete`）播放，
不走 Timer，不逐帧唤醒主线程。

### 5.5 animations

```json
"animations": {
  "breathe": {
    "duration": 3.2,
    "easing": "ease-in-out",
    "delay": 0,
    "repeat": "infinite",
    "autoreverse": false,
    "fillMode": "none",
    "tracks": [
      { "property": "scale", "keys": [[0, 1, 1], [0.5, 1.025, 0.975], [1, 1, 1]] }
    ]
  },

  "tilt": {
    "duration": 1.4,
    "easing": "ease-in-out",
    "repeat": "infinite",
    "tracks": [
      { "property": "rotate", "unit": "deg", "keys": [[0, -5], [0.5, 5], [1, -5]] }
    ]
  },

  "hop": {
    "duration": 0.6,
    "easing": "ease-out",
    "tracks": [
      { "property": "translate", "keys": [[0, 0, 0], [0.15, 0, 7], [0.45, 0, -30], [0.75, 0, 5], [1, 0, 0]] },
      { "property": "scale", "keys": [[0, 1, 1], [0.15, 1.08, 0.9], [0.75, 1.06, 0.92], [1, 1, 1]] }
    ]
  }
}
```

可动画属性：

| property | key 值 | 说明 |
|---|---|---|
| `translate` | `[t, x, y]` | 点，y 向上为正 |
| `scale` | `[t, sx, sy]` 或 `[t, s]` | 默认 1 |
| `rotate` | `[t, deg]` | 顺时针为正 |
| `opacity` | `[t, a]` | 0–1 |
| `contents` | `[t, "file.png"]` | 帧替换（序列帧用） |
| `contentsRect` | `[t, x, y, w, h]` | 归一化 0–1（雪碧图用） |

时间 `t` 为 0–1 的归一化关键点，必须递增，首尾可不在 0/1。

`easing` 支持：

```
linear | ease | ease-in | ease-out | ease-in-out | steps(n) | cubic-bezier(x1,y1,x2,y2)
```

可选 `"keyframeEasing": ["ease-in", "linear", ...]` 为每段单独指定。

约束：

- 同一 part 的同一属性只能被一条轨道驱动（多条会在校验期报错）；
- 一个 part 同一状态可挂多个动画，但它们的属性集合不能冲突；
- `duration` 限制 0.05–120 秒；`repeat` 为 `"infinite"` 或 1–1000。

### 5.6 states

```json
"states": {
  "idle": {
    "parts": { "body": "body/idle.png" },
    "play": [
      { "part": "body", "animation": "breathe" }
    ]
  },
  "busy": {
    "parts": { "body": "body/busy.png" },
    "play": [
      { "part": "body", "animation": "tilt" },
      { "part": "sweat", "effect": "sweat" }
    ]
  },
  "attention": {
    "parts": { "body": "body/idle.png" },
    "play": [
      { "part": "body", "animation": "breathe" },
      { "part": "wrap", "animation": "shake" }
    ],
    "badge": { "show": true, "kind": "attention", "animation": "pop" },
    "ring": { "show": true, "animation": "pulse" }
  },
  "done": {
    "parts": { "body": "body/done.png" },
    "play": [
      { "part": "wrap", "animation": "hop", "repeat": 3 },
      { "part": "body", "animation": "sway", "delay": 1.8 },
      { "part": "flowers", "effect": "bloom" }
    ],
    "badge": { "show": true, "kind": "done", "animation": "pop" }
  },
  "sleep": {
    "parts": { "body": "body/sleep.png" },
    "play": [
      { "part": "body", "animation": "sleepBreathe" },
      { "part": "zzz", "effect": "zee" }
    ],
    "bubble": { "show": false }
  }
}
```

State 字段：

| 字段 | 说明 |
|---|---|
| `parts` | 覆盖 part 的素材；值为 `null` 表示隐藏 |
| `hide` | 需要隐藏的 part 列表 |
| `play` | 进入状态后要安装的动画/特效 |
| `enter` | 进入状态时播一次、然后继续 `play` 的动画 |
| `bubble` | `{ "show": bool }`，默认由代码按状态决定 |
| `badge` | 徽章显示与动画；不写则沿用核心默认 |
| `ring` | 专注环显示与动画 |
| `transition` | 从任意状态进入本状态时的过渡，默认 `fade 0.25s` |

`play` 项：

| 字段 | 默认 | 说明 |
|---|---|---|
| `part` | 必填 | 目标图层 |
| `animation` | 无 | 引用 `animations` |
| `effect` | 无 | 引用 `effects` |
| `delay` | 0 | 秒；与播放处的 `delay` 叠加。特效实例延迟期间停在第一帧 |
| `repeat` | 动画自身 | 覆盖循环次数 |
| `speed` | 1 | 播放速率倍率（0.1–10） |

### 5.7 effects

用于汗滴、撒花、Zzz 这类多实例装饰。

```json
"effects": {
  "sweat": {
    "sprite": "fx/sweat.png",
    "box": [12, 12],
    "instances": [
      { "position": [-26, 8], "delay": 0, "scale": 1 },
      { "position": [26, 4], "delay": 0.7, "scale": 0.8 }
    ],
    "animation": "sweatDrop",
    "loop": true
  }
}
```

| 字段 | 说明 |
|---|---|
| `sprite` | 单图或序列 |
| `instances` | 固定实例：`position` 为相对角色内容框左下角的坐标，`delay` 秒，`scale` 缩放 |
| `animation` | 每个实例播放的动画 |
| `loop` | 是否循环发射 |

### 5.8 interaction

```json
"interaction": {
  "hoverEnter": { "play": "hoverIn", "duration": 0.18 },
  "hoverExit":  { "play": "hoverOut", "duration": 0.18 },

  "poke":        { "play": "hop", "cooldown": 1.2, "interrupt": "restart" },
  "doubleClick": { "play": "spin" },
  "wake":        { "play": "stretch", "then": "idle" },

  "dragStart": { "play": "grab" },
  "dragEnd":   { "play": "drop" },

  "stateEnter": {
    "done":      { "play": "hop", "repeat": 3 },
    "attention": { "play": "shake" }
  },

  "bubbleShow": { "play": "bubbleIn" },
  "bubbleHide": { "play": "bubbleOut" }
}
```

| 字段 | 说明 |
|---|---|
| `play` | 动画 id，或内联动画对象 |
| `target` | 默认 `wrap`；可指定任意 part |
| `cooldown` | 秒 |
| `interrupt` | `restart` / `ignore` / `queue` |
| `then` | 播完后强制进入的状态（如 `wake` → `idle`） |
| `duration` | 覆盖动画时长 |

### 5.9 ui

#### 气泡

```json
"ui": {
  "bubble": {
    "enabled": true,
    "anchor": [0.5, 1],
    "gap": 8,
    "maxWidth": 216,
    "background": { "fill": "#FFFFFF", "border": "#D9DDE3", "radius": 14 },
    "image": "bubble/bubble.png",
    "slice": [16, 16, 16, 16],
    "tail": { "image": "bubble/tail.png", "offset": [0, 4] },
    "shadow": { "dy": 4, "blur": 14, "alpha": 0.18 },
    "padding": [7, 12, 8, 12],
    "text": { "size": 13, "weight": "semibold", "color": "#1F2328" },
    "sub":  { "size": 11, "color": "#6B7280" },
    "dots": { "interval": 0.35, "count": 3 },
    "enter": "bubbleIn",
    "exit": "bubbleOut",
    "perState": {
      "busy":      { "textColor": "#6B7280", "textSize": 12, "border": "#E6E8EB" },
      "attention": { "fill": "#FFF5F5", "border": "#E5484D", "textColor": "#E5484D" },
      "done":      { "border": "#2F9E5B", "textColor": "#2F9E5B" }
    }
  }
}
```

文字内容来自状态机，不可由包伪造；包只控制排版与外观。
`tail` 也可写 `"none"`；`image` 存在时优先于 `background`。

#### 徽章与专注环

```json
"badge": {
  "enabled": true,
  "anchor": "topRight",
  "size": 24,
  "image": "badge.png",
  "fill": { "attention": "#E5484D", "done": "#2F9E5B" },
  "symbol": { "attention": "!", "done": "✓" },
  "enter": "pop",
  "exit": "popOut"
},
"ring": {
  "enabled": true,
  "image": "ring.png",
  "box": [150, 150],
  "animation": "pulse"
}
```

不写 `ui` 时使用内置默认样式，保证旧包/极简包也能用。

---

## 6. 运行时语义

### 6.1 构建

1. 解析包 → 校验 → 解码素材（按 `scale` 预渲染 @2x/@3x）。
2. 建 stage → parts 图层树（一次）。
3. 进入初始状态，安装 `play` 绑定。

### 6.2 状态切换

1. 计算目标 state 的 part 素材与当前差异。
2. 仅对变化的 part 做 `contents` 替换 + 交叉淡入（默认 0.25s）。
3. 卸载不再需要的动画组，安装新增组；完全相同的绑定保持运行，避免重启。
4. `enter` 动画播完后再安装 `play`（同 part 同属性时排队）。

### 6.3 交互播放

- 独立的动画 key 命名空间 `ix.*`；
- 用 `CAAnimationDelegate` 的完成回调恢复状态动画，不使用 Timer；
- 交互期间状态变化 → 记录 pending state，交互结束后直接切过去；
- 冷却与打断策略由 `PetSkinInteraction` 统一处理。

### 6.4 序列帧

- 序列：`CAKeyframeAnimation(keyPath: "contents")`，`calculationMode = .discrete`；
- 雪碧图：`contentsRect` 离散关键帧，单张纹理；
- `fps` 限制 1–30；序列帧不受用户 15–120fps 设置影响；
- 循环次数/是否往返由素材配置决定。

### 6.5 暂停

保留现有行为：

- 屏幕睡眠 / 锁屏 / App 隐藏 → 移除所有动画，`panel.orderOut`；
- 窗口完全遮挡 → 移除动画，恢复可见后按当前状态重装；
- 恢复时不做“从暂停点续播”的复杂逻辑，直接按当前状态重新安装，视觉上等价。

### 6.6 热重载

- 监听当前包目录（FSEvents），变更后 300ms 防抖；
- 解析失败保留上一版，UI 显示错误；
- 拖动中不重载，松手后应用。

---

## 7. 校验与安全

| 项 | 规则 |
|---|---|
| schema | 必须为 1 |
| 路径 | 相对路径、无 `..`、解析后位于包内、拒绝符号链接 |
| 图片 | png/jpg/jpeg/heic/tiff；单边 ≤ 4096；单文件 ≤ 20MB |
| 包大小 | ≤ 200MB |
| 数量 | parts ≤ 64、animations ≤ 128、轨道 ≤ 512 关键帧 |
| 时长 | 0.05–120s |
| 引用 | animation/part/effect 引用必须存在，否则校验失败并指出位置 |
| 冲突 | 同 part 同属性多轨道 → 校验失败 |
| 未知字段 | 忽略（向前兼容） |
| 失败处理 | 回退上一个可用包 → 内置包；不崩溃 |

不联网、不执行代码、不读包外文件。

---

## 8. 打包与分发

- 内置包：`Resources/PetSkins/<id>/`
- 用户包：`~/Library/Application Support/RunCat/PetSkins/<id>/`
- 导入：拖入文件夹或 `.zip`（解压时做路径校验）→ 校验 → 复制
- 导出：任意包（含内置）导出为文件夹/zip，附带 `README.md` 和注释版 `skin.json`
- 兼容包：目录里只有 `pet.png` / `pet-done.png` / `pet-sleep.png` 时，自动生成最小包

---

## 9. 迁移

1. 新增 `petSkinID`，默认 `builtin.orange`。
2. 旧 `~/Library/Application Support/RunCat/Pet/*.png` 作为 `user.legacy` 包自动识别。
3. 现有 `petScale / petSleepAfterSeconds / petAnimationFPS / petX / petY` 不变。
4. 默认包逐条复刻当前 `PetKeyframes`，上线时做逐状态截图对比，确保视觉零变化。

---

## 10. UI

设置 → 桌宠 → 外观：

- 皮肤卡片列表（内置 + 用户），显示名称、作者、状态预览；
- 五状态预览：自动轮播或点状态按钮；
- 按钮：打开皮肤文件夹 / 导入 / 导出当前 / 恢复默认；
- 错误提示：解析失败原因 + 行号；
- 菜单栏形象与桌宠形象相互独立（默认不联动），避免误改。

---

## 11. 性能预算

| 指标 | 目标 |
|---|---|
| 桌宠 App CPU（idle） | < 2% |
| 稳态 `renderInContext` | 0 次/秒 |
| 稳态 `insertSublayer` | 0 次/秒 |
| 定时器 | 仅保留现有 1s / 0.15s / 5s 三个 |
| 每状态动画图层 | ≤ 8 |
| 纹理内存 | ≤ 64MB |

规则：

- 图层只建一次，切状态只改属性和动画；
- 静态 part 可 `shouldRasterize`；
- 序列帧优先雪碧图；
- 遮挡/睡眠暂停必须保留。

---

## 12. 实施计划

| 阶段 | 内容 | 验收 |
|---|---|---|
| P0 | schema 定稿 + 文档 + 示例包骨架 | 本文档、可解析的最小包 |
| P1 | 模型/加载/校验/缓存 | 单测：合法包解析、非法路径/引用/冲突被拒 |
| P2 | 运行时核心：parts/states/animations/序列帧 | 默认包视觉与当前一致 |
| P3 | 交互运行时：hover/poke/drag/wake/优先级 | 交互不破坏睡眠、拖拽、气泡 |
| P4 | UI：皮肤列表/预览/导入导出/热重载 | 切换皮肤即时生效，失败可回退 |
| P5 | 文档、示例皮肤、清理旧硬编码 | 删除 `PetKeyframes` 绑定，无死代码 |

### 验收清单

- [ ] 5 个状态在默认包下与改造前逐帧一致
- [ ] 更换皮肤不影响 hook、气泡文案、睡眠判定、拖拽跟手
- [ ] 序列帧/雪碧图正常循环，CPU 无逐帧唤醒
- [ ] 交互播放中切换状态不闪回
- [ ] 非法包被拒绝并给出可读错误
- [ ] 删除用户包后自动回退内置包
- [ ] 锁屏/遮挡暂停仍然生效

---

## 13. 风险

| 风险 | 对策 |
|---|---|
| schema 对普通用户太复杂 | 导出带注释模板；最小包只需 3 张图 |
| 用户包美术质量差 | 预览 + 一键恢复默认；不做运行时纠正 |
| 属性冲突难排查 | 校验期报错并定位到 part/property/key |
| 多图层推高 WindowServer | 限制动画图层数；序列帧优先雪碧图；保留暂停策略 |
| 热重载打断拖拽 | 防抖 + 拖动结束再应用 |

