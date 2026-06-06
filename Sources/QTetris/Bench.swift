import Foundation

/// 热路径性能基准（`QTetris --bench`）。
///
/// 目的：量化 DAS/ARR/软降状态机 + 引擎移动/碰撞检测的吞吐，证明零分配优化的实际收益，
/// 并作为可重复运行的性能回归基线（企业级要求：优化必须可度量，而非凭感觉）。
///
/// 度量方式：纯 CPU 微基准，单线程，关闭一切 IO / UI，用 mach 绝对时间高精度计时。
enum HotPathBenchmark {

    /// 防死代码消除的「黑洞」：把结果汇聚进去，强制编译器保留计算。
    /// 不加这个，release 优化器会因「返回值未被使用」整段删除热路径 → 基准虚高造假。
    static var sink: UInt64 = 0
    @inline(never) static func blackHole(_ v: Int) { sink = sink &+ UInt64(bitPattern: Int64(v)) }
    @inline(never) static func blackHole(_ v: Bool) { sink = sink &+ (v ? 1 : 0) }

    static func run() {
        print("==== QTetris 热路径基准 (release 编译跑才有意义) ====\n")
        verifyCorrectness()
        benchCollisionAB()
        benchChannelPoll()
        benchEngineMoves()
        benchCollisionStorm()
        print(String(format: "\n(sink=%llu  防 DCE 校验值，忽略)", sink))
        print("==== 完成 ====")
    }

    // MARK: - 正确性自检（优化不能改变行为）

    private static func verifyCorrectness() {
        print("[✓] 正确性自检")
        var pass = true
        func check(_ cond: Bool, _ msg: String) {
            print("    \(cond ? "✅" : "❌") \(msg)")
            if !cond { pass = false }
        }

        // 1. 新旧碰撞检测在全部 方块×旋转×位置 上结果完全一致
        let grid = [[Int]](repeating: [Int](repeating: 0, count: 10), count: 20)
        var mismatch = 0
        for t in PieceType.allCases {
            for r in 0..<4 {
                for x in -3...11 {
                    for y in -2...21 {
                        let p = ActivePiece(type: t, rotation: r, x: x, y: y, system: .classic)
                        if collidesOld(p, grid: grid) != collidesNew(p, grid: grid) { mismatch += 1 }
                    }
                }
            }
        }
        check(mismatch == 0, "新旧碰撞检测全等（遍历全部形状×旋转×位置，不一致=\(mismatch)）")

        // 2. moveToWall 一次推到墙：贴墙后再推返回 false（无可移动）
        let e = TetrisEngine(); e.start()
        _ = e.moveToWall(dx: -1)
        let stuckLeft = (e.moveToWall(dx: -1) == false)
        check(stuckLeft, "moveToWall 贴左墙后再推返回 false（不越界）")

        // 3. moveToWall 往返：贴左墙后能贴右墙
        let movedRight = e.moveToWall(dx: 1)
        check(movedRight, "moveToWall 从左墙能滑到右墙")

        // 4. DAS=0：按下后第一帧 poll 即进入连发（charging 立刻满足）
        var ch = DASChannel()
        let cfgDAS0 = KeyRepeatConfig(enabled: true, dasMs: 0, arrMs: 30, softDropMs: 10)
        _ = ch.press(now: 1_000_000)
        let r1 = ch.poll(now: 1_000_000, dt: 0, config: cfgDAS0)   // dt=0 也应触发（now-pressedAt>=0）
        check(r1 == 1, "DAS=0：按下当帧 poll 即触发首次重复（得 \(r1)）")

        // 5. ARR=0：DAS 满足后返回 toWall 哨兵
        var ch2 = DASChannel()
        let cfgARR0 = KeyRepeatConfig(enabled: true, dasMs: 50, arrMs: 0, softDropMs: 10)
        _ = ch2.press(now: 0)
        let r2 = ch2.poll(now: 100_000, dt: 100_000, config: cfgARR0)  // 100ms > 50ms DAS
        check(r2 == DASChannel.toWall, "ARR=0：DAS 满足后返回 toWall 哨兵（得 \(r2)）")

        // 6. 禁用键盘加速：poll 始终 0
        var ch3 = DASChannel()
        let cfgOff = KeyRepeatConfig(enabled: false, dasMs: 50, arrMs: 10, softDropMs: 10)
        _ = ch3.press(now: 0)
        let r3 = ch3.poll(now: 999_999, dt: 999_999, config: cfgOff)
        check(r3 == 0, "enabled=false：poll 恒为 0（得 \(r3)）")

        // 7. ARR 累加器精确性：30ms ARR，一帧走 95ms 应连发 3 次（95/30=3 余 5）
        var ch4 = DASChannel()
        let cfgARR30 = KeyRepeatConfig(enabled: true, dasMs: 0, arrMs: 30, softDropMs: 10)
        _ = ch4.press(now: 0)
        _ = ch4.poll(now: 0, dt: 0, config: cfgARR30)        // 进 repeating
        let r4 = ch4.poll(now: 95_000, dt: 95_000, config: cfgARR30)
        check(r4 == 3, "ARR=30ms：单帧 95ms 连发 3 次（得 \(r4)）")

        print("    —— \(pass ? "全部通过" : "存在失败！") ——\n")
    }

    // MARK: - 0. 碰撞检测 新旧对比（同进程同状态 A/B，消除编译/机器噪声）

    /// 旧实现：`.cells` 每次 `.map{}` 堆分配 4 元素数组 + 字典哈希查表。
    @inline(never)
    private static func collidesOld(_ piece: ActivePiece, grid: [[Int]]) -> Bool {
        for c in piece.cells {
            if c.x < 0 || c.x >= 10 || c.y >= 20 { return true }
            if c.y >= 0 && grid[c.y][c.x] != 0 { return true }
        }
        return false
    }

    /// 新实现：`forEachCell` 在预编译扁平表上叠加位移，零分配、零哈希。
    @inline(never)
    private static func collidesNew(_ piece: ActivePiece, grid: [[Int]]) -> Bool {
        var hit = false
        piece.forEachCell { x, y in
            if x < 0 || x >= 10 || y >= 20 { hit = true; return false }
            if y >= 0 && grid[y][x] != 0 { hit = true; return false }
            return true
        }
        return hit
    }

    private static func benchCollisionAB() {
        print("[0] 碰撞检测 新旧 A/B（同进程同状态，唯一变量=分配策略）")
        let grid = [[Int]](repeating: [Int](repeating: 0, count: 10), count: 20)
        // 跑遍 7 种方块 × 4 旋转态，覆盖所有形状分支
        var pieces: [ActivePiece] = []
        for t in PieceType.allCases {
            for r in 0..<4 {
                pieces.append(ActivePiece(type: t, rotation: r, x: 3, y: 5, system: .classic))
            }
        }
        let n = pieces.count
        measure("collides 旧(.cells 分配)", iters: 5_000_000) {
            blackHole(collidesOld(pieces[sinkIdx() % n], grid: grid))
        }
        measure("collides 新(forEachCell)", iters: 5_000_000) {
            blackHole(collidesNew(pieces[sinkIdx() % n], grid: grid))
        }
    }

    /// 从 sink 派生一个伪随机索引，防止编译器把 pieces[常量] 提到循环外。
    @inline(__always) private static func sinkIdx() -> Int { Int(sink & 0x7fff_ffff) &+ 1 }

    /// 计时辅助：跑 `iters` 次闭包，返回每次耗时（纳秒）与总吞吐。
    @inline(never)
    private static func measure(_ name: String, iters: Int, _ body: () -> Void) {
        // 预热（让 JIT/分支预测/缓存进入稳态）
        for _ in 0..<min(iters / 10, 100_000) { body() }
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iters { body() }
        let t1 = DispatchTime.now().uptimeNanoseconds
        let totalNs = Double(t1 &- t0)
        let perOp = totalNs / Double(iters)
        let opsPerSec = 1_000_000_000.0 / perOp
        print(String(format: "  %-26@  %10.2f ns/op   %12.0f ops/s",
                     name as NSString, perOp, opsPerSec))
    }

    // MARK: - 1. DAS/ARR/软降 poll 吞吐（纯状态机，无引擎）

    private static func benchChannelPoll() {
        print("[1] 通道 poll（状态机，每帧每键调用一次的热点）")
        let cfgFast = KeyRepeatConfig(enabled: true, dasMs: 80, arrMs: 15, softDropMs: 10)
        let cfgZeroARR = KeyRepeatConfig(enabled: true, dasMs: 50, arrMs: 0, softDropMs: 10)

        var ch = DASChannel()
        _ = ch.press(now: 0)
        var t: UInt64 = 0
        let dt: UInt64 = 8_333   // 120Hz 帧间隔 µs
        measure("DASChannel.poll (ARR>0)", iters: 5_000_000) {
            t &+= dt
            blackHole(ch.poll(now: t, dt: dt, config: cfgFast))
        }

        var ch2 = DASChannel()
        _ = ch2.press(now: 0)
        var t2: UInt64 = 0
        measure("DASChannel.poll (ARR=0)", iters: 5_000_000) {
            t2 &+= dt
            blackHole(ch2.poll(now: t2, dt: dt, config: cfgZeroARR))
        }

        var sc = SoftDropChannel()
        _ = sc.press()
        measure("SoftDropChannel.poll", iters: 5_000_000) {
            blackHole(sc.poll(dt: dt, config: cfgFast))
        }
    }

    // MARK: - 2. 引擎移动吞吐（含碰撞检测的真实路径）

    private static func benchEngineMoves() {
        print("\n[2] 引擎移动（move→collides，零分配碰撞检测）")
        let e = TetrisEngine()
        e.start()
        measure("moveLeft/moveRight 往返", iters: 2_000_000) {
            blackHole(e.moveRight() || e.moveLeft())
        }

        let e2 = TetrisEngine()
        e2.start()
        measure("moveToWall 瞬间贴墙(ARR=0)", iters: 1_000_000) {
            // 左右横跳，模拟 ARR=0 连续贴墙
            blackHole(e2.moveToWall(dx: 1) || e2.moveToWall(dx: -1))
            blackHole(e2.moveToWall(dx: -1))
        }
    }

    // MARK: - 3. 碰撞检测风暴（最热的内层）

    private static func benchCollisionStorm() {
        print("\n[3] 碰撞检测风暴（softDrop 触发 collides，内层最热点）")
        let e = TetrisEngine()
        e.start()
        // softDrop 每次都过 collides；触底 spawn 新块继续。棋盘填满 game-over 后重开，
        // 保证全程跑的是真实碰撞内核，而非 isGameOver 的 guard 早退（否则数字虚高造假）。
        measure("softDrop (collides 内核)", iters: 5_000_000) {
            if e.isGameOver { e.start() }
            blackHole(e.softDrop())
        }
    }
}
