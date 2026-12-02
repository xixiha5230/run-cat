# RunCat（复刻实现）

菜单栏里的一只跑步猫：**CPU 越忙，它跑得越快**。点击小猫弹出系统状态面板，
包含 CPU、内存、储存、电池、网络，以及「跑者 / 商店 / 自制 / 活动监视器 / 设置 / 更多」
六个入口。

整个 App 用 **SwiftUI + AppKit** 从零实现；菜单栏猫由 Core Graphics 绘制，
桌宠形象使用内置 PNG 素材。

![弹出面板（深色）](docs/popover-dark.png)

![弹出面板（浅色）](docs/popover-light.png)

![桌面萌宠](docs/pet-attention.png)

## 功能

- **菜单栏跑步猫**：8 帧逐帧动画，帧率跟随 CPU 使用率（负载 0% 慢走、100% 狂奔），
  也可切换为固定速度。动画由 Core Animation 在图层里播放，不需要逐帧替换菜单栏图片，
  菜单栏待机时 App 本身约 1% CPU。
- **桌面萌宠**：可拖动的透明桌宠，显示「干活中 / 等你确认 / 跑完了 / 睡觉」，
  带气泡、缩放、静音、空闲睡眠和多会话汇总；内置 Agent hook 安装器，也兼容
  Cat Pet 已安装的 hook 队列。
- **状态演示**：设置页可预览四种状态，10 秒后自动回到真实的 Agent 状态，
  不写入、不清空真实会话。
- **系统状态面板**：CPU（系统/用户/空闲 + 迷你曲线）、内存（App/联动/压缩/压力）、
  储存占用条、电池（电源、最大容量、循环、温度）、网络（网卡、本地 IP、上下行速率）。
- **CPU 曲线有缓存**：保留最近约 2 分钟采样并写入 UserDefaults，
  重开面板、重启 App 都会接着画，不会从空白开始。
- **跑者设置**：四套猫猫风格（经典 / 胖橘 / 猎豹 / 奶猫）、跟随 CPU 或固定速度、
  0.5x–3x 速度倍率，
  窗口内实时预览并显示「当前节奏 × 帧/秒」，与菜单栏完全同步。
- **猫猫商店**：在三种风格之间一键切换。
- **自制跑者**：把 PNG/JPG 帧放进
  `~/Library/Application Support/RunCat/Frames`，即可让菜单栏播放自己的动画。
- **菜单栏选项**：显示 CPU 百分比、刷新间隔（0.5/1/2/5 秒）、登录时自动启动。
- **右键菜单**：设置、打开自制帧目录、退出。

## 桌面萌宠

- 透明桌宠窗口，支持 **干活中 / 等你确认 / 跑完了 / 睡觉** 四种状态，
  气泡会汇总多个 Agent 会话。
- 完全原生实现：气泡、字体、阴影、汗珠、小花、Zzz、红圈和徽标全部用
  AppKit + Core Animation 绘制，不引入 WebKit、Electron 或 Chromium。
- **多 Agent Hooks**：设置页会自动检测本机安装的 Codex、Claude Code、Cursor、
  Gemini CLI、opencode、Windsurf、Antigravity、GitHub Copilot CLI、Kiro CLI、
  Factory Droid、Grok Build 和 Pi，可逐个启停或一键全部安装。写入前会备份原配置，
  只增删 RunCat 自己的 hook，不覆盖 Orca、git-ai 等其他工具。
- 直接兼容 Cat Pet 已安装的 hook 队列；如果 Cat Pet 还在运行，会暂停接收以避免抢事件，
  退出 Cat Pet 后自动接管。
- 支持拖动、点击确认并跳回对应 Codex 会话、右键菜单、缩放、静音、
  空闲睡眠和回到右下角。
- 继承 Cat Pet 的自定义形象（`~/Library/Application Support/cat-pet-codex/pet*.png`），
  也内置了默认猫猫形象。

## 构建与运行

环境要求：macOS 13+、Xcode 或 Command Line Tools（Swift 5.9+）。本项目**不需要 Xcode 工程**。

```bash
./scripts/build_app.sh          # 编译 + 打包 + 生成图标 + ad-hoc 签名
open build/RunCat.app           # 启动
```

产物在 `build/RunCat.app`。想让它出现在「启动台」或用于登录启动，可以拖到
`/Applications`：

```bash
cp -R build/RunCat.app /Applications/
open /Applications/RunCat.app
```

> 本机若只有 Command Line Tools，脚本会自动选择与编译器匹配的 SDK，并把
> SwiftPM 缓存放到 `build/` 内，避免沙箱或权限问题。

### GitHub Actions 自动构建与发布

`.github/workflows/build-release.yml` 会在 push / PR / 手动触发时构建
**Intel + Apple Silicon 通用版**，并上传 `RunCat-macOS` artifact。

推送 `v*` tag 时，如果配置了 Apple Developer ID 和公证凭据，会自动：

1. Developer ID 签名并启用 Hardened Runtime
2. 提交 Apple notarization 并 stapling
3. 生成 ZIP / DMG / SHA256SUMS.txt
4. 创建或更新对应的 GitHub Release

```bash
git tag v1.0.0
git push origin v1.0.0
```

需要的仓库 Secrets：

| Secret | 内容 |
| --- | --- |
| `APPLE_CERTIFICATE_P12_BASE64` | Developer ID Application 证书 `.p12` 的 Base64 |
| `APPLE_CERTIFICATE_PASSWORD` | 导出 `.p12` 时设置的密码 |
| `KEYCHAIN_PASSWORD` | CI 临时 keychain 的任意随机密码 |
| `APPLE_SIGNING_IDENTITY` | 可选；证书完整名称，留空会自动查找 |
| `APPLE_TEAM_ID` | Apple Developer Team ID |
| `APPLE_ID` | 用于公证的 Apple ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | Apple ID 的 App 专用密码 |

证书可用下面的方式转成 Base64：

```bash
base64 -i DeveloperIDApplication.p12 | pbcopy
```

没有配置签名 Secrets 时，工作流仍会生成通用版 artifact，但产物是 ad-hoc 签名，
**不会自动发布 Release**。ad-hoc 版本从网络下载后会被 Gatekeeper 拦截，不适合直接分发。

### 别人下载后能直接运行吗？

- **ad-hoc 签名（当前默认）**：不能保证双击直接运行。macOS 会提示无法验证开发者，
  需要右键「打开」，或在终端执行
  `xattr -dr com.apple.quarantine /Applications/RunCat.app` 移除隔离属性，
  不适合普通用户。
- **Developer ID 签名 + notarization**：可以。配置上面的 Secrets 后，Release 里的
  ZIP / DMG 包含已公证并 stapled 的 App，Intel 和 Apple Silicon Mac 都可以正常双击运行。
- 公证需要付费加入 Apple Developer Program。

本地也可以生成同样的通用版本：

```bash
RUNCAT_UNIVERSAL=1 RUNCAT_VERSION=1.0.0 ./scripts/build_app.sh release
RUNCAT_VERSION=1.0.0 RUNCAT_ARCH_LABEL=universal \
  RUNCAT_DISTRIBUTION_LABEL=adhoc ./scripts/package_app.sh
```

## 使用说明

1. 菜单栏出现小猫后，**点击**打开状态面板，**右键**打开快捷菜单。
2. 面板里的「跑者」可以调风格和速度；
   拖动倍率时，窗口顶部的大猫会立刻按新节奏跑，下面还会显示
   「当前节奏 X 帧/秒 · 跟随 CPU Y%」，方便确认设置生效。
3. 若同时安装了官方 RunCat，菜单栏会同时出现两只猫。
   本项目的猫点击后是上述面板；不想混淆可以先退出官方版本。

## 自制帧格式

- 支持 `png / jpg / jpeg / tiff / tif / heic`。
- 按**文件名顺序**播放（`frame_01.png`、`frame_02.png`……）。
- 建议 48×48 左右、透明背景、4–12 帧。
- 在「自制」窗口点「打开文件夹」，首次会放入一组示例帧，直接替换即可。

## 目录结构

```
Sources/RunCat/
├── main.swift / AppDelegate.swift      # App 生命周期（LSUIElement，无 Dock 图标）
├── StatusItemController.swift          # 菜单栏图标、动画节奏、NSPopover、右键菜单
├── Cat/CatRenderer.swift               # 四套猫的逐帧绘制（Core Graphics）
├── System/                             # CPU / 内存 / 储存 / 电池 / 网络采集
├── Model/SystemSnapshot.swift          # 数据模型
├── Pet/                                # 桌面萌宠、hook 队列、会话状态、CALayer 动画
├── UI/                                 # 面板、设置、商店、自制、关于
└── Support/                            # 偏好设置、窗口管理、离线渲染工具
scripts/build_app.sh                    # 一键打包
scripts/make_icns.py                    # 不依赖 iconutil 的 icns 生成
Resources/Info.plist
```

## 实现要点

| 模块 | 做法 |
| --- | --- |
| CPU | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` 两次采样求差，得到 user/system/idle |
| 内存 | `host_statistics64` + `vm_statistics64`：App = internal − purgeable，联动 = wired，压缩 = compressor；压力 = (联动 + 压缩) / 物理内存 |
| 储存 | `URLResourceValues.volumeAvailableCapacityForImportantUsage`（与 Finder 口径一致） |
| 电池 | `IOPSGetPowerSourceDescription` + IORegistry `AppleSmartBattery`（循环/温度/健康度） |
| 网络 | `NET_RT_IFLIST2` 读 64 位收发计数，`getifaddrs` 取本地 IP，SCDynamicStore 判断主网卡 |
| 菜单栏 | `NSStatusItem` + `CALayer` 的 `CAKeyframeAnimation` 逐帧播放，变速不重启动画，避免逐帧替换 `button.image` 触发 WindowServer 重绘 |
| 桌宠 | 透明 `NSPanel` + AppKit/Core Animation 原生绘制气泡、图片和所有状态动画；拖动交给 `NSWindow.performDrag`，由 Window Server 移动 |
| 面板 | `NSPopover` + `NSHostingController`，SwiftUI 绘制卡片与迷你曲线 |
| 猫 | 贝塞尔曲线 + 胶囊腿，8 帧循环，身体前倾/起伏/尾巴摆动 |

## 开发自检

```bash
swift build                       # 编译
.build/debug/RunCat --stats       # 打印一次真实系统采样
.build/debug/RunCat --hook-status # 查看本机 Agent hooks 状态
.build/debug/RunCat --install-hooks   # 为检测到的 Agent 安装 hooks
.build/debug/RunCat --uninstall-hooks # 只移除 RunCat 自己的 hooks
.build/debug/RunCat --render-popover /tmp/p.png          # 离屏渲染面板（深色）
.build/debug/RunCat --render-popover-light /tmp/p.png    # 浅色
.build/debug/RunCat --render-cat /tmp/cat.png classic    # 猫猫帧总览（classic/chubby/cheetah/kitten）
.build/debug/RunCat --render-icon /tmp/icon.png          # App 图标
```

隐藏诊断（开发用）：`RUNCAT_DIAGNOSTICS=/tmp/hb.log` 每秒写一行运行状态；
`RUNCAT_SHOW_POPOVER=1` 启动后自动弹面板；`RUNCAT_OPEN_WINDOW=runner|store|settings|custom|about`
启动后打开对应窗口。

## 已知限制

- 登录启动依赖 `SMAppService`，需要 App 位于 `/Applications` 且签名有效；
  ad-hoc 签名在部分系统上可能被拒绝，设置里会给出错误提示。
- 电池信息在无电池的 Mac mini / Mac Studio 上显示「未检测到」。
- 网络速度显示为主网卡的实时速率，与服务商/应用层统计可能存在差异。
- 桌宠目前使用 Cat Pet 兼容的 hook 队列；Cursor 的等待确认数据库补全、自动已读和
  自动抠图换形象尚未搬入。
