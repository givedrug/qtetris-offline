import Foundation

/// 7 种方块类型，编号对应脱壳素材 block_1…block_7 的颜色：
/// 1=紫(T) 2=黄绿(L) 3=青(I) 4=蓝(J) 5=绿(S) 6=红(Z) 7=黄(O)
/// 颜色取自原版 16×16 贴图中心像素（逆向确认）。
enum PieceType: Int, CaseIterable {
    case T = 1, L, I, J, S, Z, O

    /// 对应原版方块贴图资源名 block_<n>.png
    var spriteName: String { "block_\(rawValue)" }

    /// 原版贴图中心色（RGBA），作为 Canvas 兜底填充色
    var color: (r: Double, g: Double, b: Double) {
        switch self {
        case .T: return (189/255, 82/255, 214/255)  // 紫
        case .L: return (156/255, 189/255, 74/255)  // 黄绿
        case .I: return (16/255, 189/255, 222/255)   // 青
        case .J: return (74/255, 123/255, 239/255)   // 蓝
        case .S: return (66/255, 181/255, 66/255)    // 绿
        case .Z: return (214/255, 74/255, 74/255)    // 红
        case .O: return (239/255, 206/255, 82/255)   // 黄
        }
    }
}

/// 旋转系统：
/// - classic：复刻 QQ 原版手感（简单踢墙，S/Z 两态）
/// - srs：现代 Guideline 超级旋转系统（标准踢墙表，支持 T-Spin）
enum RotationSystem { case classic, srs }

/// 方块上的单个格子相对坐标（相对方块旋转中心）。
struct Cell: Hashable {
    var x: Int
    var y: Int
}

/// 方块形状表：每种类型给出 4 个旋转态（顺时针 0/90/180/270）。
struct Tetromino {

    // MARK: - 经典形状表（QQ 原版手感）

    /// shapes[type]![rotation] -> 4 个格子坐标（经典）
    static let shapes: [PieceType: [[Cell]]] = {
        var m: [PieceType: [[Cell]]] = [:]
        m[.I] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:3,y:1)],
            [Cell(x:2,y:0),Cell(x:2,y:1),Cell(x:2,y:2),Cell(x:2,y:3)],
            [Cell(x:0,y:2),Cell(x:1,y:2),Cell(x:2,y:2),Cell(x:3,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:1,y:3)],
        ]
        let o = [Cell(x:1,y:0),Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:2,y:1)]
        m[.O] = [o,o,o,o]
        m[.T] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:0)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:1)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:0,y:1)],
        ]
        m[.L] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:0)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:2)],
            [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2)],
        ]
        m[.J] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:0)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:0)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:2)],
            [Cell(x:0,y:2),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2)],
        ]
        m[.S] = [
            [Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:2),Cell(x:1,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:2)],
            [Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:2),Cell(x:1,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:2)],
        ]
        m[.Z] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:2)],
            [Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:2)],
            [Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
        ]
        return m
    }()

    // MARK: - SRS 形状表（现代 Guideline）
    //
    // JLSTZ 用 3×3 包围盒，I 用 4×4 包围盒，O 用 2×2（不旋转）。
    // 坐标系 y 向下（与引擎一致：y 越大越靠下）。状态 0=spawn，1=R(CW)，2=180，3=L(CCW)。

    static let srsShapes: [PieceType: [[Cell]]] = {
        var m: [PieceType: [[Cell]]] = [:]
        m[.T] = [
            [Cell(x:1,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
            [Cell(x:1,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:1,y:2)],
        ]
        m[.J] = [
            [Cell(x:0,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1)],
            [Cell(x:1,y:0),Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:1,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:0,y:2),Cell(x:1,y:2)],
        ]
        m[.L] = [
            [Cell(x:2,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:2)],
            [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2)],
        ]
        m[.S] = [
            [Cell(x:1,y:0),Cell(x:2,y:0),Cell(x:0,y:1),Cell(x:1,y:1)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:2,y:2)],
            [Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:0,y:2),Cell(x:1,y:2)],
            [Cell(x:0,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:1,y:2)],
        ]
        m[.Z] = [
            [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:2,y:1)],
            [Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:1,y:2)],
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:2,y:2)],
            [Cell(x:1,y:0),Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:0,y:2)],
        ]
        m[.I] = [
            [Cell(x:0,y:1),Cell(x:1,y:1),Cell(x:2,y:1),Cell(x:3,y:1)],
            [Cell(x:2,y:0),Cell(x:2,y:1),Cell(x:2,y:2),Cell(x:2,y:3)],
            [Cell(x:0,y:2),Cell(x:1,y:2),Cell(x:2,y:2),Cell(x:3,y:2)],
            [Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:1,y:2),Cell(x:1,y:3)],
        ]
        let o = [Cell(x:1,y:0),Cell(x:2,y:0),Cell(x:1,y:1),Cell(x:2,y:1)]
        m[.O] = [o,o,o,o]
        return m
    }()

    // MARK: - 踢墙表

    /// 经典简单踢墙（旋转受阻时尝试的位移），经典版用左右各 1~2 格
    static let kicks: [Cell] = [
        Cell(x:0,y:0), Cell(x:-1,y:0), Cell(x:1,y:0),
        Cell(x:-2,y:0), Cell(x:2,y:0), Cell(x:0,y:-1),
    ]

    /// SRS 踢墙表（JLSTZ）。键 = from*10+to，值 = 5 个测试偏移（y 向下）。
    /// 数据来自标准 SRS 表，已从 y-up 转为本引擎的 y-down（y 取反）。
    static let srsKickJLSTZ: [Int: [Cell]] = [
        01: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:-1,y:-1),Cell(x:0,y:2),Cell(x:-1,y:2)],  // 0->R
        10: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:0,y:-2),Cell(x:1,y:-2)],    // R->0
        12: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:1),Cell(x:0,y:-2),Cell(x:1,y:-2)],    // R->2
        21: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:-1,y:-1),Cell(x:0,y:2),Cell(x:-1,y:2)],  // 2->R
        23: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:-1),Cell(x:0,y:2),Cell(x:1,y:2)],     // 2->L
        32: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:-1,y:1),Cell(x:0,y:-2),Cell(x:-1,y:-2)], // L->2
        30: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:-1,y:1),Cell(x:0,y:-2),Cell(x:-1,y:-2)], // L->0
        03: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:1,y:-1),Cell(x:0,y:2),Cell(x:1,y:2)],     // 0->L
    ]

    /// SRS 踢墙表（I 块）。键 = from*10+to，值 = 5 个测试偏移（y 向下）。
    static let srsKickI: [Int: [Cell]] = [
        01: [Cell(x:0,y:0),Cell(x:-2,y:0),Cell(x:1,y:0),Cell(x:-2,y:1),Cell(x:1,y:-2)],   // 0->R
        10: [Cell(x:0,y:0),Cell(x:2,y:0),Cell(x:-1,y:0),Cell(x:2,y:-1),Cell(x:-1,y:2)],   // R->0
        12: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:2,y:0),Cell(x:-1,y:-2),Cell(x:2,y:1)],   // R->2
        21: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:-2,y:0),Cell(x:1,y:2),Cell(x:-2,y:-1)],   // 2->R
        23: [Cell(x:0,y:0),Cell(x:2,y:0),Cell(x:-1,y:0),Cell(x:2,y:-1),Cell(x:-1,y:2)],   // 2->L
        32: [Cell(x:0,y:0),Cell(x:-2,y:0),Cell(x:1,y:0),Cell(x:-2,y:1),Cell(x:1,y:-2)],   // L->2
        30: [Cell(x:0,y:0),Cell(x:1,y:0),Cell(x:-2,y:0),Cell(x:1,y:2),Cell(x:-2,y:-1)],   // L->0
        03: [Cell(x:0,y:0),Cell(x:-1,y:0),Cell(x:2,y:0),Cell(x:-1,y:-2),Cell(x:2,y:1)],   // 0->L
    ]

    /// 取某旋转系统下的形状表
    static func shapes(for system: RotationSystem) -> [PieceType: [[Cell]]] {
        system == .srs ? srsShapes : shapes
    }

    /// 取 SRS 踢墙序列；O 块无踢墙（仅原地测试）。
    static func srsKicks(type: PieceType, from: Int, to: Int) -> [Cell] {
        if type == .O { return [Cell(x:0,y:0)] }
        let key = from * 10 + to
        if type == .I { return srsKickI[key] ?? [Cell(x:0,y:0)] }
        return srsKickJLSTZ[key] ?? [Cell(x:0,y:0)]
    }
}

/// 场上活动方块的状态
struct ActivePiece {
    var type: PieceType
    var rotation: Int   // 0..3
    var x: Int          // 包围盒左上在棋盘列
    var y: Int          // 包围盒左上在棋盘行
    var system: RotationSystem = .classic   // 决定用哪套形状表

    var cells: [Cell] {
        let table = Tetromino.shapes(for: system)
        let shape = table[type]![((rotation % 4) + 4) % 4]
        return shape.map { Cell(x: $0.x + x, y: $0.y + y) }
    }
}
