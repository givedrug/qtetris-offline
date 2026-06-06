import SwiftUI
import AppKit
import CoreImage

/// 从 SwiftPM 资源 bundle (Bundle.module) 加载图片。
/// 带静态缓存：同名图片只在首次访问时做磁盘 IO + PNG 解码，之后复用同一 NSImage 实例，
/// 避免像 board_bg（800×600）这种大图被 body 每帧（~60fps）反复解码。
enum Res {
    static var cache: [String: NSImage] = [:]
    static func image(_ name: String) -> Image {
        if let ns = nsImage(name) { return Image(nsImage: ns) }
        return Image(systemName: "questionmark.square")
    }
    static func nsImage(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        if let url = Bundle.module.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            cache[name] = img
            return img
        }
        return nil
    }
}

/// 方块贴图缓存：直接用脱壳的 block_1…block_7.png（自带立体浮雕，不再代码画 bevel）。
enum BlockSprites {
    static let images: [Int: Image] = {
        var m: [Int: Image] = [:]
        for i in 1...7 {
            if let ns = Res.nsImage("block_\(i)") { m[i] = Image(nsImage: ns) }
        }
        // 攻击垃圾块（key=8）：脱壳的 6018 灰噪点块
        if let ns = Res.nsImage("block_garbage") {
            m[TetrisEngine.garbageValue] = Image(nsImage: ns)
        }
        return m
    }()
    /// 置灰版（NEXT 第二候选用），把贴图去饱和+压暗
    static let grayImages: [Int: Image] = {
        var m: [Int: Image] = [:]
        for i in 1...7 {
            guard let ns = Res.nsImage("block_\(i)") else { continue }
            m[i] = Image(nsImage: desaturate(ns))
        }
        return m
    }()
    /// 纯黑白版（Hold 暂存用）：保留方块原本的明暗/高光样子，只把彩色抽成灰阶
    static let monoImages: [Int: Image] = {
        var m: [Int: Image] = [:]
        for i in 1...7 {
            guard let ns = Res.nsImage("block_\(i)") else { continue }
            m[i] = Image(nsImage: monochrome(ns))
        }
        return m
    }()
    private static func desaturate(_ src: NSImage) -> NSImage {
        let size = src.size
        let out = NSImage(size: size)
        out.lockFocus()
        src.draw(in: NSRect(origin: .zero, size: size))
        // 盖一层半透明灰，降低饱和与亮度
        NSColor(white: 0.45, alpha: 0.62).set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        out.unlockFocus()
        return out
    }
    /// 用 CoreImage 把贴图转成灰阶（饱和度=0），保留原本明暗层次，仅去掉颜色
    private static func monochrome(_ src: NSImage) -> NSImage {
        guard let tiff = src.tiffRepresentation,
              let ciInput = CIImage(data: tiff),
              let filter = CIFilter(name: "CIColorControls") else { return src }
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(0.0, forKey: kCIInputSaturationKey)   // 饱和度归零 → 黑白
        guard let outCI = filter.outputImage else { return src }
        let rep = NSCIImageRep(ciImage: outCI)
        let out = NSImage(size: src.size)
        out.addRepresentation(rep)
        return out
    }
}

/// 集中调色板 + 画布尺寸常量。
/// 纯重构：所有数值与原先散落在各处的魔法数 **完全一致**，仅集中到一处便于维护，
/// 不改变任何颜色 / 渐变 / 视觉效果。
enum Palette {
    // 画布尺寸（Figma 800×600）
    static let canvasW: CGFloat = 800
    static let canvasH: CGFloat = 600

    // 棋盘外围渐变边框灰色 (128,128,128)
    static let borderGray = Color(red: 128.0/255, green: 128.0/255, blue: 128.0/255)
    // 棋盘空格底色 #353535（与背景图凹槽同色）
    static let boardBase = Color(red: 53/255, green: 53/255, blue: 53/255)

    // 控制按钮背景板：青蓝金属渐变 + 描边
    static let panelGradient = LinearGradient(
        colors: [Color(red: 0.13, green: 0.30, blue: 0.34),
                 Color(red: 0.07, green: 0.18, blue: 0.21)],
        startPoint: .top, endPoint: .bottom)
    static let panelStroke = Color(red: 0.35, green: 0.62, blue: 0.65)

    // 单个金属按钮：青蓝金属渐变 + 描边（与背景板同属青蓝金属系，但明度更高）
    static let buttonGradient = LinearGradient(
        colors: [Color(red: 0.30, green: 0.52, blue: 0.56),
                 Color(red: 0.14, green: 0.30, blue: 0.34)],
        startPoint: .top, endPoint: .bottom)
    static let buttonStroke = Color(red: 0.50, green: 0.80, blue: 0.83)

    // 按钮文字：游戏进行中调暗黄绿 / 否则亮黄绿
    static let btnTextDim = Color(red: 0.42, green: 0.55, blue: 0.12)
    static let btnTextBright = Color(red: 0.78, green: 1.0, blue: 0.20)

    // 攻击信息条文字
    static let attackLeft = Color(red: 0.85, green: 1.0, blue: 0.45)
    static let attackRight = Color(red: 1.0, green: 0.78, blue: 0.35)

    // 统计面板浅蓝底 + 红标签 + 深蓝值
    static let statBg = Color(red: 220/255, green: 254/255, blue: 254/255)
    static let statLabel = Color(red: 0.80, green: 0.18, blue: 0.18)
    static let statValue = Color(red: 0.05, green: 0.12, blue: 0.25)

    // 三条速度曲线配色（蓝60s / 橙10s / 红3s）
    static let c60 = Color(red: 0.20, green: 0.45, blue: 0.85)
    static let c10 = Color(red: 0.95, green: 0.55, blue: 0.10)
    static let c3  = Color(red: 0.85, green: 0.20, blue: 0.30)
}

/// 方块默认朝向(旋转态 0)的形状 + 包围盒，安全解包（找不到返回 nil）。
/// 供 NEXT / Hold 预览复用，消除两处重复的强解包 `shapes[type]![0]` + 包围盒计算。
struct ShapeBounds {
    let shape: [Cell]
    let minX: Int, maxX: Int, minY: Int, maxY: Int
    var wCells: Int { maxX - minX + 1 }
    var hCells: Int { maxY - minY + 1 }
}
func shapeBounds(_ type: PieceType) -> ShapeBounds? {
    guard let shape = Tetromino.shapes[type]?.first, !shape.isEmpty else { return nil }
    let xs = shape.map(\.x), ys = shape.map(\.y)
    return ShapeBounds(shape: shape,
                       minX: xs.min() ?? 0, maxX: xs.max() ?? 0,
                       minY: ys.min() ?? 0, maxY: ys.max() ?? 0)
}

/// 棋盘外围 3px 渐变边框（H2）：完全静态、不依赖任何 state，
/// 抽成独立子视图 + `.drawingGroup()` 让 GPU 缓存为位图，避免随主 body 每帧重跑 48 层 stroke。
/// 视觉与原 Canvas 实现逐像素一致（灰色128 外透明→内实色、3px、同心圆角无接缝）。
struct BoardBorderView: View {
    let boardRect: CGRect
    var body: some View {
        Canvas { ctx, size in
            let W = size.width, H = size.height
            let t: CGFloat = 3                       // 边厚
            let rInner: CGFloat = 2                  // 棋盘侧(内)圆角
            let rOuter = rInner + t                  // 外缘圆角
            let baseOpacity: Double = 0.70

            // 从外缘(透明)向内缘(实色)叠加细描边，步距远小于 1px 保证平滑
            let n = 48
            for k in 0..<n {
                let frac = Double(k) / Double(n - 1)   // 0=外缘, 1=内缘(贴棋盘)
                let inset = CGFloat(frac) * t          // 距外缘的内缩量 0..t
                let opacity = frac * baseOpacity       // 外透明 → 内实色
                let rect = CGRect(x: inset, y: inset,
                                  width: W - 2*inset, height: H - 2*inset)
                let corner = max(0, rOuter - inset)    // 同步收圆角
                ctx.stroke(
                    Path(roundedRect: rect, cornerRadius: corner, style: .continuous),
                    with: .color(Palette.borderGray.opacity(opacity)),
                    lineWidth: t / CGFloat(n - 1) * 2  // 略宽于步距，互相叠盖防缝隙
                )
            }
        }
        .frame(width: boardRect.width + 6, height: boardRect.height + 6)
        .offset(x: boardRect.minX - 3, y: boardRect.minY - 3)
        .drawingGroup()           // GPU 缓存静态位图
        .allowsHitTesting(false)
    }
}

/// 主游戏视图：800×600 背景图叠加棋盘渲染 + 键盘监听 + DAS/ARR + 设置面板。
struct GameView: View {
    @StateObject private var vm = GameViewModel()
    @State private var showSettings = false
    // 速度曲线浮动面板控制器（非激活 NSPanel，不抢键盘焦点）
    @State private var chartPanel: ChartPanelController?

    // 中央主棋盘黑区（Figma 校准）
    // 184×368 → 格子 18.4×18.4 正方形；位置贴合凹槽，不冒出上沿。
    private let boardRect = CGRect(x: 394, y: 111, width: 184, height: 368)
    // NEXT 预览框（Figma 校准 x291 y138 86×147）；虚线分隔在 y≈211。
    private let nextRect = CGRect(x: 291, y: 138, width: 86, height: 147)
    private let nextDividerY: CGFloat = 211 - 138   // 相对 nextRect 顶部的分隔线
    // 右侧信息面板浅蓝区（Figma 校准）
    private let statRect = CGRect(x: 612, y: 122, width: 170, height: 324)
    // 标题框（Figma 校准 x604 y39 186×66，写"火拼俄罗斯"）
    private let titleRect = CGRect(x: 604, y: 39, width: 186, height: 66)
    // 棋盘正上方的绿色光泽框（像素探测：x390 y49 192×56）——放消行成就文字
    private let greenBoxRect = CGRect(x: 390, y: 49, width: 192, height: 56)
    // 暂存(Hold)框：放在 NEXT 框(x291 y138)正上方的 MAP 框区域内，只画方块、无边框无文字
    private let holdRect = CGRect(x: 291, y: 48, width: 86, height: 84)
    // 道具栏深色槽（Figma 校准）：放「下一波倒计时 · 累计攻击行数」
    private let itemBarRect = CGRect(x: 391, y: 495, width: 188, height: 21)
    // 道具说明深色槽（Figma 校准）：放「攻击速度 · 攻击模式」
    private let itemDescRect = CGRect(x: 391, y: 531, width: 188, height: 21)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Res.image("board_bg")
                .resizable()
                .interpolation(.high)
                .frame(width: 800, height: 600)

            // 标题已烤入 board_bg.png（取自 1.gif，含火苗+方块装饰），不再代码绘制

            BoardCanvas(engine: vm.engine, rect: boardRect, showGhost: vm.ghostEnabled)
                .frame(width: boardRect.width, height: boardRect.height)
                .offset(x: boardRect.minX, y: boardRect.minY)

            // 棋盘外围 3px 渐变边框：从内侧(贴棋盘)偏灰白 → 外侧透明，四角圆角无接缝。
            // 做法：同心圆角矩形描边叠加(距离场)，直边法向淡出、四角圆弧径向淡出，
            // 避免“四条边各自单向渐变”在角落拼接出现的接缝/暗块。
            Canvas { ctx, size in
                let W = size.width, H = size.height
                let t: CGFloat = 3                       // 边厚
                let rInner: CGFloat = 2                  // 棋盘侧(内)圆角
                let rOuter = rInner + t                  // 外缘圆角
                let baseOpacity: Double = 0.70
                let r = 128.0/255, g = 128.0/255, b = 128.0/255  // 灰色

                // 从外缘(透明)向内缘(实色)叠加细描边，步距远小于 1px 保证平滑
                let n = 48
                for k in 0..<n {
                    let frac = Double(k) / Double(n - 1)   // 0=外缘, 1=内缘(贴棋盘)
                    let inset = CGFloat(frac) * t          // 距外缘的内缩量 0..t
                    let opacity = frac * baseOpacity       // 外透明 → 内实色
                    let rect = CGRect(x: inset, y: inset,
                                      width: W - 2*inset, height: H - 2*inset)
                    let corner = max(0, rOuter - inset)    // 同步收圆角
                    ctx.stroke(
                        Path(roundedRect: rect, cornerRadius: corner, style: .continuous),
                        with: .color(Color(red: r, green: g, blue: b).opacity(opacity)),
                        lineWidth: t / CGFloat(n - 1) * 2  // 略宽于步距，互相叠盖防缝隙
                    )
                }
            }
            .frame(width: boardRect.width + 6, height: boardRect.height + 6)
            .offset(x: boardRect.minX - 3, y: boardRect.minY - 3)
            .allowsHitTesting(false)

            // 现代模式成就提示（T-Spin / Tetris / B2B / Combo）——显示在棋盘上方的绿色框里，仅文字居中小字号
            ClearLabelFlash(snapshot: vm.engine.snapshot, frame: greenBoxRect)

            // 暂存(Hold)框：开启时显示在 NEXT 框下方
            if vm.holdEnabled {
                HoldCanvas(holdType: vm.engine.snapshot.holdType,
                           used: vm.engine.snapshot.holdUsed)
                    .frame(width: holdRect.width, height: holdRect.height)
                    .offset(x: holdRect.minX, y: holdRect.minY)
            }

            NextCanvas(queue: vm.engine.snapshot.nextQueue, dividerY: nextDividerY)
                .frame(width: nextRect.width, height: nextRect.height)
                .offset(x: nextRect.minX, y: nextRect.minY)

            // 道具栏 / 道具说明：攻击信息条（攻击开启时显示）
            attackInfoBars

            // 统计面板（盖掉背景红标签，自绘统计 + 曲线，曲线可点击打开浮动大图）
            StatsPanel(vm: vm, onChartTap: { chartPanel?.toggle() })
                .frame(width: statRect.width, height: statRect.height)
                .offset(x: statRect.minX, y: statRect.minY)

            // 4 个按钮，精确对齐背景按钮槽位
            controlButtons

            if vm.engine.isGameOver {
                let remain = vm.restartCooldownRemaining
                overlayText("游 戏 结 束",
                            sub: remain > 0 ? "\(remain) 秒后可重新开始…"
                                            : "按 ↑↓←→ 或 空格 重新开始")
            } else if vm.engine.isPaused {
                overlayText("暂 停", sub: "按 P 或 暂停 继续")
            } else if !vm.engine.snapshot.hasStarted {
                // 开局画面不压暗，直接露出 board_bg.png 的深灰背景（文字带描影保证可读）
                overlayText("火 拼 俄 罗 斯", sub: "按 ↑↓←→ 或 空格 开始游戏", dim: 0.0)
            }
        }
        .frame(width: 800, height: 600)
        .background(KeyCaptureView(vm: vm))
        .sheet(isPresented: $showSettings) {
            SettingsView(config: $vm.keyConfig, soundOn: $vm.soundOn,
                         bgmOn: $vm.bgmOn, bgmTrack: $vm.bgmTrack,
                         customPreset: $vm.customPreset,
                         guidelineMode: $vm.guidelineMode,
                         ghostEnabled: $vm.ghostEnabled,
                         holdEnabled: $vm.holdEnabled,
                         keyBindings: $vm.keyBindings,
                         attackConfig: $vm.attackConfig,
                         gravityConfig: $vm.gravityConfig)
            .frame(width: 440)
        }
        .onAppear {
            vm.startLoop()
            if chartPanel == nil { chartPanel = ChartPanelController(vm: vm) }
        }
    }

    // 道具栏 / 道具说明 两条攻击信息（仅攻击开启时显示，复用引擎快照，不新增计时器）
    private var attackInfoBars: some View {
        Group {
            if vm.attackConfig.enabled {
                // 道具栏条：下一波倒计时 · 累计攻击行数
                attackBar(rect: itemBarRect,
                          left: "下一波 \(vm.attackCountdown)s",
                          right: "攻击 \(vm.engine.snapshot.attackLinesTotal) 行")
                // 道具说明条：攻击速度 · 攻击模式
                attackBar(rect: itemDescRect,
                          left: "速度 \(Int(vm.attackConfig.intervalSec))s/波",
                          right: "模式 \(vm.attackConfig.mode.displayName)")
            }
        }
    }

    private func attackBar(rect: CGRect, left: String, right: String) -> some View {
        HStack(spacing: 6) {
            Text(left)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 0.85, green: 1.0, blue: 0.45))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(right)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(width: rect.width, height: rect.height, alignment: .center)
        .offset(x: rect.minX, y: rect.minY)
        .shadow(color: .black.opacity(0.6), radius: 0, x: 1, y: 1)
    }

    // 右下角按钮区（Figma 校准）：背景板 + 4 个独立按钮，按 Figma 绝对坐标摆放。
    private let ctrlPanelRect = CGRect(x: 602, y: 462, width: 187, height: 95)
    // 4 个按钮 48×28，(x,y) 为画板绝对坐标（Figma 实测）
    private let btnSetRect   = CGRect(x: 625, y: 473, width: 48, height: 28)
    private let btnStartRect = CGRect(x: 717, y: 473, width: 48, height: 28)
    private let btnPauseRect = CGRect(x: 625, y: 517, width: 48, height: 28)
    private let btnQuitRect  = CGRect(x: 717, y: 517, width: 48, height: 28)

    private var controlButtons: some View {
        ZStack(alignment: .topLeading) {
            // 背景板：盖住背景图烤死的按钮区
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(
                    colors: [Color(red: 0.13, green: 0.30, blue: 0.34),
                             Color(red: 0.07, green: 0.18, blue: 0.21)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(red: 0.35, green: 0.62, blue: 0.65), lineWidth: 1)
                )
                .frame(width: ctrlPanelRect.width, height: ctrlPanelRect.height)
                .offset(x: ctrlPanelRect.minX, y: ctrlPanelRect.minY)

            metalButtonBody("设置", w: btnSetRect.width, h: btnSetRect.height) { showSettings = true }
                .offset(x: btnSetRect.minX, y: btnSetRect.minY)
            metalButtonBody(vm.restartCooldownRemaining > 0 ? "\(vm.restartCooldownRemaining)s" : "开始",
                            w: btnStartRect.width, h: btnStartRect.height,
                            disabled: !vm.canStartNewGame) { vm.startGame() }
                .offset(x: btnStartRect.minX, y: btnStartRect.minY)
            metalButtonBody(vm.engine.isPaused ? "继续" : "暂停",
                            w: btnPauseRect.width, h: btnPauseRect.height) {
                vm.togglePauseWithBgm() }
                .offset(x: btnPauseRect.minX, y: btnPauseRect.minY)
            metalButtonBody("退出", w: btnQuitRect.width, h: btnQuitRect.height) { vm.quitGame() }
                .offset(x: btnQuitRect.minX, y: btnQuitRect.minY)
        }
    }

    // 按钮文字色：游戏进行中调暗，未开始/暂停/结束时恢复亮黄绿
    private var btnTextColor: Color {
        let playing = vm.engine.snapshot.hasStarted && !vm.engine.isGameOver && !vm.engine.isPaused
        return playing
            ? Color(red: 0.42, green: 0.55, blue: 0.12)   // 暗黄绿
            : Color(red: 0.78, green: 1.0, blue: 0.20)    // 亮黄绿
    }

    // 统一按钮样式：青蓝金属渐变 + 黄绿字（颜色随游戏状态明暗变化）
    private func metalButtonBody(_ title: String, w: CGFloat, h: CGFloat,
                                 disabled: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(btnTextColor)
                .shadow(color: .black.opacity(0.7), radius: 0, x: 1, y: 1)
                .frame(width: w, height: h)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.30, green: 0.52, blue: 0.56),
                                     Color(red: 0.14, green: 0.30, blue: 0.34)],
                            startPoint: .top, endPoint: .bottom))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color(red: 0.50, green: 0.80, blue: 0.83), lineWidth: 1.2)
                )
                .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }

    private func overlayText(_ title: String, sub: String, dim: Double = 0.55) -> some View {
        ZStack {
            Color.black.opacity(dim)
                .frame(width: boardRect.width, height: boardRect.height)
                .offset(x: boardRect.minX, y: boardRect.minY)
            VStack(spacing: 10) {
                Text(title).font(.system(size: 26, weight: .heavy)).foregroundColor(.white)
                    .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
                Text(sub).font(.system(size: 13)).foregroundColor(.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.8), radius: 2, x: 0, y: 1)
            }
            .frame(width: boardRect.width, height: boardRect.height)
            .offset(x: boardRect.minX, y: boardRect.minY)
        }
    }
}

/// 棋盘 Canvas 渲染：用 block_x.png 贴图填充每格（含已落定 + 活动方块 + 落点虚影）。
struct BoardCanvas: View {
    @ObservedObject var engine: GameViewModel.Engine
    let rect: CGRect
    var showGhost: Bool = true

    var body: some View {
        Canvas { ctx, size in
            let cols = TetrisEngine.cols, rows = TetrisEngine.rows
            let cw = size.width / CGFloat(cols)
            let ch = size.height / CGFloat(rows)

            // 底层铺一层与背景图凹槽同色的灰黑实心底(rgb 53,53,53 = #353535)，
            // 空格显示这层纯色而非透出背景图，保证棋盘区域颜色一致、不“穿透”。
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(Color(red: 53/255, green: 53/255, blue: 53/255)))

            func cellRect(_ col: Int, _ row: Int) -> CGRect {
                CGRect(x: CGFloat(col)*cw, y: CGFloat(row)*ch, width: cw, height: ch)
            }
            func drawCell(_ col: Int, _ row: Int, _ v: Int) {
                guard v > 0, let img = BlockSprites.images[v] else { return }
                let r = cellRect(col, row)
                ctx.draw(img, in: r)
                // 垃圾块(6018)是纯噪点无立体边框，相邻格会糊成一片 → 补一道深色描边分隔格子
                if v == TetrisEngine.garbageValue {
                    ctx.stroke(Path(r.insetBy(dx: 0.5, dy: 0.5)),
                               with: .color(.black.opacity(0.45)), lineWidth: 1)
                }
            }

            // 已落定
            let g = engine.snapshot.grid
            for row in 0..<rows {
                for col in 0..<cols { drawCell(col, row, g[row][col]) }
            }

            // 活动方块的「落点虚影」(ghost)
            if let p = engine.snapshot.active {
                if showGhost {
                    var ghost = p
                    while true {
                        var n = ghost; n.y += 1
                        var hit = false
                        for cc in n.cells {
                            if cc.x < 0 || cc.x >= cols || cc.y >= rows { hit = true; break }
                            if cc.y >= 0 && g[cc.y][cc.x] != 0 { hit = true; break }
                        }
                        if hit { break }; ghost = n
                    }
                    if ghost.y != p.y {
                        let c = p.type.color
                        for cell in ghost.cells where cell.y >= 0 {
                            let r = cellRect(cell.x, cell.y).insetBy(dx: 1.5, dy: 1.5)
                            ctx.stroke(Path(r),
                                       with: .color(Color(red: c.r, green: c.g, blue: c.b).opacity(0.45)),
                                       lineWidth: 1)
                        }
                    }
                }
                for cell in p.cells where cell.y >= 0 {
                    drawCell(cell.x, cell.y, p.type.rawValue)
                }
            }
        }
    }
}

/// NEXT 方块预览：上下两格(按虚线分隔，非等分)，方块在各自格内水平+垂直居中；第二候选置灰。
struct NextCanvas: View {
    let queue: [PieceType]
    let dividerY: CGFloat   // 相对画布顶部的分隔线 y
    var body: some View {
        Canvas { ctx, size in
            let slots = min(2, queue.count)
            guard slots > 0 else { return }
            let cell: CGFloat = 15
            // 两格各自的 y 范围
            let slotRanges: [(top: CGFloat, h: CGFloat)] = [
                (0, dividerY),
                (dividerY, size.height - dividerY)
            ]

            for i in 0..<slots {
                let type = queue[i]
                let shape = Tetromino.shapes[type]![0]
                let minX = shape.map(\.x).min() ?? 0
                let maxX = shape.map(\.x).max() ?? 0
                let minY = shape.map(\.y).min() ?? 0
                let maxY = shape.map(\.y).max() ?? 0
                let w = CGFloat(maxX - minX + 1) * cell
                let h = CGFloat(maxY - minY + 1) * cell
                let slot = slotRanges[i]
                // 水平：整框居中；垂直：所属格内居中
                let ox = (size.width - w)/2 - CGFloat(minX)*cell
                let oy = slot.top + (slot.h - h)/2 - CGFloat(minY)*cell
                let img = (i == 0 ? BlockSprites.images : BlockSprites.grayImages)[type.rawValue]
                guard let sprite = img else { continue }
                for s in shape {
                    let r = CGRect(x: ox + CGFloat(s.x)*cell, y: oy + CGFloat(s.y)*cell,
                                   width: cell, height: cell)
                    ctx.draw(sprite, in: r)
                }
            }
        }
    }
}

/// 暂存(Hold)预览：只在 MAP 框区域内居中绘制暂存方块，无边框无文字。
/// 用黑白(去色)贴图——保留方块原本的浮雕/明暗样子，只是没有颜色，避免与彩色 NEXT 混淆。
struct HoldCanvas: View {
    let holdType: PieceType?
    let used: Bool

    var body: some View {
        Canvas { ctx, size in
            guard let type = holdType else { return }
            let cell: CGFloat = 15
            let shape = Tetromino.shapes[type]![0]
            let minX = shape.map(\.x).min() ?? 0
            let maxX = shape.map(\.x).max() ?? 0
            let minY = shape.map(\.y).min() ?? 0
            let maxY = shape.map(\.y).max() ?? 0
            let w = CGFloat(maxX - minX + 1) * cell
            let h = CGFloat(maxY - minY + 1) * cell
            let ox = (size.width - w)/2 - CGFloat(minX)*cell
            let oy = (size.height - h)/2 - CGFloat(minY)*cell
            // 黑白贴图：原方块样子去色
            guard let sprite = BlockSprites.monoImages[type.rawValue] else { return }
            for s in shape {
                let r = CGRect(x: ox + CGFloat(s.x)*cell, y: oy + CGFloat(s.y)*cell,
                               width: cell, height: cell)
                ctx.draw(sprite, in: r)
            }
        }
    }
}

/// 右侧统计面板：盖掉背景烤死的红标签，顶部速度曲线图 + 13 行统计（浅蓝底）。
struct StatsPanel: View {
    @ObservedObject var vm: GameViewModel
    var onChartTap: () -> Void = {}
    private let bg = Color(red: 220/255, green: 254/255, blue: 254/255)
    private let labelColor = Color(red: 0.80, green: 0.18, blue: 0.18)
    private let valueColor = Color(red: 0.05, green: 0.12, blue: 0.25)

    // 三条曲线配色（与下方文字行对应）
    static let c60 = Color(red: 0.20, green: 0.45, blue: 0.85)   // 蓝：近60秒
    static let c10 = Color(red: 0.95, green: 0.55, blue: 0.10)   // 橙：近10秒
    static let c3  = Color(red: 0.85, green: 0.20, blue: 0.30)   // 红：近3秒

    var body: some View {
        let s = vm.engine.snapshot
        let cfg = vm.keyConfig
        VStack(spacing: 0) {
            // 速度曲线图（点击放大）
            SpeedChart(history: vm.speedHistory)
                .frame(height: 70)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 8))
                        .foregroundColor(.white.opacity(0.5))
                        .padding(3)
                }
                .contentShape(Rectangle())
                .onTapGesture { onChartTap() }
                .help("点击放大查看详细速度曲线")
                .padding(.bottom, 3)
            chartLegend
                .padding(.bottom, 2)

            row("时间", vm.elapsedText)
            row("块数", "\(s.blocks)")
            row("速度", String(format: "%.2f 块/秒", s.bpsAvg))
            row("近60秒速度", String(format: "%.2f 块/秒", s.bps60), dot: Self.c60)
            row("近10秒速度", String(format: "%.2f 块/秒", s.bps10), dot: Self.c10)
            row("近3秒速度",  String(format: "%.2f 块/秒", s.bps3),  dot: Self.c3)
            row("消行", "\(s.lines) 行")
            row("近60秒消行", "\(s.lines60) 行")
            row("近10秒消行", "\(s.lines10) 行")
            row("近3秒消行",  "\(s.lines3) 行")
            divider
            row("ARR 间隔", "\(Int(cfg.arrMs)) ms")
            row("DAS 延迟", "\(Int(cfg.dasMs)) ms")
            row("软降速率", "\(Int(cfg.softDropMs)) ms")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(width: 170, height: 324, alignment: .top)
        .background(bg)
    }

    private var chartLegend: some View {
        HStack(spacing: 8) {
            legendItem("60s", Self.c60)
            legendItem("10s", Self.c10)
            legendItem("3s", Self.c3)
            Spacer()
        }
        .font(.system(size: 9))
    }
    private func legendItem(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 1).fill(c).frame(width: 8, height: 3)
            Text(t).foregroundColor(valueColor.opacity(0.7))
        }
    }

    private func row(_ label: String, _ value: String, dot: Color? = nil) -> some View {
        HStack(spacing: 3) {
            if let dot = dot {
                Circle().fill(dot).frame(width: 5, height: 5)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(labelColor)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(valueColor)
                .lineLimit(1)
        }
        .frame(height: 17.5)
    }

    private var divider: some View {
        Rectangle()
            .fill(labelColor.opacity(0.25))
            .frame(height: 1)
            .padding(.vertical, 1)
    }
}

/// 速度曲线图：三条线（近60/10/3秒速度）随时间变化，覆盖近 60 秒采样。
struct SpeedChart: View {
    let history: [GameViewModel.SpeedSample]

    var body: some View {
        Canvas { ctx, size in
            // 背景
            let bgRect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(roundedRect: bgRect, cornerRadius: 4),
                     with: .color(Color(red: 0.10, green: 0.16, blue: 0.22)))

            guard history.count >= 2 else {
                let txt = Text("速度曲线（开始后显示）")
                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.4))
                ctx.draw(txt, at: CGPoint(x: size.width/2, y: size.height/2))
                return
            }

            // Y 轴最大值：所有数据峰值，至少 1.0，留 15% 余量
            let peak = history.reduce(1.0) { max($0, max($1.bps60, max($1.bps10, $1.bps3))) }
            let maxY = max(1.0, peak * 1.15)
            let n = history.count
            let pad: CGFloat = 3
            let w = size.width - pad*2
            let h = size.height - pad*2

            func point(_ i: Int, _ v: Double) -> CGPoint {
                let x = pad + w * CGFloat(i) / CGFloat(max(1, n-1))
                let y = pad + h * (1 - CGFloat(v / maxY))
                return CGPoint(x: x, y: y)
            }

            // 网格线（横向 3 条）
            for k in 1...3 {
                let y = pad + h * CGFloat(k) / 4
                var g = Path(); g.move(to: CGPoint(x: pad, y: y)); g.addLine(to: CGPoint(x: pad+w, y: y))
                ctx.stroke(g, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
            }

            func drawLine(_ vals: [Double], _ color: Color, width: CGFloat) {
                var path = Path()
                for i in 0..<n {
                    let p = point(i, vals[i])
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                ctx.stroke(path, with: .color(color), lineWidth: width)
            }
            // 顺序：先画粗的浅的(60s)，再10s，最后3s在最上层
            drawLine(history.map(\.bps60), StatsPanel.c60, width: 1.3)
            drawLine(history.map(\.bps10), StatsPanel.c10, width: 1.3)
            drawLine(history.map(\.bps3),  StatsPanel.c3,  width: 1.5)

            // 峰值标注
            let peakTxt = Text(String(format: "峰值 %.1f", peak))
                .font(.system(size: 8)).foregroundColor(.white.opacity(0.5))
            ctx.draw(peakTxt, at: CGPoint(x: size.width - 28, y: 8))
        }
    }
}

/// 标题横幅："火拼俄罗斯"，盖住右上方框（含其右下角装饰方块）。
/// 默认用 SwiftUI 原生渲染(青蓝霓虹描边)；若资源里有 title_banner.png 则优先用图片。
struct TitleBanner: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(
                    colors: [Color(red: 0.10, green: 0.28, blue: 0.32),
                             Color(red: 0.05, green: 0.16, blue: 0.20)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color(red: 0.40, green: 0.72, blue: 0.78), lineWidth: 1)
                )

            if let banner = Res.nsImage("title_banner") {
                Image(nsImage: banner).resizable().scaledToFit().padding(6)
            } else {
                Text("火拼俄罗斯")
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(
                        LinearGradient(colors: [Color(red: 0.85, green: 0.97, blue: 1.0),
                                                Color(red: 0.45, green: 0.85, blue: 0.95)],
                                       startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color(red: 0.3, green: 0.9, blue: 1.0).opacity(0.9), radius: 6)
                    .shadow(color: .black.opacity(0.6), radius: 0, x: 1, y: 1)
            }
        }
    }
}

/// 详细速度曲线（放大弹窗用）：带 X 轴（秒，从 0 开始）/ Y 轴（速度 块/秒）刻度。
/// 横坐标按真实秒数 t 映射，整局完整曲线。
struct DetailedSpeedChart: View {
    let history: [GameViewModel.SpeedSample]

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 42    // Y 轴标签区
            let bottom: CGFloat = 24  // X 轴标签区
            let top: CGFloat = 22     // 顶部留给 Y 轴单位标题
            let right: CGFloat = 16
            let plotW = size.width - left - right
            let plotH = size.height - top - bottom
            let ox = left, oy = top

            // 绘图区底色
            ctx.fill(Path(CGRect(x: ox, y: oy, width: plotW, height: plotH)),
                     with: .color(.white.opacity(0.03)))

            guard history.count >= 2 else {
                let txt = Text("开始游戏后显示完整速度曲线")
                    .font(.system(size: 13)).foregroundColor(.white.opacity(0.45))
                ctx.draw(txt, at: CGPoint(x: size.width/2, y: size.height/2))
                return
            }

            let maxT = max(history.last!.t, 1)
            let peak = history.reduce(1.0) { max($0, max($1.bps60, max($1.bps10, $1.bps3))) }
            let maxY = max(1.0, ceilNice(peak * 1.1))

            func px(_ t: Double) -> CGFloat { ox + plotW * CGFloat(t / maxT) }
            func py(_ v: Double) -> CGFloat { oy + plotH * (1 - CGFloat(v / maxY)) }

            // ---- Y 轴网格 + 刻度（5 等分）----
            let ySteps = 5
            for k in 0...ySteps {
                let v = maxY * Double(k) / Double(ySteps)
                let y = py(v)
                var g = Path(); g.move(to: CGPoint(x: ox, y: y)); g.addLine(to: CGPoint(x: ox+plotW, y: y))
                ctx.stroke(g, with: .color(.white.opacity(k == 0 ? 0.25 : 0.10)), lineWidth: 0.5)
                let lbl = Text(String(format: "%.1f", v))
                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.55))
                ctx.draw(lbl, at: CGPoint(x: ox - 6, y: y), anchor: .trailing)
            }
            // Y 轴标题（放在绘图区左上角上方，避免与刻度数字重叠）
            let yTitle = Text("速度(块/秒)").font(.system(size: 9)).foregroundColor(.white.opacity(0.55))
            ctx.draw(yTitle, at: CGPoint(x: ox - 4, y: oy - 12), anchor: .leading)

            // ---- X 轴网格 + 刻度（按时间挑 nice 间隔）----
            let xStep = niceTimeStep(maxT)
            var t = 0.0
            while t <= maxT + 0.001 {
                let x = px(t)
                var g = Path(); g.move(to: CGPoint(x: x, y: oy)); g.addLine(to: CGPoint(x: x, y: oy+plotH))
                ctx.stroke(g, with: .color(.white.opacity(t == 0 ? 0.25 : 0.08)), lineWidth: 0.5)
                let lbl = Text(fmtTime(t)).font(.system(size: 9)).foregroundColor(.white.opacity(0.55))
                ctx.draw(lbl, at: CGPoint(x: x, y: oy+plotH+5), anchor: .top)
                t += xStep
            }
            // X 轴标题
            let xTitle = Text("时间(秒)").font(.system(size: 9)).foregroundColor(.white.opacity(0.5))
            ctx.draw(xTitle, at: CGPoint(x: ox+plotW, y: oy+plotH+16), anchor: .trailing)

            // ---- 三条曲线 ----
            func drawLine(_ key: (GameViewModel.SpeedSample) -> Double, _ color: Color, _ w: CGFloat) {
                var path = Path()
                for (i, s) in history.enumerated() {
                    let p = CGPoint(x: px(s.t), y: py(key(s)))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                ctx.stroke(path, with: .color(color), lineWidth: w)
            }
            drawLine({ $0.bps60 }, StatsPanel.c60, 1.4)
            drawLine({ $0.bps10 }, StatsPanel.c10, 1.4)
            drawLine({ $0.bps3 },  StatsPanel.c3,  1.8)
        }
    }

    // 把上界取整成好看的数（1,2,5,10…）
    private func ceilNice(_ v: Double) -> Double {
        guard v > 0 else { return 1 }
        let exp = floor(log10(v))
        let base = pow(10, exp)
        let f = v / base
        let nf: Double = f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 5 ? 5 : 10))
        return nf * base
    }
    // X 轴时间间隔：让刻度数落在 ~6 个左右
    private func niceTimeStep(_ maxT: Double) -> Double {
        let raw = maxT / 6
        let candidates: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        for c in candidates where c >= raw { return c }
        return 600
    }
    private func fmtTime(_ t: Double) -> String {
        let sec = Int(t.rounded())
        if sec >= 60 { return String(format: "%d:%02d", sec/60, sec%60) }
        return "\(sec)"
    }
}

/// 现代模式成就提示：T-Spin / Tetris / B2B / Combo。
/// 显示在棋盘上方的绿色框里——仅文字、居中、小字号，落定后约 1.6s 淡出。
struct ClearLabelFlash: View {
    let snapshot: GameViewModel.Engine.Snapshot
    let frame: CGRect

    @State private var shownLabel = ""
    @State private var shownAt = 0.0
    @State private var visible = false

    var body: some View {
        ZStack {
            if visible, !shownLabel.isEmpty {
                Text(shownLabel)
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundColor(Color(red: 0.08, green: 0.16, blue: 0.05))  // 深墨绿，压在亮绿框上清晰
                    .shadow(color: .white.opacity(0.7), radius: 1, x: 0, y: 0)
                    .shadow(color: .white.opacity(0.5), radius: 2, x: 0, y: 0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
        .allowsHitTesting(false)
        .onChange(of: snapshot.clearEvent) { ev in
            // 只读 onChange 传入的 ev，绝不另外回读 snapshot，避免标签/时间戳错位（显示上一次消除）
            guard !ev.label.isEmpty, ev.at != shownAt else { return }
            shownLabel = ev.label
            shownAt = ev.at
            withAnimation(.easeIn(duration: 0.15)) { visible = true }
            let token = ev.at
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if token == shownAt {
                    withAnimation(.easeOut(duration: 0.4)) { visible = false }
                }
            }
        }
    }
}
