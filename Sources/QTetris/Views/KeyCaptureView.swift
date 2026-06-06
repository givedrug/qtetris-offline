import SwiftUI
import AppKit

/// 用 NSView 捕获全局键盘事件（SwiftUI 的 onKeyPress 在 macOS 13 不够用）。
struct KeyCaptureView: NSViewRepresentable {
    let vm: GameViewModel

    func makeNSView(context: Context) -> KeyView {
        let v = KeyView()
        v.vm = vm
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ nsView: KeyView, context: Context) { nsView.vm = vm }

    final class KeyView: NSView {
        weak var vm: GameViewModel?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            window?.makeFirstResponder(self)
            startCursorWatch()
            registerResignObserver()
        }

        // MARK: 失焦复位：窗口失去 key 状态时，按住的键 keyUp 边沿会丢失，
        // 导致方块卡着自走。此时清空修饰键集合并复位 vm 的全部输入通道。
        private var resignObserver: NSObjectProtocol?
        private func registerResignObserver() {
            if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
            guard let win = window else { return }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: win, queue: .main
            ) { [weak self] _ in
                guard let self = self else { return }
                // 对仍记为按下的修饰键补发 keyUp，再清空集合
                for code in self.modifierDown {
                    if let k = self.gameKey(forCode: code) { self.vm?.keyUp(k) }
                }
                self.modifierDown.removeAll()
                self.vm?.resetInputState()
            }
        }

        // MARK: 鼠标光标管理：游戏进行中静止则隐藏，一晃鼠标立刻重新显示（类似视频播放器）
        private var cursorTimer: Timer?
        private var cursorHidden = false
        private var lastMouseLoc: NSPoint = .zero
        private var lastMoveAt: TimeInterval = 0
        private let idleHideDelay: TimeInterval = 1.2   // 静止超过该秒数才隐藏

        private func startCursorWatch() {
            cursorTimer?.invalidate()
            lastMoveAt = Date().timeIntervalSinceReferenceDate
            lastMouseLoc = currentMouseLoc()
            cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.refreshCursor()
            }
        }
        private func currentMouseLoc() -> NSPoint {
            window?.mouseLocationOutsideOfEventStream ?? .zero
        }
        private func mouseIsInside(_ p: NSPoint) -> Bool {
            let local = convert(p, from: nil)
            return bounds.contains(local)
        }
        private func showCursor() {
            if cursorHidden { NSCursor.unhide(); cursorHidden = false }
        }
        private func hideCursor() {
            if !cursorHidden { NSCursor.hide(); cursorHidden = true }
        }
        private func refreshCursor() {
            let now = Date().timeIntervalSinceReferenceDate
            let loc = currentMouseLoc()
            // 检测移动：位置变化超过 1pt 视为晃动 → 立即显示并刷新计时
            if abs(loc.x - lastMouseLoc.x) > 1 || abs(loc.y - lastMouseLoc.y) > 1 {
                lastMouseLoc = loc
                lastMoveAt = now
                showCursor()
                return
            }
            let playing = vm?.isActivelyPlaying ?? false
            let key = window?.isKeyWindow ?? false
            // 游戏进行中、窗口在前、指针在窗口内、且已静止超过 idleHideDelay → 隐藏
            if playing && key && mouseIsInside(loc) && (now - lastMoveAt) >= idleHideDelay {
                hideCursor()
            } else if !playing || !key {
                showCursor()   // 非进行中/失焦：保证光标可见
            }
        }
        deinit {
            cursorTimer?.invalidate()
            if cursorHidden { NSCursor.unhide() }
            if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
        }

        /// 用 vm 里的自定义按键绑定映射 keyCode → GameKey
        private func gameKey(forCode code: Int) -> GameKey? {
            guard let vm = vm else { return nil }
            guard let action = vm.keyBindings.action(forKeyCode: code) else { return nil }
            switch action {
            case .moveLeft:  return .left
            case .moveRight: return .right
            case .softDrop:  return .down
            case .hardDrop:  return .hardDrop
            case .rotateCW:  return .rotate
            case .rotateCCW: return .rotateCCW
            case .hold:      return .hold
            case .pause:     return .pause
            }
        }
        private func map(_ e: NSEvent) -> GameKey? { gameKey(forCode: Int(e.keyCode)) }

        override func keyDown(with event: NSEvent) {
            if let k = map(event) { vm?.keyDown(k, isRepeat: event.isARepeat) }
            else { super.keyDown(with: event) }
        }
        override func keyUp(with event: NSEvent) {
            if let k = map(event) { vm?.keyUp(k) }
            else { super.keyUp(with: event) }
        }

        // 修饰键（Ctrl/Option/Command/Shift）只触发 flagsChanged。
        // 用设备相关掩码判断该物理键此刻是按下还是松开，转成 keyDown/keyUp。
        private var modifierDown: Set<Int> = []
        override func flagsChanged(with event: NSEvent) {
            let code = Int(event.keyCode)
            guard let mask = KeyBindings.modifierMasks[code] else {
                super.flagsChanged(with: event); return
            }
            let isDown = (event.modifierFlags.rawValue & UInt(mask)) != 0
            if isDown {
                if !modifierDown.contains(code) {
                    modifierDown.insert(code)
                    if let k = gameKey(forCode: code) { vm?.keyDown(k, isRepeat: false) }
                }
            } else {
                if modifierDown.remove(code) != nil {
                    if let k = gameKey(forCode: code) { vm?.keyUp(k) }
                }
            }
        }
    }
}

/// DAS/ARR 设置面板（毫秒滑块，实时生效）。
struct SettingsView: View {
    @Binding var config: KeyRepeatConfig
    @Binding var soundOn: Bool
    @Binding var bgmOn: Bool
    @Binding var bgmTrack: BgmPlayer.Track
    @Binding var customPreset: KeyRepeatConfig?
    @Binding var guidelineMode: Bool
    @Binding var ghostEnabled: Bool
    @Binding var holdEnabled: Bool
    @Binding var keyBindings: KeyBindings
    @Binding var attackConfig: AttackConfig
    @Binding var gravityConfig: GravityConfig
    @Environment(\.dismiss) private var dismiss

    /// 正在等待按键录入的动作（nil = 未在改键）
    @State private var rebindingAction: GameAction? = nil

    var body: some View {
        VStack(spacing: 0) {
            // 顶部标题栏（固定不滚动）
            HStack {
                Text("设置").font(.system(size: 18, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Divider()

            // 可滚动的配置区
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("现代模式 · Tetris Guideline", isOn: $guidelineMode)
                            .toggleStyle(.switch)
                            .font(.system(size: 13, weight: .semibold))
                        Text(guidelineMode
                             ? "SRS 超级旋转（含踢墙/T-Spin）· 锁定延迟 0.5s · B2B & Combo 计分。逆时针 / 顺时针均可改键。下一局生效。"
                             : "经典 QQ 手感：简单旋转、撞地即锁、经典计分。开启可体验现代竞技规则。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(guidelineMode ? Color.accentColor.opacity(0.10) : Color.gray.opacity(0.08))
                    .cornerRadius(8)

                    // 玩法显示开关：Ghost 影子 + Hold 暂存
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("落点影子 (Ghost)", isOn: $ghostEnabled).toggleStyle(.switch)
                        Text("显示当前方块落到底部后的虚影位置。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                        Toggle("暂存方块 (Hold)", isOn: $holdEnabled).toggleStyle(.switch)
                        Text("把当前方块暂存起来，之后再取出；每个方块落定前只能暂存一次。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }

                    Divider()

                    gravitySection

                    Divider()

                    attackSection

                    Divider()

                    Toggle("启用键盘加速 (DAS/ARR)", isOn: $config.enabled)
                        .toggleStyle(.switch)

                    HStack(spacing: 8) {
                        Text("预设手感").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        ForEach(KeyRepeatConfig.Preset.allCases, id: \.self) { preset in
                            let hit = config.sameValues(as: preset.config)
                            Button(preset.rawValue) { config = preset.config }
                                .buttonStyle(.bordered)
                                .tint(hit ? .accentColor : nil)
                                .background(hit ? Color.accentColor.opacity(0.18) : .clear)
                                .cornerRadius(5)
                        }
                        if let mine = customPreset {
                            let hit = config.sameValues(as: mine)
                            Button("我的") { config = mine }
                                .buttonStyle(.bordered)
                                .tint(hit ? .accentColor : nil)
                                .background(hit ? Color.accentColor.opacity(0.18) : .clear)
                                .cornerRadius(5)
                        }
                    }

                    HStack {
                        Spacer()
                        Button {
                            customPreset = config
                        } label: {
                            Label("存为我的预设", systemImage: "square.and.arrow.down")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.borderless)
                    }

                    slider("ARR · 重复速度",
                           value: $config.arrMs, range: KeyRepeatConfig.arrRange,
                           hint: "连续移动时每格间隔，越小越快，0=瞬间贴边（原版「重复速度」）")

                    slider("DAS · 重复延迟",
                           value: $config.dasMs, range: KeyRepeatConfig.dasRange,
                           hint: "按住方向键后，多久开始连续移动（原版「重复延迟」）")

                    slider("软降速率",
                           value: $config.softDropMs, range: KeyRepeatConfig.softDropRange,
                           hint: "按住 ↓ 时每格下落间隔")

                    Divider()

                    keyBindingSection

                    Divider()

                    Toggle("音效", isOn: $soundOn).toggleStyle(.switch)

                    Toggle("背景音乐", isOn: $bgmOn).toggleStyle(.switch)

                    HStack {
                        Text("BGM 曲目").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Picker("", selection: $bgmTrack) {
                            ForEach(BgmPlayer.Track.allCases, id: \.self) { t in
                                Text(t.displayName).tag(t)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 200)
                        .disabled(!bgmOn)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .frame(maxHeight: 460)

            Divider()

            // 底部操作栏（固定不滚动）
            HStack {
                Button("恢复默认") {
                    config = .default
                    keyBindings = .default
                    ghostEnabled = true
                    holdEnabled = true
                    gravityConfig = .default
                }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
    }

    // MARK: - 下落速度设置区

    private var gravitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("下落速度").font(.system(size: 13, weight: .semibold))
                Spacer()
                Picker("", selection: $gravityConfig.mode) {
                    ForEach(GravityConfig.Mode.allCases, id: \.self) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            Text(gravityConfig.mode == .progressive
                 ? "越来越快：每消 10 行升 1 级，每级方块下落更快，直到封顶（经典手感）。"
                 : "固定速度：整局保持同一下落速度，不随等级变化（练手 / 纯比手速）。")
                .font(.system(size: 11)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // 固定速度专属：预设 + 滑块
            if gravityConfig.mode == .fixed {
                VStack(alignment: .leading, spacing: 4) {
                    Text("预设").font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 5) {
                        ForEach(GravityConfig.FixedPreset.allCases, id: \.self) { preset in
                            let hit = abs(gravityConfig.fixedInterval - preset.interval) < 0.001
                            Button(preset.rawValue) { gravityConfig.fixedInterval = preset.interval }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .font(.system(size: 12))
                                .tint(hit ? .accentColor : nil)
                                .background(hit ? Color.accentColor.opacity(0.18) : .clear)
                                .cornerRadius(5)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("下落间隔").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(String(format: "%.2f 秒/格 · %.1f 格/秒",
                                    gravityConfig.fixedInterval, 1.0 / gravityConfig.fixedInterval))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    // 滑块向左=快(值小)更直觉：用反向映射
                    Slider(value: Binding(
                        get: { GravityConfig.fixedRange.upperBound + GravityConfig.fixedRange.lowerBound - gravityConfig.fixedInterval },
                        set: { gravityConfig.fixedInterval = GravityConfig.fixedRange.upperBound + GravityConfig.fixedRange.lowerBound - $0 }
                    ), in: GravityConfig.fixedRange)
                    Text("每格自动下落的间隔，越小越快。向右更快。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - 攻击（垃圾行）设置区

    private var attackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("启用攻击 (垃圾行)", isOn: $attackConfig.enabled)
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .semibold))
            Text("模拟对战被攻击：每隔一段时间从底部顶起垃圾行，顶满则结束。默认关闭。")
                .font(.system(size: 11)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                // 攻击速度
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("攻击速度").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text("\(Int(attackConfig.intervalSec)) 秒/波")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $attackConfig.intervalSec,
                           in: AttackConfig.intervalRange, step: 1)
                    Text("每隔多少秒来一波攻击，越小越凶。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }

                // 每波行数
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("每波行数").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Stepper("\(attackConfig.linesPerWave) 行",
                                value: $attackConfig.linesPerWave,
                                in: AttackConfig.linesRange)
                            .font(.system(size: 12))
                            .fixedSize()
                    }
                    Text("每波攻击顶起几行垃圾（1~4）。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }

                // 攻击模式
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("攻击模式").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Picker("", selection: $attackConfig.mode) {
                            ForEach(AttackMode.allCases, id: \.self) { m in
                                Text(m.displayName).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                    Text(attackModeHint)
                        .font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(!attackConfig.enabled)
            .opacity(attackConfig.enabled ? 1.0 : 0.4)
        }
    }

    private var attackModeHint: String {
        switch attackConfig.mode {
        case .randomSingle: return "随机单洞：每行随机留 1 个洞（标准对战垃圾行）。"
        case .randomMulti:  return "随机多洞：每行随机挖 2~11 个洞，更稀疏好打。"
        case .alternating:  return "交替：洞间隔一格分布，相邻行错开一格（砖墙错位）。"
        }
    }

    // MARK: - 自定义按键区

    private var keyBindingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("按键设置").font(.system(size: 13, weight: .semibold))
            Text(rebindingAction == nil
                 ? "点击右侧按键，然后按下新键即可改键。"
                 : "请按下要绑定到「\(rebindingAction!.label)」的键…（Esc 取消）")
                .font(.system(size: 11))
                .foregroundColor(rebindingAction == nil ? .secondary : .accentColor)
            ForEach(GameAction.ordered, id: \.self) { action in
                HStack {
                    Text(action.label).font(.system(size: 12))
                    Spacer()
                    KeyCaptureButton(
                        keyName: keyBindings.keyCode(for: action).map { KeyName.of($0) } ?? "—",
                        isCapturing: rebindingAction == action,
                        onStartCapture: { rebindingAction = action },
                        onCaptured: { code in
                            if code == 53 { rebindingAction = nil; return }  // Esc 取消
                            keyBindings.set(code, for: action)
                            rebindingAction = nil
                        },
                        onCancel: { rebindingAction = nil }
                    )
                }
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                NumberField(value: value, range: range)
                Text("ms").font(.system(size: 12)).foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
            Text(hint).font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
}

/// 与滑块联动的手动数字输入框。
/// 关键：编辑时「实时」把输入同步到 value，并在失焦/回车时规范化显示。
/// 这样即便用户没按回车、直接去点「存为我的预设」「完成」等按钮，
/// value（→config）也已是最新输入值，不会保存到旧值。
private struct NumberField: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .font(.system(size: 12, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .frame(width: 56)
            .focused($focused)
            .onAppear { text = String(Int(value)) }
            .onChange(of: text) { newText in
                // 编辑中实时把输入同步到 value（点其它控件前 value 即已最新）
                guard focused else { return }
                let cleaned = newText.filter { $0.isNumber }
                if let v = Double(cleaned) {
                    value = min(max(v, range.lowerBound), range.upperBound)
                }
            }
            .onChange(of: value) { newVal in
                // value 变化来源有二：①本输入框打字（此时 text 解析值 == newVal，跳过，
                // 否则会把"08"重格式化成"8"打断输入）；②外部滑块/预设拖动（text 解析值
                // 与 newVal 不符 → 同步显示，即便输入框正聚焦也要更新）。
                if Int(text.filter { $0.isNumber }) != Int(newVal) {
                    text = String(Int(newVal))
                }
            }
            .onChange(of: focused) { isFocused in
                if !isFocused { commit() }   // 失焦后规范化（钳制+格式化）
            }
            .onSubmit { commit() }
    }

    private func commit() {
        let cleaned = text.filter { $0.isNumber || $0 == "." }
        if let v = Double(cleaned) {
            let clamped = min(max(v, range.lowerBound), range.upperBound)
            value = clamped
            text = String(Int(clamped))
        } else {
            text = String(Int(value))
        }
    }
}

/// 改键按钮：平时显示当前绑定键名；点击后进入「录入」状态，捕获下一次按键回传 keyCode。
/// 录入时用一个隐藏的 NSView 抢占 first responder 监听 keyDown（SwiftUI 在 sheet 里
/// 的 onKeyPress 对功能键/方向键支持不全，故走 AppKit）。
struct KeyCaptureButton: View {
    let keyName: String
    let isCapturing: Bool
    let onStartCapture: () -> Void
    let onCaptured: (Int) -> Void
    let onCancel: () -> Void

    var body: some View {
        Button(action: onStartCapture) {
            Text(isCapturing ? "按键…" : keyName)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .frame(minWidth: 56)
                .padding(.vertical, 4).padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isCapturing ? Color.accentColor.opacity(0.22) : Color.gray.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isCapturing ? Color.accentColor : Color.gray.opacity(0.35),
                                lineWidth: isCapturing ? 1.5 : 1)
                )
        }
        .buttonStyle(.plain)
        .background(
            // 录入态时挂一个隐形捕获器抢 first responder
            Group {
                if isCapturing {
                    SingleKeyCatcher(onCaptured: onCaptured)
                        .frame(width: 0, height: 0)
                }
            }
        )
    }
}

/// 一次性按键捕获器：成为 first responder，捕获下一次 keyDown 的 keyCode 后回调。
private struct SingleKeyCatcher: NSViewRepresentable {
    let onCaptured: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onCaptured = onCaptured
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onCaptured = onCaptured
        DispatchQueue.main.async {
            if nsView.window?.firstResponder !== nsView {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }

    final class CatcherView: NSView {
        var onCaptured: ((Int) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }

        override func keyDown(with event: NSEvent) {
            // 普通键：直接捕获该键的 keyCode（忽略此刻是否还按着修饰键，
            // 因为我们绑定的是物理键本身；修饰键单独按下走 flagsChanged 分支）
            onCaptured?(Int(event.keyCode))
        }
        // 捕获单独按下的修饰键（Ctrl/Option/Command/Shift）：它们只触发 flagsChanged。
        // 只在"按下"边沿（该键掩码置位）时记录，避免松开时又触发一次。
        override func flagsChanged(with event: NSEvent) {
            let code = Int(event.keyCode)
            guard let mask = KeyBindings.modifierMasks[code] else { return }
            let isDown = (event.modifierFlags.rawValue & UInt(mask)) != 0
            if isDown { onCaptured?(code) }
        }
        // 阻止 Cmd 组合被系统当作菜单快捷键吞掉（让上面的逻辑能正常捕获）
        override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    }
}

