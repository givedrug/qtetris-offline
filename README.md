# QTetris · 单机版

> 逆向自《Q块单机 3.0.5.exe》的俄罗斯方块 macOS 原生复刻。最大特色:键盘 **DAS / ARR** 完全可调,把对战级手感带进单机练习。

![Swift](https://img.shields.io/badge/Swift-5.9-orange)
![Platform](https://img.shields.io/badge/macOS-13%2B-blue)
![SwiftPM](https://img.shields.io/badge/SwiftPM-zero%20deps-green)

---

## 简介

QTetris 把 Windows 上的《Q块单机 3.0.5.exe》重写为 macOS 原生应用。界面沿用原版 800×600 的视觉布局,核心逻辑通过反汇编原版关键算法(DAS/ARR 时间戳判定、踢墙、计分)逐项还原,并在此之上叠加了一套**现代 Tetris Guideline 合规实现**。

- **双玩法模式** — 经典模式复刻 QQ 原版手感;现代模式提供 SRS、锁定延迟、T-Spin、B2B+Combo 全套 Guideline 规则。
- **手感全可调** — DAS、ARR、软降速率、下落重力、攻击强度全部开放为滑块,并提供新手/进阶/大师预设。
- **原生零依赖** — 纯 SwiftUI + AppKit,SwiftPM 构建。引擎层不依赖 UI,可独立单元测试。
- **可量化性能** — 内置 `--bench` 热路径基准 + 正确性自检,碰撞检测零分配,关键路径纳秒级。

---

## 核心特色:DAS / ARR

这是 QTetris 区别于普通俄罗斯方块的灵魂——把对战级的键盘手感参数完全开放。

| 参数 | 含义 | 范围 | 默认 |
|------|------|------|------|
| **DAS** (Delayed Auto Shift) | 按住方向键后,首次自动重复前的等待时间 | `0 ~ 500 ms` | 110 |
| **ARR** (Auto Repeat Rate) | 进入连发后每次重复移动的间隔,`0` = 一帧贴墙 | `0 ~ 200 ms` | 30 |
| **软降速率** | 按住下键的下落速度 | `5 ~ 500 ms/格` | 35 |

```
按下方向键 → 立即移动 1 格 → 等待 DAS 毫秒 → 每 ARR 毫秒重复
```

> 原版用 `QueryPerformanceCounter` 取微秒时间戳逐键判定。QTetris 对用户呈现直观的**毫秒滑块**,但内部判定完全照搬原版的微秒时间戳比较逻辑,连首次重复阈值的计算基数都来自反汇编(普通方向键基数 `0x6b6c0` = 440000 µs)。

**预设档位**(参考火拼俄罗斯吧高手数据反推):

| 档位 | DAS | ARR | 软降 | 适合 |
|------|-----|-----|------|------|
| 新手 | 110 ms | 33 ms | 35 ms | 刚上手,移动平稳不打滑 |
| 进阶 | 80 ms | 15 ms | 20 ms | 有基础,追求连续摆放 |
| 大师 | 50 ms | 0 ms | 10 ms | 对战级,ARR=0 一推到底 |

---

## 玩法

标准 **10 列 × 20 行**棋盘,7 种方块(I/O/T/S/Z/J/L),**7-bag 随机**,NEXT 预览 2 个,每消 10 行升 1 级。

### 两种模式

| 对比项 | 经典模式 | 现代模式 (Guideline) |
|--------|----------|----------------------|
| 旋转系统 | 简单踢墙 | **SRS** 超级旋转系统(含 I 块专用踢墙表) |
| 锁定时机 | 撞地即锁 | **锁定延迟 500ms**,移动/旋转可重置(上限 15 次) |
| 高级技巧 | — | **T-Spin** 检测、**B2B**、**Combo** |
| 计分 | 经典 100/300/500/800 × 等级 | T-Spin / B2B / Combo 加权计分 |

两模式均支持 **Hold 暂存**(每方块限用一次)与 **Ghost 幽灵块**(可开关)。

### 攻击模式(可选)

模拟对战中"被送垃圾行"的压力训练。默认关闭,开启后每隔设定时间从底部顶起带洞垃圾行:

| 模式 | 行为 |
|------|------|
| 随机单洞 | 每行 1 个随机空洞(保证可解) |
| 随机多洞 | 每行 2~9 个随机洞,均匀分布 |
| 交替 | 洞间隔一格 + 相邻行错开,形成砖墙错位 |

### 下落重力

- **越来越快(渐进)** — 每升 1 级下落间隔缩短 0.07s,从 0.8s 起,封顶 0.05s。
- **固定速度** — 整局同一速度,`0.02s ~ 3.0s`。预设:悠闲 / 慢速 / 普通 / 快速 / 极速 / 疯狂。

---

## 控制(默认键位,可自定义重绑)

| 动作 | 默认键 |
|------|--------|
| 左移 / 右移 | `←` `→` |
| 软降 | `↓` |
| 硬降 / 开始 | `空格` |
| 顺时针旋转 | `↑` |
| 逆时针旋转 | `Z` |
| 暂存 Hold | `C` |
| 暂停 / 继续 | `P` |

---

## 架构

清晰的三层分离,引擎不依赖 UI 可独立测试:

```
KeyCaptureView (NSView 键盘捕获)
        ↓
GameViewModel (状态 + DAS/ARR + CVDisplayLink 60Hz 主循环)
        ↓
TetrisEngine (纯逻辑:碰撞/旋转/消行/T-Spin/计分)
        ↓
Snapshot(版本号) → GameView (Canvas 渲染)
```

| 文件 | 职责 |
|------|------|
| `Game/TetrisEngine.swift` | 核心引擎,纯逻辑 `final class` |
| `Game/GameViewModel.swift` | `ObservableObject`,状态/主循环/DAS·ARR 通道/持久化 |
| `Models/KeyRepeatConfig.swift` | DAS/ARR 状态机(值类型) + 微秒时钟 |
| `Models/Tetromino.swift` | 方块定义、7-bag、SRS/经典踢墙表、零分配取值 |
| `Models/GravityConfig.swift` `AttackConfig.swift` `KeyBindings.swift` | 各项配置 |
| `Views/GameView.swift` | 主视图,Canvas 棋盘绘制 |
| `Views/KeyCaptureView.swift` | NSView 响应链键盘捕获(无泄漏) |
| `Views/ChartPanel.swift` | 速度曲线图表 |
| `Bench.swift` | `--bench` 热路径基准 + 正确性自检 |

---

## 构建与运行

```bash
# 开发编译并运行
swift build
swift run QTetris

# 跑性能基准 + 正确性自检
swift run -c release QTetris --bench

# 打包成 .app(产物在 build/QTetris.app)
bash scripts/build-app.sh
```

**环境要求**:Swift 5.9 / macOS 13 (Ventura) 以上 / 无外部依赖。

---

## 性能优化亮点

经过一轮系统性 code review,在热路径与渲染层做了针对性优化,并以基准 + 7 项正确性自检验证:

- **零分配碰撞检测** — `forEachCell` 遍历替代 `.map` 出新数组,碰撞检测 ~85ns → **8.5ns**(约 10× 提升)。
- **棋盘单次写入** — 落子与消行合并到同一局部副本,消除每次锁定的多次整盘 COW 拷贝。
- **配置写盘防抖 + 后台队列** — 拖滑块不再每个中间值都同步写磁盘,主线程零阻塞。
- **背景图缓存 / 静态边框 GPU 缓存 / 子视图拆分** — 缩小 SwiftUI 每帧重绘范围。

---

*本项目为个人学习/练习用途的复刻,界面与玩法致敬原版《Q块单机》。*
