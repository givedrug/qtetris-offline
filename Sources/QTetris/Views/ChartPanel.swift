import SwiftUI
import AppKit

/// 速度曲线浮动面板控制器。
/// 用 `.nonactivatingPanel` 的 NSPanel：点击/拖动面板都不会抢走主窗口的键盘焦点，
/// 因此游戏照常进行（KeyView 仍是 firstResponder），曲线实时更新。
/// 随时可开（未开始游戏也能开）、可拖动（标题栏 + 背景拖拽）、悬浮在游戏窗口之上。
final class ChartPanelController {
    private var panel: NSPanel?
    private let vm: GameViewModel

    init(vm: GameViewModel) { self.vm = vm }

    /// 开/关切换（小曲线图点击调用）
    func toggle() {
        if let p = panel, p.isVisible {
            p.orderOut(nil)
        } else {
            show()
        }
    }

    private func show() {
        if panel == nil {
            let hosting = NSHostingController(rootView: FloatingChartView(vm: vm))
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 660, height: 408),
                styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered, defer: false)
            p.title = "速度曲线 · 详细统计"
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = true          // 仅必要时才成为 key（不主动抢焦点）
            p.isMovableByWindowBackground = true       // 可拖动整个面板背景
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentViewController = hosting
            panel = p
        }
        positionNearMainWindow()
        // 用 orderFront（不是 makeKeyAndOrderFront）→ 不抢键盘焦点，游戏继续
        panel?.orderFront(nil)
    }

    /// 默认定位到游戏主窗口右上角附近
    private func positionNearMainWindow() {
        guard let panel = panel else { return }
        if let main = NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) }) {
            let f = main.frame
            panel.setFrameTopLeftPoint(NSPoint(x: f.minX + 40, y: f.maxY - 20))
        } else {
            panel.center()
        }
    }
}

/// 浮动面板内容：状态 + 大图曲线（带 X/Y 刻度）+ 图例 + 两排指标。
/// 标题由面板标题栏显示，所以这里不再重复大标题。
struct FloatingChartView: View {
    @ObservedObject var vm: GameViewModel

    var body: some View {
        let s = vm.engine.snapshot
        let hist = vm.fullHistory
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("整局速度变化（横轴=秒，纵轴=块/秒）")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
                Text(statusText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(statusColor)
            }

            DetailedSpeedChart(history: hist)
                .frame(height: 220)
                .background(Color(red: 0.10, green: 0.16, blue: 0.22))
                .cornerRadius(8)

            HStack(spacing: 18) {
                legend("近60秒速度", StatsPanel.c60)
                legend("近10秒速度", StatsPanel.c10)
                legend("近3秒速度", StatsPanel.c3)
                Spacer()
            }
            .font(.system(size: 12))

            // 第一排：总时长 / 总块数 / 均速 / 消行
            HStack(spacing: 0) {
                metric("总时长", vm.elapsedText)
                metric("总块数", "\(s.blocks)")
                metric("均速", String(format: "%.2f", s.bpsAvg))
                metric("消行", "\(s.lines)")
            }
            // 第二排：采样点 / 60秒峰值 / 10秒峰值 / 3秒峰值
            let peak60 = hist.map(\.bps60).max() ?? 0
            let peak10 = hist.map(\.bps10).max() ?? 0
            let peak3  = hist.map(\.bps3).max()  ?? 0
            HStack(spacing: 0) {
                metric("采样点", "\(hist.count)")
                metric("60秒峰值", String(format: "%.2f", peak60))
                metric("10秒峰值", String(format: "%.2f", peak10))
                metric("3秒峰值", String(format: "%.2f", peak3))
            }
        }
        .padding(20)
        .frame(width: 660, height: 408)
    }

    private var statusText: String {
        if vm.engine.isGameOver { return "● 本局已结束" }
        if !vm.engine.snapshot.hasStarted { return "○ 未开始" }
        if vm.engine.isPaused { return "● 已暂停" }
        return "● 进行中"
    }
    private var statusColor: Color {
        if vm.engine.isGameOver { return .red }
        if !vm.engine.snapshot.hasStarted { return .secondary }
        if vm.engine.isPaused { return .orange }
        return .green
    }

    private func legend(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 16, height: 4)
            Text(t).foregroundColor(.primary)
        }
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 18, weight: .bold, design: .monospaced))
            Text(label).font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
