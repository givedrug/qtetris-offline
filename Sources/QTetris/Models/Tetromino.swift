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

    // MARK: - 零分配热路径形状访问（碰撞检测专用）
    //
    // 碰撞检测每帧调用多次（ARR=0 贴墙时单帧可达 10+ 次）。原 `ActivePiece.cells`
    // 每次都 `.map{}` 堆分配一个 4 元素数组 + 字典哈希查表，是热路径上唯一的真分配点。
    // 这里把两套形状表「预编译」成按 rawValue 直接索引的扁平数组 [type][rotation] -> [Cell]，
    // 返回的是存储数组的引用（COW，不复制、不分配），调用方自行叠加位移。

    /// 经典形状扁平表：index = PieceType.rawValue（1...7），[0] 占位不用。
    private static let classicCells: [[[Cell]]] = buildFlat(shapes)
    /// SRS 形状扁平表：同上。
    private static let srsCells: [[[Cell]]] = buildFlat(srsShapes)

    private static func buildFlat(_ dict: [PieceType: [[Cell]]]) -> [[[Cell]]] {
        var arr = [[[Cell]]](repeating: [], count: 8)   // rawValue 1...7
        for (type, rots) in dict { arr[type.rawValue] = rots }
        return arr
    }

    /// 取某方块某旋转态的「基准相对坐标」（不含 x/y 位移）。
    /// O(1) 数组索引，返回存储数组引用，**无堆分配、无字典哈希**。
    @inline(__always)
    static func baseCells(_ type: PieceType, rotation: Int, system: RotationSystem) -> [Cell] {
        let r = ((rotation % 4) + 4) % 4
        return (system == .srs ? srsCells : classicCells)[type.rawValue][r]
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

    /// 零分配的格子遍历（热路径专用：碰撞检测、锁定）。
    /// 直接在预编译扁平表上叠加 x/y 位移逐个回调，**不分配中间数组、不做字典哈希**。
    /// 返回 false 可提前终止（碰撞检测命中即停）。
    @inline(__always)
    func forEachCell(_ body: (Int, Int) -> Bool) {
        let base = Tetromino.baseCells(type, rotation: rotation, system: system)
        for c in base {
            if !body(c.x + x, c.y + y) { return }
        }
    }
}
