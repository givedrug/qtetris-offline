import Foundation

/// 攻击模式：决定垃圾行如何开洞。
enum AttackMode: String, Codable, CaseIterable {
    case randomSingle   // 随机单洞：每行 1 个随机洞（默认，保证可解）
    case randomMulti    // 随机多洞：每行 2~9 个随机洞（均匀分布，至少留 1 块垃圾）
    case alternating    // 交替间隔：洞间隔一格 + 相邻行错开一格（砖墙错位）

    var displayName: String {
        switch self {
        case .randomSingle: return "随机单洞"
        case .randomMulti:  return "随机多洞"
        case .alternating:  return "交替"
        }
    }
}

/// 攻击（垃圾行）配置。默认关闭，开启后模拟对战被攻击送垃圾行。
struct AttackConfig: Codable, Equatable {
    var enabled: Bool       // 总开关，关闭时引擎完全不处理攻击（零开销）
    var intervalSec: Double // 攻击速度：每隔多少秒来一波
    var linesPerWave: Int   // 每波顶起几行垃圾
    var mode: AttackMode    // 开洞模式

    static let intervalRange: ClosedRange<Double> = 1...30
    static let linesRange: ClosedRange<Int> = 1...4

    static let `default` = AttackConfig(
        enabled: false,
        intervalSec: 5,
        linesPerWave: 1,
        mode: .randomSingle
    )
}
