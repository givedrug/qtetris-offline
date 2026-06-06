import Foundation

/// 俄罗斯方块游戏引擎。10×20 标准棋盘。纯逻辑，不依赖 SwiftUI，便于单测。
///
/// 双模式：
/// - 经典模式（guidelineMode=false）：复刻 QQ 原版手感（简单踢墙、撞地即锁、经典计分）。
/// - 现代模式（guidelineMode=true）：现代 Tetris Guideline —— SRS 超级旋转系统、
///   锁定延迟（lock delay 500ms + 移动重置 15 次）、T-Spin 检测、B2B + Combo 计分。
final class TetrisEngine {
    static let cols = 10
    static let rows = 20

    /// 垃圾块在 grid 中的标记值（1..7 是 PieceType，8 = 攻击垃圾块）
    static let garbageValue = 8

    /// 棋盘：0=空，1..7=对应 PieceType 的 rawValue（用于上色），8=垃圾块
    private(set) var grid: [[Int]] { didSet { version &+= 1 } }
    private(set) var active: ActivePiece? { didSet { version &+= 1 } }
    /// next 预览队列（保留至少 2 个，复刻原版 NEXT 显示两个方块）
    private(set) var nextQueue: [PieceType] = [] { didSet { version &+= 1 } }
    /// 兼容旧接口：队首即下一个
    var nextType: PieceType { nextQueue.first ?? .T }
    private(set) var score = 0 { didSet { version &+= 1 } }
    private(set) var lines = 0 { didSet { version &+= 1 } }
    private(set) var level = 1 { didSet { version &+= 1 } }
    private(set) var blocks = 0 { didSet { version &+= 1 } }   // 已生成方块数(对应背景图"块数"标签)
    private(set) var isGameOver = false { didSet { version &+= 1 } }
    private(set) var isPaused = false { didSet { version &+= 1 } }

    /// 累计已送入的垃圾行数（道具栏显示）
    private(set) var attackLinesTotal = 0 { didSet { version &+= 1 } }
    /// 交替模式的行间奇偶状态：每塞一行翻转一次，使相邻行洞错开一格
    private var alternatingParity = 0

    /// 暂存(Hold)的方块类型；nil = 暂存格为空
    private(set) var holdType: PieceType? = nil { didSet { version &+= 1 } }
    /// 本次方块落定前是否已用过 Hold（每个方块只能 hold 一次，落定后才解锁）
    private(set) var holdUsedThisPiece = false { didSet { version &+= 1 } }

    /// 现代模式开关（应在 start() 之前由上层设置）
    var guidelineMode = false

    /// 最近一次消行/旋转的成就标签（如 "T-Spin Double"、"B2B Tetris"、"4 Combo"），用于 UI 提示。
    private(set) var lastClearLabel: String = "" { didSet { version &+= 1 } }
    /// 标签产生时刻，用于 UI 控制淡出
    private(set) var lastClearAt: TimeInterval = 0

    /// 可见状态版本号：任何会影响画面的字段变化时自增。
    private(set) var version: Int = 0

    // MARK: - 速度/消行 时间窗口统计
    private(set) var gameStartTime: TimeInterval = 0
    private var gameEndTime: TimeInterval = 0
    private var lockTimestamps: [TimeInterval] = []
    private var clearEvents: [(t: TimeInterval, n: Int)] = []
    private var pausedAccum: TimeInterval = 0
    private var pauseStartedAt: TimeInterval = 0

    private func nowSec() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    private func refNow() -> TimeInterval { gameEndTime > 0 ? gameEndTime : nowSec() }

    var elapsedSeconds: TimeInterval {
        guard gameStartTime > 0 else { return 0 }
        let extra = (isPaused && gameEndTime == 0) ? (nowSec() - pauseStartedAt) : 0
        return max(0, refNow() - gameStartTime - pausedAccum - extra)
    }

    var secondsSinceGameOver: TimeInterval {
        gameEndTime > 0 ? max(0, nowSec() - gameEndTime) : 0
    }

    var blocksPerSecAvg: Double {
        let t = elapsedSeconds
        return t > 0.5 ? Double(lockTimestamps.count) / t : 0
    }
    func blocksPerSec(window: TimeInterval) -> Double {
        let cutoff = refNow() - window
        let n = lockTimestamps.reduce(0) { $0 + ($1 >= cutoff ? 1 : 0) }
        let span = min(window, elapsedSeconds)
        return span > 0.2 ? Double(n) / span : 0
    }
    func linesInWindow(_ window: TimeInterval) -> Int {
        let cutoff = refNow() - window
        return clearEvents.reduce(0) { $0 + ($1.t >= cutoff ? $1.n : 0) }
    }

    /// 音效回调：引擎在关键事件触发，由上层播放（保持引擎不依赖 AppKit）
    enum SfxEvent { case move, rotate, lock, clear, drop, gameOver }
    var onSfx: ((SfxEvent) -> Void)?

    private var bag: [PieceType] = []

    var gravityInterval: Double {
        gravityConfig.interval(forLevel: level)
    }
    /// 下落速度配置（渐进加速 / 固定速度）。由 ViewModel 在开局前同步。
    var gravityConfig = GravityConfig.default

    // MARK: - 锁定延迟状态（仅现代模式）
    let lockDelayMs: Double = 500       // 落地后锁定前的延迟
    let maxLockResets = 15              // 移动重置上限（防无限转）
    private var lockAccumMs: Double = 0  // 落地后已累积的毫秒
    private var lockResetCount = 0       // 已用的移动重置次数
    private var pieceLowestY = Int.min   // 当前方块到达过的最低行（下降到新低则重置 reset 预算）

    // MARK: - T-Spin / 计分状态
    private var lastMoveWasRotation = false   // 最近一次成功动作是否为旋转（T-Spin 前置条件）
    private var lastKickIndex = 0             // 最近一次旋转用的踢墙序号（index 4 = 大踢墙 → full）
    private var b2bActive = false             // Back-to-Back 链是否激活
    private var comboCount = 0                // 连续消行数（combo）

    enum TSpin { case none, mini, full }

    init() {
        grid = Array(repeating: Array(repeating: 0, count: Self.cols), count: Self.rows)
        refillBagIfNeeded()
        fillQueue()
    }

    // MARK: - 生命周期

    func start() {
        grid = Array(repeating: Array(repeating: 0, count: Self.cols), count: Self.rows)
        score = 0; lines = 0; level = 1; blocks = 0
        isGameOver = false; isPaused = false
        attackLinesTotal = 0; alternatingParity = 0
        bag.removeAll()
        nextQueue.removeAll()
        gameStartTime = nowSec()
        gameEndTime = 0
        lockTimestamps.removeAll()
        clearEvents.removeAll()
        pausedAccum = 0; pauseStartedAt = 0
        b2bActive = false; comboCount = 0
        lastClearLabel = ""
        holdType = nil; holdUsedThisPiece = false
        refillBagIfNeeded()
        fillQueue()
        spawn()
    }

    func togglePause() {
        guard !isGameOver else { return }
        if isPaused {
            pausedAccum += nowSec() - pauseStartedAt
            isPaused = false
        } else {
            pauseStartedAt = nowSec()
            isPaused = true
        }
    }

    // MARK: - 7-bag 随机

    private func refillBagIfNeeded() {
        if bag.isEmpty { bag = PieceType.allCases.shuffled() }
    }
    private func drawFromBag() -> PieceType {
        refillBagIfNeeded()
        return bag.removeFirst()
    }
    private func fillQueue() {
        while nextQueue.count < 2 { nextQueue.append(drawFromBag()) }
    }

    /// 生成新方块在顶部中央。forced != nil 时强制用该类型（Hold 取出时用），否则从队列取。
    private func spawn(forced: PieceType? = nil) {
        let t: PieceType
        if let forced = forced {
            t = forced
        } else {
            t = nextQueue.removeFirst()
            fillQueue()
        }
        blocks += 1
        holdUsedThisPiece = false   // 新方块解锁 Hold
        let sys: RotationSystem = guidelineMode ? .srs : .classic
        // SRS 标准出生列：3-宽/4-宽包围盒都从第 3 列(0-indexed)起；经典沿用旧的居中值
        let startX = guidelineMode ? 3 : ((Self.cols - 4) / 2 + 1)
        var p = ActivePiece(type: t, rotation: 0, x: startX, y: 0, system: sys)
        if collides(p) {
            p.y -= 1
            if collides(p) { isGameOver = true; gameEndTime = nowSec(); active = nil; onSfx?(.gameOver); return }
        }
        active = p
        // 重置锁定延迟 + T-Spin 状态
        lockAccumMs = 0; lockResetCount = 0; pieceLowestY = p.y
        lastMoveWasRotation = false; lastKickIndex = 0
    }

    /// 暂存(Hold)：把当前方块存入暂存格。
    /// - 暂存格为空：存入当前块，生成队列下一个；
    /// - 暂存格有块：当前块与暂存块交换。
    /// 每个方块落定前只能 hold 一次（holdUsedThisPiece 锁定）。
    func hold() {
        guard !isPaused, !isGameOver, let cur = active, !holdUsedThisPiece else { return }
        let curType = cur.type
        if let stored = holdType {
            holdType = curType
            spawn(forced: stored)
        } else {
            holdType = curType
            spawn()   // 从队列取下一个
        }
        holdUsedThisPiece = true   // 锁定，直到下一个方块落定
        onSfx?(.rotate)
    }

    // MARK: - 碰撞检测

    private func collides(_ piece: ActivePiece) -> Bool {
        var hit = false
        piece.forEachCell { x, y in
            if x < 0 || x >= Self.cols || y >= Self.rows { hit = true; return false }
            if y >= 0 && grid[y][x] != 0 { hit = true; return false }
            return true   // 本格通过，继续检查下一格
        }
        return hit
    }

    /// 当前方块是否已落地（再下一格即碰撞）
    private func isPieceGrounded() -> Bool {
        guard var p = active else { return false }
        p.y += 1
        return collides(p)
    }

    // MARK: - 操作（返回是否成功）

    @discardableResult
    func moveLeft() -> Bool { move(dx: -1, dy: 0) }
    @discardableResult
    func moveRight() -> Bool { move(dx: 1, dy: 0) }

    @discardableResult
    private func move(dx: Int, dy: Int) -> Bool {
        guard var p = active, !isPaused, !isGameOver else { return false }
        p.x += dx; p.y += dy
        if !collides(p) {
            active = p
            lastMoveWasRotation = false   // 平移破坏 T-Spin 前置
            // 移动音由上层（tick）统一播一次，避免高速逐格 NSSound 阻塞主线程。
            noteLockReset()
            return true
        }
        return false
    }

    /// ARR=0「瞬间贴墙」专用：沿 dx 方向一次滑到不能再滑，**只触发一次** active 赋值
    /// （即只一次 version 自增 / 一次锁定重置），避免逐格 moveLeft×N 的 N 次 didSet 抖动。
    /// 返回是否至少移动了一格。
    @discardableResult
    func moveToWall(dx: Int) -> Bool {
        guard var p = active, !isPaused, !isGameOver, dx != 0 else { return false }
        var moved = false
        while true {
            var n = p; n.x += dx
            if collides(n) { break }
            p = n; moved = true
        }
        if moved {
            active = p              // 单次赋值：一次 version 自增
            lastMoveWasRotation = false
            noteLockReset()
        }
        return moved
    }

    /// 软降一格，成功 +1 分；落地行为依模式而定
    @discardableResult
    func softDrop() -> Bool {
        guard var p = active, !isPaused, !isGameOver else { return false }
        p.y += 1
        if !collides(p) {
            active = p
            score += 1
            lastMoveWasRotation = false
            noteLockReset()
            return true
        } else {
            // 现代模式：撞地不立即锁，交给锁定延迟；经典模式：撞地即锁
            if !guidelineMode { lockPiece() }
            return false
        }
    }

    /// 硬降：直接落到底，按下落格数计分，立即锁定（两种模式都即锁）
    func hardDrop() {
        guard var p = active, !isPaused, !isGameOver else { return }
        var dropped = 0
        while true {
            var n = p; n.y += 1
            if collides(n) { break }
            p = n; dropped += 1
        }
        active = p
        score += dropped * 2
        if dropped > 0 { lastMoveWasRotation = false }  // 硬降位移破坏 T-Spin（旋转后直接硬降仍算）
        onSfx?(.drop)
        lockPiece()
    }

    /// 重力下落（由计时器驱动）
    func gravityStep() {
        guard active != nil, !isPaused, !isGameOver else { return }
        if guidelineMode {
            // 现代模式：能下则下，不能下则不锁（锁定延迟由 stepLockDelay 处理）
            guard var p = active else { return }
            p.y += 1
            if !collides(p) { active = p; lastMoveWasRotation = false }
        } else {
            _ = softDropOrLock()
        }
    }
    @discardableResult
    private func softDropOrLock() -> Bool {
        guard var p = active else { return false }
        p.y += 1
        if !collides(p) { active = p; return true }
        lockPiece(); return false
    }

    /// 锁定延迟帧驱动（仅现代模式，由 GameViewModel.tick 每帧调用，传入本帧毫秒）
    func stepLockDelay(dtMs: Double) {
        guard guidelineMode, active != nil, !isPaused, !isGameOver else { return }
        if isPieceGrounded() {
            lockAccumMs += dtMs
            if lockAccumMs >= lockDelayMs { lockPiece() }
        } else {
            lockAccumMs = 0
        }
    }

    /// 成功移动/旋转后调用：处理"下降到新低位"全额重置 + "落地中移动"重置（最多 15 次）
    private func noteLockReset() {
        guard guidelineMode, let p = active else { return }
        if p.y > pieceLowestY {
            // 下降到从未到达的更低行：完全重置锁定计时与重置预算
            pieceLowestY = p.y
            lockResetCount = 0
            lockAccumMs = 0
            return
        }
        if isPieceGrounded(), lockResetCount < maxLockResets {
            lockResetCount += 1
            lockAccumMs = 0   // 移动重置：刷新锁定计时
        }
    }

    // MARK: - 旋转（带踢墙；现代用 SRS，经典用简单踢墙）

    @discardableResult
    func rotateCW() -> Bool { rotate(dir: 1) }
    @discardableResult
    func rotateCCW() -> Bool { rotate(dir: -1) }

    @discardableResult
    private func rotate(dir: Int) -> Bool {
        guard let p = active, !isPaused, !isGameOver else { return false }
        let from = ((p.rotation % 4) + 4) % 4
        let to = ((from + dir) % 4 + 4) % 4
        let kicks: [Cell] = (p.system == .srs)
            ? Tetromino.srsKicks(type: p.type, from: from, to: to)
            : Tetromino.kicks
        for (i, k) in kicks.enumerated() {
            var test = p
            test.rotation = to
            test.x += k.x; test.y += k.y
            if !collides(test) {
                active = test
                lastMoveWasRotation = true
                lastKickIndex = i
                onSfx?(.rotate)
                noteLockReset()
                return true
            }
        }
        return false
    }

    // MARK: - T-Spin 检测（3 角规则）

    private func detectTSpin() -> TSpin {
        guard guidelineMode, let p = active, p.type == .T, lastMoveWasRotation else { return .none }
        // T 的 3×3 包围盒四角（盒原点 p.x, p.y）
        let corners = [(p.x, p.y), (p.x+2, p.y), (p.x, p.y+2), (p.x+2, p.y+2)] // TL,TR,BL,BR
        func occupied(_ cx: Int, _ cy: Int) -> Bool {
            if cx < 0 || cx >= Self.cols || cy >= Self.rows { return true }  // 墙/地算占用
            if cy < 0 { return false }                                       // 天花板以上算空
            return grid[cy][cx] != 0
        }
        // 内联累加角点占用，省掉 corners.map / .filter 的临时数组分配
        let o0 = occupied(corners[0].0, corners[0].1)
        let o1 = occupied(corners[1].0, corners[1].1)
        let o2 = occupied(corners[2].0, corners[2].1)
        let o3 = occupied(corners[3].0, corners[3].1)
        let occ = [o0, o1, o2, o3]
        let count = (o0 ? 1:0) + (o1 ? 1:0) + (o2 ? 1:0) + (o3 ? 1:0)
        if count < 3 { return .none }
        // 朝向决定"前两角"（T 尖端方向那一侧）：0=尖朝上,1=右,2=下,3=左
        // 用 static 数组按 rot 下标取，避免每次 lock 重建字典 + 强解包。
        let rot = ((p.rotation % 4) + 4) % 4
        let (a, b) = Self.tspinFrontPairs[rot]
        if occ[a] && occ[b] { return .full }     // 前两角都占 → full
        if lastKickIndex == 4 { return .full }    // 大踢墙（TST/fin）→ 升级为 full
        return .mini
    }
    private static let tspinFrontPairs: [(Int, Int)] = [(0,1), (1,3), (2,3), (0,2)]
    private static let lineClearBase = [0, 100, 300, 500, 800]   // 0/1/2/3/4 行的基础分

    // MARK: - 锁定 + 消行

    private func lockPiece() {
        guard let p = active else { return }
        let tspin = detectTSpin()   // 写入棋盘前判定（角点不属于 T 自身格）
        // H1/H2 优化：落子写入 + 消行合并到同一个局部副本，最后只对 grid 赋值一次，
        // 避免逐格写入触发整盘 COW 拷贝、以及 lockPiece 写完又被 clearLines 整盘重建的冗余。
        var g = grid
        p.forEachCell { x, y in
            if y >= 0 { g[y][x] = p.type.rawValue }
            return true
        }
        lockTimestamps.append(nowSec())
        onSfx?(.lock)
        clearLines(tspin: tspin, into: &g)
        grid = g                    // 一次性赋值：单次 COW + 单次 version 自增
        // 锁定后重置锁定延迟状态
        lockAccumMs = 0; lockResetCount = 0
        spawn()
    }

    /// 在传入的棋盘副本上就地消行（不直接改 self.grid，由调用方统一赋值）
    private func clearLines(tspin: TSpin, into g: inout [[Int]]) {
        var newGrid = g.filter { row in row.contains(0) }
        let cleared = Self.rows - newGrid.count
        if cleared > 0 {
            let empty = Array(repeating: Array(repeating: 0, count: Self.cols), count: cleared)
            newGrid = empty + newGrid
            g = newGrid
            lines += cleared
            level = lines / 10 + 1
            clearEvents.append((nowSec(), cleared))
            onSfx?(.clear)
        }

        if guidelineMode {
            applyGuidelineScore(tspin: tspin, cleared: cleared)
        } else {
            // 经典计分：1/2/3/4 行 = 100/300/500/800 × 等级
            if cleared > 0 {
                let base = Self.lineClearBase[min(cleared, 4)]
                score += base * level
                // 经典模式也显示成就文字（Single/Double/Triple/Tetris）
                setLabel(["", "Single", "Double", "Triple", "Tetris"][min(cleared, 4)])
            }
        }
    }

    /// 现代 Guideline 计分：T-Spin / Tetris / B2B / Combo
    private func applyGuidelineScore(tspin: TSpin, cleared: Int) {
        // 无消行：T-Spin / T-Spin Mini 仍给分；否则断 combo
        if cleared == 0 {
            comboCount = 0
            switch tspin {
            case .full: score += 400 * level; setLabel("T-Spin")
            case .mini: score += 100 * level; setLabel("T-Spin Mini")
            case .none: break
            }
            return
        }

        // 基础分
        var base: Int
        switch (tspin, cleared) {
        case (.none, 1): base = 100 * level
        case (.none, 2): base = 300 * level
        case (.none, 3): base = 500 * level
        case (.none, 4): base = 800 * level
        case (.full, 1): base = 800 * level
        case (.full, 2): base = 1200 * level
        case (.full, 3): base = 1600 * level
        case (.mini, 1): base = 200 * level
        case (.mini, 2): base = 400 * level
        default:         base = Self.lineClearBase[min(cleared, 4)] * level
        }

        // "困难消除" = Tetris(4) 或 任意带消行的 T-Spin → 维持/触发 B2B
        let difficult = (cleared == 4) || (tspin != .none)
        var label = clearName(tspin: tspin, cleared: cleared)
        if difficult {
            if b2bActive { base = Int(Double(base) * 1.5); label = "B2B " + label }
            b2bActive = true
        } else {
            b2bActive = false   // 普通消除断 B2B
        }

        // Combo：连续消行，从第 2 个起每个 +50×combo×level
        comboCount += 1
        let comboBonus = comboCount > 1 ? 50 * (comboCount - 1) * level : 0

        score += base + comboBonus
        if comboCount > 1 { label += " · \(comboCount - 1) Combo" }
        setLabel(label)
    }

    private func clearName(tspin: TSpin, cleared: Int) -> String {
        switch tspin {
        case .full:
            return ["", "T-Spin Single", "T-Spin Double", "T-Spin Triple"][min(cleared, 3)]
        case .mini:
            return cleared == 1 ? "T-Spin Mini Single" : "T-Spin Mini Double"
        case .none:
            return ["", "Single", "Double", "Triple", "Tetris"][min(cleared, 4)]
        }
    }

    private func setLabel(_ s: String) {
        lastClearLabel = s
        lastClearAt = nowSec()
    }

    // MARK: - 攻击 / 垃圾行
    //
    // 性能说明：本区方法仅在「攻击触发的那一帧」被调用（每 intervalSec 秒一次），
    // 绝不在按键 / DAS / ARR 热路径上。单次成本是 O(rows×cols)=O(200) 纯数组操作，
    // 单帧可忽略。未启用攻击时上层根本不会调用到这里。

    /// 顶起 n 行垃圾（从底部塞入，已有方块整体上移 n 行）。按 mode 开洞。
    /// 若把已有方块顶出棋盘顶部 → 判定 Game Over。
    func pushGarbageLines(_ n: Int, mode: AttackMode) {
        guard !isGameOver, !isPaused, n > 0, gameStartTime > 0 else { return }

        var newGrid = grid
        var added = 0
        for _ in 0..<n {
            // 顶行溢出判定：最顶行已有方块 → 再上移就会顶出天花板 → 结束
            if newGrid[0].contains(where: { $0 != 0 }) {
                grid = newGrid
                attackLinesTotal += added
                isGameOver = true; gameEndTime = nowSec(); active = nil
                onSfx?(.gameOver)
                return
            }
            newGrid.removeFirst()                       // 丢弃顶行（已确认为空）
            newGrid.append(makeGarbageRow(mode: mode))  // 底部追加一行垃圾
            added += 1
        }
        grid = newGrid
        attackLinesTotal += added

        // 活动方块：棋盘整体上移后，若它与垃圾/已落定方块重叠，向上顶到不重叠处；
        // 顶到顶部仍重叠则结束。（活动方块在空中时通常不重叠，循环零次。）
        if var p = active {
            var guardCount = 0
            while collides(p) && guardCount < Self.rows {
                p.y -= 1
                guardCount += 1
            }
            if collides(p) {
                isGameOver = true; gameEndTime = nowSec(); active = nil
                onSfx?(.gameOver)
            } else {
                active = p
            }
        }
    }

    /// 按模式生成一行垃圾：长度 = cols，垃圾块 = garbageValue，洞 = 0。
    private func makeGarbageRow(mode: AttackMode) -> [Int] {
        let cols = Self.cols
        let g = Self.garbageValue
        var row = Array(repeating: g, count: cols)

        switch mode {
        case .randomSingle:
            // 单洞：随机 1 列留空（标准对战垃圾行，保证可解）
            row[Int.random(in: 0..<cols)] = 0

        case .randomMulti:
            // 多洞：随机挖 2~(cols-1) 个洞（至少留 1 块垃圾，否则空行无意义）。
            // cols=10 时即 2~9 个洞，均匀分布。
            let want = Int.random(in: 2...(cols - 1))
            var holes = Set<Int>()
            while holes.count < want { holes.insert(Int.random(in: 0..<cols)) }
            for h in holes { row[h] = 0 }

        case .alternating:
            // 交替间隔：洞落在偶/奇列，相邻行靠 parity 翻转错开一格（砖墙错位）
            for c in 0..<cols where c % 2 == alternatingParity { row[c] = 0 }
            alternatingParity ^= 1
        }
        return row
    }
}
