import AppKit

/// 音效播放器：用原版 QQ 俄罗斯方块 WAV 音效。
/// 每个事件预加载多个 NSSound 实例做轮询，避免快速连发时被截断。
///
/// 线程模型：所有 NSSound 操作都派发到专用串行队列 `audioQueue` 执行，
/// 与主线程（游戏逻辑 tick / SwiftUI 渲染）彻底解耦——即便音频系统偶发抖动，
/// 也不会阻塞游戏帧。串行队列保证 stop/play 顺序一致，规避 NSSound 非线程安全问题。
final class SoundPlayer {
    static let shared = SoundPlayer()

    var enabled = true
    private var pools: [String: [NSSound]] = [:]
    private var idx: [String: Int] = [:]
    /// 专用音频串行队列：承载全部 NSSound 操作，不占用主线程。
    private let audioQueue = DispatchQueue(label: "qtetris.audio", qos: .userInitiated)

    private init() {
        for name in ["sfx_move", "sfx_rotate", "sfx_lock", "sfx_clear", "sfx_over", "sfx_ready"] {
            if let url = Bundle.module.url(forResource: name, withExtension: "wav") {
                // 每种音效 3 个实例轮询
                pools[name] = (0..<3).compactMap { _ in NSSound(contentsOf: url, byReference: false) }
                idx[name] = 0
            }
        }
    }

    private func play(_ name: String, volume: Float = 1.0) {
        guard enabled else { return }
        // 派发到音频队列：池/索引的读写与 NSSound 调用都在此队列，避免数据竞争与主线程阻塞。
        audioQueue.async { [weak self] in
            guard let self, var i = self.idx[name], let pool = self.pools[name], !pool.isEmpty else { return }
            let s = pool[i]
            s.volume = volume
            if s.isPlaying { s.stop() }
            s.play()
            i = (i + 1) % pool.count
            self.idx[name] = i
        }
    }

    /// 开始新局时的 "Ready Go" 提示音
    func playReady() { play("sfx_ready", volume: 0.9) }

    func handle(_ event: TetrisEngine.SfxEvent) {
        switch event {
        case .move:        play("sfx_move", volume: 0.5)
        case .rotate:      play("sfx_rotate", volume: 0.8)
        case .lock, .drop: play("sfx_lock", volume: 0.8)
        case .clear:       play("sfx_clear", volume: 1.0)
        case .gameOver:    play("sfx_over", volume: 1.0)
        }
    }
}
