import Foundation

/// DAS/ARR 键盘重复配置。
///
/// 逆向自原版 `Q块单机3.0.5.exe`：
/// - 原版注册表键 `KeyAcceleratorDelay`(结构体 +0x44) = DAS（首次重复前延迟）
/// - 原版注册表键 `KeyAcceleratorSpeed`(结构体 +0x40) = ARR（自动重复速率）
/// - 原版用 QueryPerformanceCounter 取微秒时间戳，逐键判定。
/// - 原版首次重复阈值公式（反汇编 0x401310 区）：
///       阈值_µs = 基数 / KeyAcceleratorDelay / ARR表值
///   普通方向键基数 = 0x6b6c0 = 440000 µs，软降/特殊键基数 = 0xf4240 = 1000000 µs。
///
/// 对用户呈现直观的「毫秒」滑块，但内部判定完全照搬原版的微秒时间戳比较逻辑：
///   - 按住某方向键，先等 `dasMs` 毫秒（首次重复延迟 / DAS）
///   - 之后每隔 `arrMs` 毫秒重复一次（arrMs=0 = 一帧推到底，即 0 ARR）
struct KeyRepeatConfig: Codable, Equatable {
    /// 是否启用键盘加速（原版 KeybdAccelerator 开关，结构体 +0x00）
    var enabled: Bool = true
    /// DAS：首次重复前的延迟（毫秒）。
    var dasMs: Double = 110
    /// ARR：自动重复间隔（毫秒）。0 = 一帧到底（极速）。
    var arrMs: Double = 30
    /// 软降速率（毫秒/格）
    var softDropMs: Double = 35

    static let `default` = KeyRepeatConfig()

    // 滑块边界（照原版手感曲线）
    static let dasRange: ClosedRange<Double> = 0...500
    static let arrRange: ClosedRange<Double> = 0...200
    static let softDropRange: ClosedRange<Double> = 5...500

    /// 预设手感档位（DAS/ARR/软降）。
    /// 数值参考火拼俄罗斯吧《关于加速器的最标准答案》中的高手数据反推：
    /// 普通键盘 DAS≈250ms、ARR≈33ms(1800次/分)；高手 DAS 50–80ms、ARR 趋近 0。
    enum Preset: String, CaseIterable {
        case beginner = "新手"
        case advanced = "进阶"
        case master   = "大师"

        var config: KeyRepeatConfig {
            switch self {
            case .beginner: return KeyRepeatConfig(enabled: true, dasMs: 110, arrMs: 33, softDropMs: 35)
            case .advanced: return KeyRepeatConfig(enabled: true, dasMs: 80,  arrMs: 15, softDropMs: 20)
            case .master:   return KeyRepeatConfig(enabled: true, dasMs: 50,  arrMs: 0,  softDropMs: 10)
            }
        }
    }

    /// 仅比较三项手感数值（忽略 enabled），用于判断当前配置命中了哪个预设。
    func sameValues(as other: KeyRepeatConfig) -> Bool {
        dasMs == other.dasMs && arrMs == other.arrMs && softDropMs == other.softDropMs
    }

    // MARK: - 热路径预计算（微秒整数阈值）
    //
    // poll() 每帧每通道都要把 ms(Double) 换算成 µs(UInt64)。换算本身极廉价，但放在
    // 热路径里逐通道重算属于「可消除的重复工作」。这里一次性算好整数阈值，poll() 直接读。
    // KeyRepeatConfig 是值类型且仅在用户拖滑块时变更，计算属性零额外存储、始终与源同步。

    /// DAS 阈值（µs）。dasMs<=0 → 0（按下即连发）。
    @inline(__always) var dasUs: UInt64 { dasMs > 0 ? UInt64(dasMs * 1000) : 0 }
    /// ARR 间隔（µs）。arrMs<=0 → 0（一帧贴边）。
    @inline(__always) var arrUs: UInt64 { arrMs > 0 ? UInt64(arrMs * 1000) : 0 }
    /// 软降间隔（µs）。最小钳到 1ms，避免除零 / 单帧无限步。
    @inline(__always) var softDropUs: UInt64 { UInt64(max(1, softDropMs) * 1000) }
}

/// 高精度微秒时钟，复刻原版 QueryPerformanceCounter。
enum MicroClock {
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }
}

/// 单个方向键的 DAS/ARR 状态机（每个可重复键一份）。
///
/// 设计要点（企业级，值类型、零堆分配、零共享状态）：
/// 1. 状态机化：idle → charging(等DAS) → repeating(按ARR连发)，逻辑单一无歧义。
/// 2. ARR 用「微秒累加器」而非「时间戳相减后置位」，避免帧率抖动导致的步频漂移
///    （原版 600 单位/周期的整数累加思想，这里用微秒累加器等价实现）。
/// 3. ARR=0 时返回哨兵 `.toWall` 让调用方按棋盘边界一次定位 = 瞬间贴边（原版"超级快键盘"）。
/// 4. DAS=0 时按下即进入连发（无首次延迟）。
/// 5. 阈值（µs）由 config 预计算，poll() 不再做 Double→UInt64 换算。
struct DASChannel {
    /// 单帧移动结果哨兵：`Int.max` 表示「一路推到墙」。
    static let toWall = Int.max

    enum Phase: UInt8 { case idle, charging, repeating }
    private(set) var phase: Phase = .idle
    private var pressedAt: UInt64 = 0      // 按下时刻 µs
    private var accumulator: UInt64 = 0    // 进入 repeating 后的 ARR 累加器 µs

    @inline(__always) var isDown: Bool { phase != .idle }

    /// 按下：立即移动一格，进入蓄力阶段。返回本帧应移动次数（始终 1）。
    @inline(__always)
    mutating func press(now: UInt64) -> Int {
        pressedAt = now
        accumulator = 0
        phase = .charging
        return 1   // 首次按下立刻动一格
    }

    @inline(__always)
    mutating func release() {
        phase = .idle
        accumulator = 0
    }

    /// 每帧轮询，返回本帧应重复移动的次数（`DASChannel.toWall` = 一路到墙）。
    /// - now: 当前微秒时刻；dt: 距上一帧的微秒数（由调用方实测传入，与真实时间一致）。
    @inline(__always)
    mutating func poll(now: UInt64, dt: UInt64, config: KeyRepeatConfig) -> Int {
        // 热路径快速退出：未启用或未按下，零计算返回。
        guard config.enabled else { return 0 }

        switch phase {
        case .idle:
            return 0

        case .charging:
            // 等待 DAS：到点切到 repeating，并立即触发首次重复。
            if now &- pressedAt >= config.dasUs {
                phase = .repeating
                // 把"超过 DAS 的那部分时间"结转进 ARR 累加器，避免丢弃最多约一帧的余量，
                // 让极小 ARR 下的首次重复间隔更精确。ARR=0 时走 toWall 分支，余量无意义。
                accumulator = (now &- pressedAt) &- config.dasUs
                return config.arrUs == 0 ? Self.toWall : 1
            }
            return 0

        case .repeating:
            let arrUs = config.arrUs
            if arrUs == 0 { return Self.toWall }   // 瞬间到底
            // 累加器法：本帧经过的时间累加，能整除几次 ARR 就发几次，余数保留到下帧。
            accumulator &+= dt
            if accumulator >= arrUs {
                let times = Int(accumulator / arrUs)
                accumulator -= UInt64(times) &* arrUs
                return times
            }
            return 0
        }
    }
}

/// 软降通道（按住 ↓ 时按 softDropMs 间隔连续下落）。值类型，零堆分配。
struct SoftDropChannel {
    private(set) var isDown = false
    private var accumulator: UInt64 = 0

    @inline(__always)
    mutating func press() -> Bool { isDown = true; accumulator = 0; return true }
    @inline(__always)
    mutating func release() { isDown = false; accumulator = 0 }

    /// 返回本帧应软降的次数（累加器法，余数保留，抗帧率抖动）。
    @inline(__always)
    mutating func poll(dt: UInt64, config: KeyRepeatConfig) -> Int {
        guard isDown else { return 0 }
        let stepUs = config.softDropUs
        accumulator &+= dt
        if accumulator >= stepUs {
            let times = Int(accumulator / stepUs)
            accumulator -= UInt64(times) &* stepUs
            return times
        }
        return 0
    }
}
