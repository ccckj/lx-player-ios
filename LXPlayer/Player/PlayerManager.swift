import Foundation
import AVFoundation
import MediaPlayer
import Combine
import UIKit

enum PlayMode: String, CaseIterable {
    case sequence   // 列表循环
    case repeatOne  // 单曲循环
    case shuffle    // 随机

    var displayName: String {
        switch self {
        case .sequence: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var iconName: String {
        switch self {
        case .sequence: return "repeat"
        case .repeatOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    var next: PlayMode {
        switch self {
        case .sequence: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .sequence
        }
    }
}

/// 播放核心：AVPlayer 流式播放音源直链，含队列 / 循环 / 随机 / 倍速 / 定时关闭 /
/// 后台音频 / 锁屏 Now Playing 与远程控制 / 解析与播放失败自动换源降音质。
@MainActor
final class PlayerManager: ObservableObject {

    @Published private(set) var currentSong: Song?
    @Published private(set) var queue: [Song] = []
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var mode: PlayMode = .sequence
    @Published private(set) var rate: Float = 1.0
    @Published private(set) var currentQuality: Quality?
    @Published private(set) var currentSourceName: String?
    @Published private(set) var isLocalPlayback = false
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var currentLyricIndex: Int = -1
    @Published var errorMessage: String?
    @Published private(set) var sleepTimerEnd: Date?

    private let sourceStore: SourceStore
    private let library: LibraryStore
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var itemStatusCancellable: AnyCancellable?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var loadToken = UUID()
    private var failedSourceIds: Set<UUID> = []
    private var retryCount = 0
    private var sleepTask: Task<Void, Never>?
    private var shuffleHistory: [Int] = []

    init(sourceStore: SourceStore, library: LibraryStore) {
        self.sourceStore = sourceStore
        self.library = library
        configureAudioSession()
        configureRemoteCommands()
        addPeriodicTimeObserver()
        observeInterruptions()
        let savedRate = UserDefaults.standard.float(forKey: "playbackRate")
        if savedRate > 0 { rate = savedRate }
    }

    // MARK: - 播放控制

    func play(song: Song, in queue: [Song]) {
        self.queue = queue.isEmpty ? [song] : queue
        currentIndex = self.queue.firstIndex { $0.id == song.id } ?? 0
        shuffleHistory = []
        startCurrent()
    }

    func playQueue(_ songs: [Song], startAt index: Int = 0) {
        guard !songs.isEmpty else { return }
        queue = songs
        currentIndex = min(max(index, 0), songs.count - 1)
        shuffleHistory = []
        startCurrent()
    }

    func playAt(index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        startCurrent()
    }

    func togglePlayPause() {
        guard currentSong != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.rate = rate
            isPlaying = true
        }
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        switch mode {
        case .repeatOne, .sequence:
            currentIndex = (currentIndex + 1) % queue.count
        case .shuffle:
            shuffleHistory.append(currentIndex)
            currentIndex = randomIndex(excluding: currentIndex)
        }
        startCurrent()
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        switch mode {
        case .repeatOne, .sequence:
            currentIndex = (currentIndex - 1 + queue.count) % queue.count
        case .shuffle:
            currentIndex = shuffleHistory.popLast() ?? randomIndex(excluding: currentIndex)
        }
        startCurrent()
    }

    /// 以当前偏好音质重新加载当前歌曲（播放页切音质 / 失败重试）
    func reloadCurrent() {
        guard currentSong != nil else { return }
        let resumeTime = currentTime
        startCurrent()
        if resumeTime > 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.seek(to: resumeTime)
            }
        }
    }

    func seek(to time: TimeInterval) {
        let target = CMTime(seconds: max(0, time), preferredTimescale: 600)
        player.seek(to: target) { [weak self] _ in
            Task { @MainActor in
                self?.currentTime = time
                self?.updateLyricIndex()
                self?.updateNowPlaying()
            }
        }
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        UserDefaults.standard.set(newRate, forKey: "playbackRate")
        if isPlaying { player.rate = newRate }
        updateNowPlaying()
    }

    func cycleMode() {
        mode = mode.next
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
        if index < currentIndex {
            currentIndex -= 1
        } else if index == currentIndex {
            if queue.isEmpty {
                stop()
            } else {
                currentIndex = min(currentIndex, queue.count - 1)
                startCurrent()
            }
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        currentSong = nil
        currentIndex = -1
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - 定时关闭

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let minutes, minutes > 0 else {
            sleepTimerEnd = nil
            return
        }
        sleepTimerEnd = Date().addingTimeInterval(TimeInterval(minutes * 60))
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.player.pause()
                self?.isPlaying = false
                self?.sleepTimerEnd = nil
                self?.updateNowPlaying()
            }
        }
    }

    // MARK: - 加载与重试

    private func startCurrent() {
        guard queue.indices.contains(currentIndex) else { return }
        let song = queue[currentIndex]
        currentSong = song
        failedSourceIds = []
        retryCount = 0
        currentTime = 0
        duration = TimeInterval(song.duration ?? 0)
        lyrics = []
        currentLyricIndex = -1
        library.addRecent(song)
        load(song: song)
        Task { [weak self] in
            let lines = await LyricService.lyrics(for: song)
            await MainActor.run {
                guard let self, self.currentSong?.id == song.id else { return }
                self.lyrics = lines
                self.updateLyricIndex()
            }
        }
    }

    private func load(song: Song) {
        let token = UUID()
        loadToken = token
        isLoading = true
        errorMessage = nil

        // 已下载的歌曲直接本地播放
        if let localURL = library.localFileURL(for: song) {
            isLocalPlayback = true
            currentSourceName = "本地下载"
            currentQuality = library.downloadRecord(for: song)?.quality
            startPlayback(url: localURL, song: song, token: token)
            return
        }
        isLocalPlayback = false

        Task { [weak self] in
            guard let self else { return }
            do {
                let resolved = try await self.sourceStore.resolve(
                    song: song,
                    preferredQuality: self.library.preferredQuality,
                    excluding: self.failedSourceIds
                )
                guard self.loadToken == token, self.currentSong?.id == song.id else { return }
                self.currentQuality = resolved.quality
                self.currentSourceName = resolved.sourceName
                self.pendingSourceId = resolved.sourceId
                self.startPlayback(url: resolved.url, song: song, token: token)
            } catch {
                guard self.loadToken == token else { return }
                self.isLoading = false
                self.isPlaying = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private var pendingSourceId: UUID?

    private func startPlayback(url: URL, song: Song, token: UUID) {
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        observeItem(item, song: song, token: token)
        player.rate = rate
        isPlaying = true
        updateNowPlaying()
        loadArtwork(for: song)
    }

    private func observeItem(_ item: AVPlayerItem, song: Song, token: UUID) {
        itemStatusCancellable?.cancel()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }

        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, self.loadToken == token else { return }
                switch status {
                case .readyToPlay:
                    self.isLoading = false
                    let seconds = item.duration.seconds
                    if seconds.isFinite, seconds > 0 {
                        self.duration = seconds
                    }
                    self.updateNowPlaying()
                case .failed:
                    self.handlePlaybackFailure(song: song, token: token,
                                               error: item.error)
                default:
                    break
                }
            }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.loadToken == token else { return }
                if self.mode == .repeatOne {
                    self.seek(to: 0)
                    self.player.rate = self.rate
                    self.isPlaying = true
                } else {
                    self.next()
                }
            }
        }

        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, self.loadToken == token else { return }
                self.handlePlaybackFailure(song: song, token: token, error: error)
            }
        }
    }

    /// 直链播放失败：排除当前音源重新解析（自动换源 / 降音质），最多重试 5 次
    private func handlePlaybackFailure(song: Song, token: UUID, error: Error?) {
        guard loadToken == token, currentSong?.id == song.id else { return }
        if isLocalPlayback {
            isLoading = false
            isPlaying = false
            errorMessage = "本地文件播放失败：\(error?.localizedDescription ?? "文件可能已损坏")"
            return
        }
        retryCount += 1
        if let pendingSourceId {
            failedSourceIds.insert(pendingSourceId)
            self.pendingSourceId = nil
        }
        if retryCount > 5 {
            isLoading = false
            isPlaying = false
            errorMessage = "播放失败，已尝试换源重试：\(error?.localizedDescription ?? "直链不可用")"
            return
        }
        load(song: song)
    }

    private func randomIndex(excluding: Int) -> Int {
        guard queue.count > 1 else { return 0 }
        var index = Int.random(in: 0..<queue.count)
        while index == excluding {
            index = Int.random(in: 0..<queue.count)
        }
        return index
    }

    // MARK: - 进度与歌词

    private func addPeriodicTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval, queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let item = self.player.currentItem {
                    let seconds = item.duration.seconds
                    if seconds.isFinite, seconds > 0 {
                        self.duration = seconds
                    }
                }
                self.updateLyricIndex()
            }
        }
    }

    private func updateLyricIndex() {
        guard !lyrics.isEmpty else {
            currentLyricIndex = -1
            return
        }
        var index = -1
        for (i, line) in lyrics.enumerated() {
            if line.time <= currentTime + 0.2 {
                index = i
            } else {
                break
            }
        }
        if index != currentLyricIndex {
            currentLyricIndex = index
        }
    }

    var currentLyricText: String? {
        guard lyrics.indices.contains(currentLyricIndex) else { return nil }
        return lyrics[currentLyricIndex].text
    }

    // MARK: - 音频会话 / 后台 / 锁屏

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .default, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("音频会话配置失败：\(error)")
        }
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    self.isPlaying = false
                case .ended:
                    let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                    if options.contains(.shouldResume), self.currentSong != nil {
                        try? AVAudioSession.sharedInstance().setActive(true)
                        self.player.rate = self.rate
                        self.isPlaying = true
                    }
                @unknown default:
                    break
                }
                self.updateNowPlaying()
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.currentSong != nil else { return }
                self.player.rate = self.rate
                self.isPlaying = true
                self.updateNowPlaying()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.player.pause()
                self?.isPlaying = false
                self?.updateNowPlaying()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
        center.changePlaybackRateCommand.supportedPlaybackRates =
            [0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map { NSNumber(value: $0) }
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.setRate(event.playbackRate) }
            return .success
        }
    }

    private var artwork: MPMediaItemArtwork?

    private func updateNowPlaying() {
        guard let song = currentSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            MPMediaItemPropertyArtist: song.singer,
            MPMediaItemPropertyAlbumTitle: song.albumName,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func loadArtwork(for song: Song) {
        artwork = nil
        guard let cover = song.cover else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: cover),
                  let image = UIImage(data: data)
            else { return }
            await MainActor.run {
                guard let self, self.currentSong?.id == song.id else { return }
                self.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlaying()
            }
        }
    }
}
