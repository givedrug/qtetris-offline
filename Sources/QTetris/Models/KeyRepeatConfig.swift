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
}

/// 高精度微秒时钟，复刻原版 QueryPerformanceCounter。
enum MicroClock {
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }
}

/// 单个方向键的 DAS/ARR 状态机（每个可重复键一份）。
///
/// 优化要点（相对初版）：
/// 1. 状态机化：idle → pressed(等DAS) → repeating(按ARR连发)，逻辑清晰无歧义。
/// 2. ARR 用「累加器」而非「时间戳相减后置位」，避免帧率抖动导致的步频漂移
///    （原版 600 单位/周期的整数累加思想，这里用微秒累加器等价实现）。
/// 3. ARR=0 时返回「尽可能多」让调用方用棋盘边界截断 = 瞬间贴边（原版"超级快键盘"）。
/// 4. DAS=0 时按下即进入连发（无首次延迟）。
struct DASChannel {
    enum Phase { case idle, charging, repeating }
    private(set) var phase: Phase = .idle
    private var pressedAt: UInt64 = 0      // 按下时刻 µs
    private var accumulator: UInt64 = 0    // 进入 repeating 后的 ARR 累加器 µs

    var isDown: Bool { phase != .idle }

    /// 按下：立即移动一格，进入蓄力阶段。返回本帧应移动次数（始终 1）。
    mutating func press(now: UInt64) -> Int {
        pressedAt = now
        accumulator = 0
        phase = .charging
        return 1   // 首次按下立刻动一格
    }

    mutating func release() {
        phase = .idle
        accumulator = 0
    }

    /// 每帧轮询，返回本帧应重复移动的次数。
    /// dt = 距上一帧的微秒数（由调用方传入，保证与真实时间一致）。
    mutating func poll(now: UInt64, dt: UInt64, config: KeyRepeatConfig) -> Int {
        guard config.enabled, phase != .idle else { return 0 }
        let dasUs = UInt64(max(0, config.dasMs) * 1000)
        let arrUs = UInt64(max(0, config.arrMs) * 1000)

        switch phase {
        case .idle:
            return 0
        case .charging:
            // 等待 DAS：到点后切到 repeating，并立即触发一次重复
            if now &- pressedAt >= dasUs {
                phase = .repeating
                accumulator = 0
                // ARR=0：本帧直接贴边
                return arrUs == 0 ? Int.max : 1
            }
            return 0
        case .repeating:
            if arrUs == 0 { return Int.max }   // 瞬间到底
            // 累加器法：把本帧经过的时间加进去，能整除几次 ARR 就发几次
            accumulator &+= dt
            if accumulator >= arrUs {
                let times = Int(accumulator / arrUs)
                accumulator -= UInt64(times) * arrUs
                return times
            }
            return 0
        }
    }
}

/// 软降通道（按住 ↓ 时按 softDropMs 间隔连续下落）。
struct SoftDropChannel {
    private(set) var isDown = false
    private var accumulator: UInt64 = 0

    mutating func press() -> Bool { isDown = true; accumulator = 0; return true }
    mutating func release() { isDown = false; accumulator = 0 }

    /// 返回本帧应软降的次数
    mutating func poll(dt: UInt64, config: KeyRepeatConfig) -> Int {
        guard isDown else { return 0 }
        let stepUs = UInt64(max(1, config.softDropMs) * 1000)
        accumulator &+= dt
        if accumulator >= stepUs {
            let times = Int(accumulator / stepUs)
            accumulator -= UInt64(times) * stepUs
            return times
        }
        return 0
    }
}
