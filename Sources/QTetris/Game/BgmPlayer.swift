import AVFoundation

/// 背景音乐播放器：循环播放原版 QQ 俄罗斯方块 BGM（back1/back2，GM 音色渲染）。
/// 支持开关、曲目切换；切换时若正在播放则无缝换曲。
final class BgmPlayer {
    static let shared = BgmPlayer()

    enum Track: String, CaseIterable {
        case back1 = "bgm_back1"   // 主 BGM ~128s
        case back2 = "bgm_back2"   // 副 BGM ~44s
        var displayName: String { self == .back1 ? "背景音乐 1" : "背景音乐 2" }
    }

    private var player: AVAudioPlayer?
    private(set) var isPlaying = false

    /// 是否启用 BGM（由设置驱动）
    var enabled = true {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { if shouldBePlaying { start() } }
            else { stop() }
        }
    }
    /// 当前曲目（由设置驱动）
    var track: Track = .back1 {
        didSet {
            guard track != oldValue else { return }
            if isPlaying { start() }   // 正在放则换曲重启
        }
    }
    /// 游戏逻辑期望 BGM 是否应处于播放态（如开始游戏时置 true）
    private var shouldBePlaying = false

    private init() {}

    private func makePlayer(for track: Track) -> AVAudioPlayer? {
        for ext in ["m4a", "wav", "mp3"] {
            if let url = Bundle.module.url(forResource: track.rawValue, withExtension: ext),
               let p = try? AVAudioPlayer(contentsOf: url) {
                p.numberOfLoops = -1   // 无限循环
                p.volume = 0.5
                p.prepareToPlay()
                return p
            }
        }
        return nil
    }

    // 当前已加载的曲目，用于判断能否复用 player（避免每次开局都重新解码音频）
    private var loadedTrack: Track?

    /// 开始/重启 BGM 播放
    func start() {
        shouldBePlaying = true
        guard enabled else { return }
        // 曲目未变且 player 已就绪：复用同一实例，仅重置到开头播放，不重新解码
        if let p = player, loadedTrack == track {
            p.currentTime = 0
            p.play()
            isPlaying = p.isPlaying
            return
        }
        player?.stop()
        player = makePlayer(for: track)
        loadedTrack = track
        player?.play()
        isPlaying = player?.isPlaying ?? false
    }

    /// 停止 BGM
    func stop() {
        shouldBePlaying = false
        player?.stop()
        player = nil
        loadedTrack = nil
        isPlaying = false
    }

    /// 暂停（保留播放意图，恢复后接着放）
    func pause() {
        player?.pause()
        isPlaying = false
    }

    /// 恢复（若设置允许且应处于播放态）
    func resume() {
        guard enabled, shouldBePlaying else { return }
        if player == nil { start() }
        else { player?.play(); isPlaying = true }
    }
}
