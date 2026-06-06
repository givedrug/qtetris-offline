import Foundation

/// 下落（重力）配置：决定方块自动下落的速度，以及是否随等级越来越快。
///
/// 两种模式：
/// - `.progressive` 渐进加速：复刻经典俄罗斯方块——每消 10 行升 1 级，
///   每升 1 级下落间隔缩短，直到封顶。这是默认行为。
/// - `.fixed` 固定速度：整局保持同一下落间隔，不随等级变化（练手/纯比手速用）。
///
/// 内部统一用「下落间隔秒数」表示，值越小落得越快。
struct GravityConfig: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case progressive   // 越来越快（随等级加速）
        case fixed         // 固定速度

        var displayName: String {
            switch self {
            case .progressive: return "越来越快"
            case .fixed:       return "固定速度"
            }
        }
    }

    /// 当前模式。
    var mode: Mode = .progressive
    /// 固定模式下的下落间隔（秒/格）。仅 `.fixed` 时生效。
    var fixedInterval: Double = 0.8

    static let `default` = GravityConfig()

    /// 固定速度滑块范围：0.02s（极快，约 50 格/秒，近乎秒落）～ 3.0s（极慢，约 0.33 格/秒）。
    static let fixedRange: ClosedRange<Double> = 0.02...3.0

    /// 渐进模式的封顶速度（最快下落间隔），与原公式 max(0.05, ...) 一致。
    static let progressiveFloor: Double = 0.05
    /// 渐进模式 1 级时的基准间隔。
    static let progressiveBase: Double = 0.8
    /// 渐进模式每级递减量。
    static let progressivePerLevel: Double = 0.07

    /// 固定速度预设档位（秒/格）。给用户几个一键选择，省得拖滑块。
    /// 覆盖整个滑块范围：悠闲(2.0s) → 慢速(1.0s) → 普通(0.6s) → 快速(0.3s) → 极速(0.1s) → 疯狂(0.03s)。
    enum FixedPreset: String, CaseIterable {
        case relaxed = "悠闲"
        case slow    = "慢速"
        case normal  = "普通"
        case fast    = "快速"
        case turbo   = "极速"
        case insane  = "疯狂"

        var interval: Double {
            switch self {
            case .relaxed: return 2.0
            case .slow:    return 1.0
            case .normal:  return 0.6
            case .fast:    return 0.3
            case .turbo:   return 0.1
            case .insane:  return 0.03
            }
        }
    }

    /// 根据当前等级计算本帧应使用的下落间隔。
    /// - Parameter level: 当前等级（从 1 开始）。仅渐进模式用得到。
    func interval(forLevel level: Int) -> Double {
        switch mode {
        case .progressive:
            return max(Self.progressiveFloor,
                       Self.progressiveBase - Double(level - 1) * Self.progressivePerLevel)
        case .fixed:
            return min(Self.fixedRange.upperBound,
                       max(Self.fixedRange.lowerBound, fixedInterval))
        }
    }
}
