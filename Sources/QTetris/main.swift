import AppKit
import SwiftUI

// 隐藏的性能基准入口：`QTetris --bench` 跑热路径压测后退出，不进游戏主循环。
// 用于验证 DAS/ARR/软降 + 碰撞检测的零分配优化效果（企业级：可量化、可回归）。
if CommandLine.arguments.contains("--bench") {
    HotPathBenchmark.run()
    exit(0)
}

// SwiftPM 可执行目标用 NSApplication 手动启动，避免 @main App 在 main.swift 的冲突。
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installAppMenu()

        let content = GameView()
        let hosting = NSHostingView(rootView: content)

        // 原版界面 800×600，窗口锁定该尺寸
        let w = 800.0, h = 600.0
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = "QTetris · 单机版"
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    private func installAppMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 QTetris", action: nil, keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 QTetris",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }
}

let delegate = AppDelegate()
let app = NSApplication.shared
app.delegate = delegate
app.run()
