import SwiftUI
import AppKit
import Combine
import CoreVideo

/// 游戏视图模型：驱动引擎 + 重力计时 + DAS/ARR 输入轮询 + 音效。
final class GameViewModel: ObservableObject {

    /// 包一层让 SwiftUI 能观察引擎快照变化
    final class Engine: ObservableObject {
        let core = TetrisEngine()
        @Published var snapshot = Snapshot()
        var nextQueue: [PieceType] { core.nextQueue }
        var isGameOver: Bool { snapshot.isGameOver }
        var isPaused: Bool { snapshot.isPaused }

        struct Snapshot {
            var grid: [[Int]] = Array(repeating: Array(repeating: 0, count: TetrisEngine.cols),
                                      count: TetrisEngine.rows)
            var active: ActivePiece? = nil
            var nextQueue: [PieceType] = []
            var score = 0, lines = 0, level = 1, blocks = 0
            var isGameOver = false, isPaused = false
            var hasStarted = false   // 是否已开过局(用于"按键开始"提示)
            // 速度/消行 时间窗口统计
            var bpsAvg = 0.0       // 整局每秒块数
            var bps60 = 0.0        // 近60秒每秒块数
            var bps10 = 0.0        // 近10秒每秒块数
            var bps3  = 0.0        // 近3秒每秒块数
            var lines60 = 0        // 近60秒消行
            var lines10 = 0        // 近10秒消行
            var lines3  = 0        // 近3秒消行
            var clearLabel = ""        // 现代模式成就标签（T-Spin/Tetris/B2B/Combo）
            var clearLabelAt = 0.0     // 标签产生时刻（UI 淡出用）
            var holdType: PieceType? = nil   // 暂存方块
            var holdUsed = false             // 本方块是否已用过 Hold（UI 置灰提示）
            var attackLinesTotal = 0         // 累计已送入的垃圾行（道具栏显示）

            /// 成就事件：把标签和时刻捆成一个 Equatable 值，
            /// UI 用它做 onChange，避免标签和时间戳分两次读取造成"显示上一次消除"的错位。
            struct ClearEvent: Equatable { var label: String; var at: Double }
            var clearEvent: ClearEvent { ClearEvent(label: clearLabel, at: clearLabelAt) }
        }
        func sync() {
            snapshot = Snapshot(grid: core.grid, active: core.active,
                                nextQueue: core.nextQueue,
                                score: core.score, lines: core.lines, level: core.level,
                                blocks: core.blocks,
                                isGameOver: core.isGameOver, isPaused: core.isPaused,
                                hasStarted: core.gameStartTime > 0,
                                bpsAvg: core.blocksPerSecAvg,
                                bps60: core.blocksPerSec(window: 60),
                                bps10: core.blocksPerSec(window: 10),
                                bps3:  core.blocksPerSec(window: 3),
                                lines60: core.linesInWindow(60),
                                lines10: core.linesInWindow(10),
                                lines3:  core.linesInWindow(3),
                                clearLabel: core.lastClearLabel,
                                clearLabelAt: core.lastClearAt,
                                holdType: core.holdType,
                                holdUsed: core.holdUsedThisPiece,
                                attackLinesTotal: core.attackLinesTotal)
        }
    }

    @Published var engine = Engine()
    @Published var keyConfig = KeyRepeatConfig.default {
        didSet { saveConfig() }
    }
    @Published var elapsedText = "00:00.000"
    @Published var soundOn = true {
        didSet { SoundPlayer.shared.enabled = soundOn; saveConfig() }
    }
    /// 背景音乐开关
    @Published var bgmOn = true {
        didSet { BgmPlayer.shared.enabled = bgmOn; saveConfig() }
    }
    /// 背景音乐曲目（back1 / back2）
    @Published var bgmTrack: BgmPlayer.Track = .back1 {
        didSet { BgmPlayer.shared.track = bgmTrack; saveConfig() }
    }
    /// 用户自定义预设（"我的预设"）。nil = 尚未保存过。
    @Published var customPreset: KeyRepeatConfig? = nil {
        didSet { saveConfig() }
    }
    /// 现代模式（Tetris Guideline：SRS + 锁定延迟 + T-Spin + B2B/Combo）。
    /// 切换后下一局生效（已通过 engine.core.guidelineMode 在 startGame 前同步）。
    @Published var guidelineMode = false {
        didSet {
            engine.core.guidelineMode = guidelineMode
            saveConfig()
        }
    }
    /// 落点虚影（Ghost）显示开关
    @Published var ghostEnabled = true { didSet { saveConfig() } }
    /// 暂存(Hold)功能开关
    @Published var holdEnabled = true { didSet { saveConfig() } }
    /// 攻击（垃圾行）配置。默认关闭。
    @Published var attackConfig = AttackConfig.default {
        didSet {
            // 关闭攻击时清空累加器，重开时从 0 计时
            if !attackConfig.enabled { attackAccum = 0 }
            saveConfig()
        }
    }
    /// 自定义按键绑定
    @Published var keyBindings = KeyBindings.default { didSet { saveConfig() } }

    /// 下落速度配置（越来越快 / 固定速度）。改动下一局生效（开局前同步到引擎）。
    @Published var gravityConfig = GravityConfig.default {
        didSet {
            engine.core.gravityConfig = gravityConfig
            saveConfig()
        }
    }

    /// 速度曲线采样点：每 0.5s 采一次。`t`=自开局起的秒数（用于详细图横坐标）。
    /// 三条线分别是近60秒/近10秒/近3秒的瞬时速度。
    struct SpeedSample { var t: Double; var bps60: Double; var bps10: Double; var bps3: Double }
    @Published var speedHistory: [SpeedSample] = []      // 小图：仅近 60 秒环形窗口
    @Published var fullHistory: [SpeedSample] = []       // 详细图：整局完整曲线(不裁剪)
    private let sampleInterval: Double = 0.5     // 采样间隔秒
    private let historyDuration: Double = 60      // 小图覆盖时长秒
    private var lastSampleAt: UInt64 = 0

    // DAS/ARR 通道
    private var leftCh = DASChannel()
    private var rightCh = DASChannel()
    private var softCh = SoftDropChannel()
    /// 方向键「物理按下」状态（区别于 DAS 通道的激活状态）。
    /// 用于复刻 jstris 行为：左右同按时后按者抢占连发；松开后按者后，
    /// 若先按者仍物理按住，则自动恢复其 DAS（避免高手快速微调时「卡键」）。
    private var leftPhysicallyDown = false
    private var rightPhysicallyDown = false

    private var displayLink: CVDisplayLink?
    private var gravityAccum: Double = 0
    /// 攻击计时累加器（秒）。仅在 tick 末尾累加，与按键热路径无关。
    private var attackAccum: Double = 0
    private var lastTick: UInt64 = 0
    private var lastUISync: UInt64 = 0   // 上次触发 UI 重绘的时刻（节流用）
    private var lastCooldownShown: Int = -1   // 上次已渲染的重开倒计时秒数（用于精确刷到 0）
    private var engineForwarder: AnyCancellable?
    private var isLoadingConfig = false   // 加载配置时抑制 didSet 回写

    init() {
        loadConfig()
        SoundPlayer.shared.enabled = soundOn
        // 引擎音效回调 → 播放器
        engine.core.onSfx = { [weak self] ev in
            if ev == .gameOver { BgmPlayer.shared.stop() }   // 游戏结束停 BGM
            guard self?.soundOn == true else { return }
            SoundPlayer.shared.handle(ev)
        }
        // 嵌套 ObservableObject：engine 的 snapshot 变化需冒泡到 vm，
        // 否则 GameView（只观察 vm）里读 vm.engine.* 的 UI（暂停/继续按钮文字、按钮文字色）不会刷新。
        engineForwarder = engine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // BGM 初始状态同步到播放器（开关 + 曲目从持久化配置读入）
        BgmPlayer.shared.enabled = bgmOn
        BgmPlayer.shared.track = bgmTrack
        engine.sync()
    }

    /// 切换暂停，并同步 BGM 暂停/恢复（按钮 & P 键统一走这里）
    func togglePauseWithBgm() {
        engine.core.togglePause()
        engine.sync()
        if engine.core.isPaused { BgmPlayer.shared.pause() }
        else { BgmPlayer.shared.resume() }
    }

    // MARK: - 主循环（CVDisplayLink：锁屏幕刷新率的稳定帧时钟）
    //
    // 之前用 Timer.scheduledTimer(120Hz) 跑循环，但 macOS 的 Timer 由 RunLoop 调度，
    // 会被窗口重绘/事件挤占，实际触发时间抖动很大（本该 8ms 偶尔拖到 30-40ms）。
    // ARR 调小时，累加器为补偿这种抖动会在「卡顿那一帧」一次补发多格移动 → 方块成块跳动 =
    // 用户感知的「调快后不连贯」。
    //
    // CVDisplayLink 是 macOS 原生的垂直同步帧时钟（游戏循环标准做法），跟着屏幕 vsync 走，
    // 不受 RunLoop 事件干扰，每帧间隔稳定。dt 仍用 MicroClock 实测，所以累加器逻辑零改动。

    func startLoop() {
        lastTick = MicroClock.now()
        stopLoop()

        var link: CVDisplayLink?
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard let link else { return }

        // 回调在 CVDisplayLink 的独立后台线程触发，用 Unmanaged 把 self 传进去，
        // 在回调里派发回主线程跑 tick（引擎与状态机都在主线程，避免数据竞争）。
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { (_, _, _, _, _, ctx) -> CVReturn in
            guard let ctx else { return kCVReturnSuccess }
            let vm = Unmanaged<GameViewModel>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { vm.tick() }
            return kCVReturnSuccess
        }, userInfo)

        displayLink = link
        CVDisplayLinkStart(link)
    }

    func stopLoop() {
        if let link = displayLink {
            CVDisplayLinkStop(link)
        }
        displayLink = nil
    }

    deinit {
        if let link = displayLink { CVDisplayLinkStop(link) }
    }

    /// 游戏结束后的冷却时间（秒）：结束后需等待这么久才能开下一局，防误触连开。
    let restartCooldown: TimeInterval = 3.0

    /// 当前是否允许开新一局：未在冷却期内（结束未满 restartCooldown 秒则禁止）。
    var canStartNewGame: Bool {
        guard engine.core.isGameOver else { return true }
        return engine.core.secondsSinceGameOver >= restartCooldown
    }

    /// 游戏是否正在进行中（已开局 + 未结束 + 未暂停）——用于隐藏鼠标光标。
    var isActivelyPlaying: Bool {
        engine.core.gameStartTime > 0 && !engine.core.isGameOver && !engine.core.isPaused
    }

    /// 冷却剩余秒数（向上取整，0 表示可开局），用于 UI 倒计时提示。
    var restartCooldownRemaining: Int {
        guard engine.core.isGameOver else { return 0 }
        let left = restartCooldown - engine.core.secondsSinceGameOver
        return left > 0 ? Int(ceil(left)) : 0
    }

    func startGame() {
        guard canStartNewGame else { return }   // 冷却期内忽略开局请求
        engine.core.guidelineMode = guidelineMode   // 确保本局采用当前模式
        engine.core.gravityConfig = gravityConfig    // 确保本局采用当前下落速度配置
        engine.core.start()
        gravityAccum = 0
        attackAccum = 0
        leftCh.release(); rightCh.release(); softCh.release()
        leftPhysicallyDown = false; rightPhysicallyDown = false
        speedHistory.removeAll()
        fullHistory.removeAll()
        lastSampleAt = MicroClock.now()
        engine.sync()
        if soundOn { SoundPlayer.shared.playReady() }   // Ready Go 提示音
        BgmPlayer.shared.start()                        // 开局起播 BGM（循环）
    }

    /// 退出游戏（点击「退出」按钮）
    func quitGame() {
        NSApp.terminate(nil)
    }

    private func tick() {
        let now = MicroClock.now()
        var dt = now &- lastTick
        lastTick = now

        // dt 钳制：单帧最多按 50ms 计。系统繁忙/切窗导致某帧间隔过大时，
        // 若不钳制，累加器会在这一帧一次补发一大批移动 → 方块爆发式瞬移（视觉「不连贯」）。
        // 超时部分直接丢弃，保证手感平滑而非追帧。
        let maxDt: UInt64 = 50_000   // 50ms
        if dt > maxDt { dt = maxDt }

        let beforeVersion = engine.core.version

        if engine.core.gameStartTime == 0 || engine.core.isGameOver || engine.core.isPaused {
            // 未开局/暂停/结束：不处理输入与重力。仅在状态刚变化时刷一次，避免空转。
            syncIfNeeded(now: now, beforeVersion: beforeVersion)
            return
        }

        // DAS/ARR：左右移动（左右互斥，最后按下的优先——这里同时按则都处理）
        var movedHorizontally = false
        let lr = leftCh.poll(now: now, dt: dt, config: keyConfig)
        if lr > 0 {
            if lr == DASChannel.toWall {
                if engine.core.moveToWall(dx: -1) { movedHorizontally = true }
            } else {
                for _ in 0..<lr { if !engine.core.moveLeft() { break }; movedHorizontally = true }
            }
        }
        let rr = rightCh.poll(now: now, dt: dt, config: keyConfig)
        if rr > 0 {
            if rr == DASChannel.toWall {
                if engine.core.moveToWall(dx: 1) { movedHorizontally = true }
            } else {
                for _ in 0..<rr { if !engine.core.moveRight() { break }; movedHorizontally = true }
            }
        }
        // 移动音效：本帧无论移动了多少格，只播一次（避免高速连发塞满主线程）
        if movedHorizontally, soundOn { SoundPlayer.shared.handle(.move) }

        // 软降连发：触底（softDrop 返回 false）立即停，避免锁定后误降新方块
        let sd = softCh.poll(dt: dt, config: keyConfig)
        if sd > 0 {
            for _ in 0..<sd { if !engine.core.softDrop() { break } }
        }

        // 重力：累加器减法保留余数（不清零），避免每次触发丢弃残余时间导致节奏漂移
        gravityAccum += Double(dt) / 1_000_000.0
        let gi = engine.core.gravityInterval
        if gravityAccum >= gi {
            gravityAccum -= gi
            if gravityAccum >= gi { gravityAccum = 0 }   // 卡顿大 dt 兜底：最多补一步，不爆发
            engine.core.gravityStep()
        }

        // 锁定延迟（仅现代模式生效；经典模式内部直接 return）
        engine.core.stepLockDelay(dtMs: Double(dt) / 1000.0)

        // ── 攻击计时（放在所有按键/重力处理之后，绝不干扰按键热路径）──
        // 关闭攻击时 O(1) 直接跳过；开启时也只是一次浮点加法+比较，到点才顶垃圾行。
        stepAttack(dt: dt)

        syncIfNeeded(now: now, beforeVersion: beforeVersion)
        sampleSpeed(now: now)
    }

    /// 攻击计时步进：仅在 tick 末尾调用一次。极轻量，未启用时立即返回。
    private func stepAttack(dt: UInt64) {
        guard attackConfig.enabled else { return }   // 关闭 = 零开销
        attackAccum += Double(dt) / 1_000_000.0
        if attackAccum >= attackConfig.intervalSec {
            attackAccum -= attackConfig.intervalSec
            engine.core.pushGarbageLines(attackConfig.linesPerWave, mode: attackConfig.mode)
        }
    }

    /// 距下一波攻击的剩余秒数（向上取整）。攻击关闭/未开局返回 0。仅 UI 读取。
    var attackCountdown: Int {
        guard attackConfig.enabled,
              engine.core.gameStartTime > 0,
              !engine.core.isGameOver else { return 0 }
        let left = attackConfig.intervalSec - attackAccum
        return left > 0 ? Int(ceil(left)) : 0
    }

    /// 节流刷新（核心优化）：120Hz 的输入轮询照常跑，但只在
    ///  ① 棋盘状态真的变了（version 改变），或
    ///  ② 游戏进行中、距上次刷新已 ≥ 1/30 秒（驱动毫秒秒表 + 曲线小图），或
    ///  ③ 结束后重开倒计时的秒数发生跳变（3→2→1→0，确保归 0 时恢复"开始"提示/按钮）
    /// 时才 sync() 触发 SwiftUI 重绘。画面没变就不重绘，空闲 CPU 大降。
    private func syncIfNeeded(now: UInt64, beforeVersion: Int) {
        let changed = engine.core.version != beforeVersion
        let sinceUI = Double(now &- lastUISync) / 1_000_000.0
        let running = engine.core.gameStartTime > 0 && !engine.core.isGameOver && !engine.core.isPaused

        // 重开倒计时：秒数变化时刷一帧（含归 0 恢复提示的最后一帧）
        var cooldownChanged = false
        if engine.core.isGameOver {
            let remain = restartCooldownRemaining
            if remain != lastCooldownShown {
                lastCooldownShown = remain
                cooldownChanged = true
            }
        } else {
            lastCooldownShown = -1
        }

        let timerTick = running && sinceUI >= (1.0 / 30.0)
        if changed || timerTick || cooldownChanged {
            lastUISync = now
            engine.sync()
            updateTime()
        }
    }

    /// 每 sampleInterval 秒采一次速度。小图存近 60 秒环形窗口，详细图存整局完整曲线。
    private func sampleSpeed(now: UInt64) {
        // 未开局不采样（避免空闲时 t=0 的无效点堆积）
        guard engine.core.gameStartTime > 0 else { return }
        let elapsedUs = now &- lastSampleAt
        guard Double(elapsedUs) / 1_000_000.0 >= sampleInterval else { return }
        lastSampleAt = now
        let s = engine.snapshot
        let t = engine.core.elapsedSeconds   // 自开局起的秒数（结束后冻结）
        let sample = SpeedSample(t: t, bps60: s.bps60, bps10: s.bps10, bps3: s.bps3)
        // 小图：环形窗口
        speedHistory.append(sample)
        let maxCount = Int(historyDuration / sampleInterval)
        if speedHistory.count > maxCount {
            speedHistory.removeFirst(speedHistory.count - maxCount)
        }
        // 详细图：完整整局（设上限防极端长局爆内存，约 30 分钟）
        if fullHistory.count < 3600 {
            fullHistory.append(sample)
        }
    }

    private func updateTime() {
        guard engine.core.gameStartTime > 0 else { elapsedText = "00:00.000"; return }
        let t = engine.core.elapsedSeconds
        let m = Int(t) / 60
        let s = Int(t) % 60
        let ms = Int((t - floor(t)) * 1000)
        elapsedText = String(format: "%02d:%02d.%03d", m, s, ms)
    }

    // MARK: - 键盘事件入口（由 KeyCaptureView 调用）

    /// 复位全部输入通道状态。窗口失焦时由 KeyCaptureView 调用，
    /// 防止"按住方向键时切走窗口、keyUp 边沿丢失"导致的卡键/方块自走。
    func resetInputState() {
        leftCh.release(); rightCh.release(); softCh.release()
        leftPhysicallyDown = false; rightPhysicallyDown = false
    }

    func keyDown(_ key: GameKey, isRepeat: Bool) {
        guard !isRepeat else { return }  // 系统级重复忽略，自己用 DAS/ARR
        let now = MicroClock.now()

        // 未开始 / 已结束时：任意方向键或空格都开始新一局（暂停键除外）
        if (engine.core.gameStartTime == 0 || engine.core.isGameOver), key != .pause {
            startGame()
            return
        }

        switch key {
        case .left:
            // 左右互斥：按下左则挂起右的连发（手感更可控）
            leftPhysicallyDown = true
            rightCh.release()
            _ = leftCh.press(now: now)
            if engine.core.moveLeft(), soundOn { SoundPlayer.shared.handle(.move) }
            engine.sync()
        case .right:
            rightPhysicallyDown = true
            leftCh.release()
            _ = rightCh.press(now: now)
            if engine.core.moveRight(), soundOn { SoundPlayer.shared.handle(.move) }
            engine.sync()
        case .down:
            _ = softCh.press()
            engine.core.softDrop()
            engine.sync()
        case .rotate:
            engine.core.rotateCW()
            engine.sync()
        case .rotateCCW:
            engine.core.rotateCCW()
            engine.sync()
        case .hold:
            if holdEnabled {
                engine.core.hold()
                // hold 会重置左右连发状态，避免交换后方块跟着乱跑
                leftCh.release(); rightCh.release(); softCh.release()
                leftPhysicallyDown = false; rightPhysicallyDown = false
                engine.sync()
            }
        case .hardDrop:
            // 游戏未开始/已结束时，空格 = 開始；游戏中 = 硬降
            if engine.core.isGameOver || engine.core.active == nil {
                startGame()
            } else {
                engine.core.hardDrop(); engine.sync()
            }
        case .pause:
            togglePauseWithBgm()
        }
    }

    func keyUp(_ key: GameKey) {
        let now = MicroClock.now()
        switch key {
        case .left:
            leftPhysicallyDown = false
            leftCh.release()
            // jstris 行为：若右键仍物理按住，恢复其连发（重启 DAS，立即补一格）
            if rightPhysicallyDown {
                _ = rightCh.press(now: now)
                if !engine.core.isGameOver, !engine.core.isPaused,
                   engine.core.gameStartTime != 0 {
                    _ = engine.core.moveRight()
                    engine.sync()
                }
            }
        case .right:
            rightPhysicallyDown = false
            rightCh.release()
            if leftPhysicallyDown {
                _ = leftCh.press(now: now)
                if !engine.core.isGameOver, !engine.core.isPaused,
                   engine.core.gameStartTime != 0 {
                    _ = engine.core.moveLeft()
                    engine.sync()
                }
            }
        case .down:  softCh.release()
        default: break
        }
    }

    // MARK: - 配置持久化

    private var configURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QTetris", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("keyconfig.json")
    }
    // 配置写盘防抖：拖动滑块时 didSet 会高频触发，取消上一个 pending 任务，
    // 0.4s 内无新变更才真正落盘；写盘本身放后台串行队列，不阻塞主线程。
    private var saveWorkItem: DispatchWorkItem?
    private static let saveQueue = DispatchQueue(label: "qtetris.config.save", qos: .utility)
    private func saveConfig() {
        guard !isLoadingConfig else { return }
        let s = PersistedSettings(key: keyConfig, soundOn: soundOn,
                                  bgmOn: bgmOn, bgmTrack: bgmTrack.rawValue,
                                  customPreset: customPreset,
                                  guidelineMode: guidelineMode,
                                  ghostEnabled: ghostEnabled,
                                  holdEnabled: holdEnabled,
                                  keyBindings: keyBindings,
                                  attackConfig: attackConfig,
                                  gravityConfig: gravityConfig)
        let url = configURL
        saveWorkItem?.cancel()
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(s) { try? data.write(to: url) }
        }
        saveWorkItem = work
        Self.saveQueue.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    private func loadConfig() {
        guard let data = try? Data(contentsOf: configURL) else { return }
        isLoadingConfig = true
        defer { isLoadingConfig = false }
        // 新格式：完整设置
        if let s = try? JSONDecoder().decode(PersistedSettings.self, from: data) {
            keyConfig = s.key
            soundOn = s.soundOn
            bgmOn = s.bgmOn
            bgmTrack = BgmPlayer.Track(rawValue: s.bgmTrack) ?? .back1
            customPreset = s.customPreset   // 旧 json 无此字段 → 解码为 nil
            guidelineMode = s.guidelineMode ?? false   // 旧 json 无此字段 → 默认经典模式
            ghostEnabled = s.ghostEnabled ?? true
            holdEnabled = s.holdEnabled ?? true
            keyBindings = s.keyBindings ?? .default
            attackConfig = s.attackConfig ?? .default
            gravityConfig = s.gravityConfig ?? .default
            engine.core.gravityConfig = gravityConfig
        } else if let c = try? JSONDecoder().decode(KeyRepeatConfig.self, from: data) {
            // 旧格式兼容：只有键盘配置
            keyConfig = c
        }
    }
}

/// 持久化设置（键盘 + 音效 + BGM 开关/曲目 + 自定义预设 + 现代模式 + Ghost/Hold/改键）
private struct PersistedSettings: Codable {
    var key: KeyRepeatConfig
    var soundOn: Bool
    var bgmOn: Bool
    var bgmTrack: String
    var customPreset: KeyRepeatConfig?   // 可选 → 向下兼容旧 json
    var guidelineMode: Bool?             // 可选 → 向下兼容旧 json
    var ghostEnabled: Bool?              // 可选 → 向下兼容旧 json
    var holdEnabled: Bool?               // 可选 → 向下兼容旧 json
    var keyBindings: KeyBindings?        // 可选 → 向下兼容旧 json
    var attackConfig: AttackConfig?      // 可选 → 向下兼容旧 json
    var gravityConfig: GravityConfig?    // 可选 → 向下兼容旧 json
}

enum GameKey { case left, right, down, rotate, rotateCCW, hardDrop, hold, pause }
