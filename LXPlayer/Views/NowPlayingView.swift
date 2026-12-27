import SwiftUI
import AVKit
import MediaPlayer

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var sheet: NPSheet?
    @State private var volume: Float = AVAudioSession.sharedInstance().outputVolume
    @AppStorage("lyricFontScale") private var lyricFontScale: Double = 1.0
    @State private var posterImage: Image?
    @State private var showPoster = false
    @State private var showVolume = false
    @State private var showAirPlay = false
    @State private var showMore = false

    enum NPSheet: Identifiable {
        case artist, album, comments
        var id: Int { hashValue }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let song = player.currentSong {
                    content(song: song)
                } else {
                    EmptyStateView(icon: "music.note", title: "未在播放")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                }
                ToolbarItem(placement: .principal) {
                    if let song = player.currentSong {
                        VStack(spacing: 0) {
                            Text(song.platform.displayName)
                                .font(.caption.weight(.semibold))
                            if let source = player.currentSourceName {
                                Text(source)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showMore = true
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
            .sheet(isPresented: $showQueue) {
                QueueView()
            }
            .sheet(isPresented: $showAirPlay) {
                VStack(spacing: 16) {
                    Text("选择投放设备")
                        .font(.headline)
                    AirPlayButton()
                        .frame(width: 60, height: 60)
                    Text("点上方图标选择 AirPlay 设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 32)
                .presentationDetents([.height(200)])
            }
            .sheet(isPresented: $showMore) {
                if let song = player.currentSong {
                    MoreActionsView(
                        song: song,
                        onArtist: { showMore = false; sheet = .artist },
                        onAlbum: { showMore = false; sheet = .album },
                        onComments: { showMore = false; sheet = .comments },
                        onAirPlay: { showMore = false; showAirPlay = true },
                        onPoster: { showMore = false; makePoster(song: song) })
                }
            }
            .sheet(item: $sheet) { item in
                if let song = player.currentSong {
                    switch item {
                    case .artist:
                        NavigationStack {
                            ArtistView(
                                artistId: song.platform == .wy ? song.artistId : nil,
                                artistName: song.singer)
                        }
                    case .album:
                        NavigationStack {
                            AlbumView(album: AlbumInfo(
                                id: song.albumId ?? "", name: song.albumName,
                                coverURL: song.coverURL, publishTime: nil))
                        }
                    case .comments:
                        CommentsView(song: song)
                    }
                }
            }
            .sheet(isPresented: $showPoster) {
                if let posterImage {
                    VStack(spacing: 16) {
                        posterImage
                            .resizable()
                            .scaledToFit()
                            .cornerRadius(16)
                            .padding(.horizontal, 24)
                        ShareLink(item: posterImage,
                                  preview: SharePreview("歌词海报", image: posterImage)) {
                            Label("分享海报", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    }
                    .padding(.vertical, 24)
                    .presentationDetents([.large])
                }
            }
            .background { blurredBackground }
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var blurredBackground: some View {
        if let cover = player.currentSong?.cover {
            AsyncImage(url: cover) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color(.systemBackground)
            }
            .blur(radius: 60)
            .overlay(Color(.systemBackground).opacity(0.55))
            .ignoresSafeArea()
        }
    }

    private func shareText(song: Song) -> String {
        var text = "《\(song.name)》- \(song.singer)"
        if song.platform == .wy {
            text += "\nhttps://music.163.com/song?id=\(song.songmid)"
        }
        return text
    }

    @MainActor
    private func makePoster(song: Song) {
        let lines = player.lyrics
        let index = player.currentLyricIndex
        var lyricLines: [String] = []
        if lines.indices.contains(index) {
            let start = max(0, index - 1)
            let end = min(lines.count - 1, index + 2)
            lyricLines = Array(lines[start...end]).map { $0.text }
        }
        let poster = LyricPosterView(song: song, lyricLines: lyricLines)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            posterImage = Image(uiImage: uiImage)
            showPoster = true
        }
    }

    private func content(song: Song) -> some View {
        VStack(spacing: 18) {
            if showLyrics {
                lyricsView
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.3)) { showLyrics = false }
                    }
            } else {
                Spacer(minLength: 8)
                VinylView(cover: song.cover, isPlaying: player.isPlaying)
                    .onTapGesture(count: 2) {
                        player.togglePlayPause()
                    }
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.3)) { showLyrics = true }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 40)
                            .onEnded { value in
                                if value.translation.width < -40 {
                                    player.next()
                                } else if value.translation.width > 40 {
                                    player.previous()
                                }
                            })
                if let lyric = player.currentLyricText, !lyric.isEmpty {
                    Text(lyric)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .animation(.easeInOut(duration: 0.3),
                                   value: player.currentLyricIndex)
                }
                Spacer(minLength: 8)
            }

            // 歌名 / 歌手 / 收藏
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Button {
                            sheet = .artist
                        } label: {
                            Text(song.singer)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        if song.platform == .wy, song.albumId != nil,
                           !song.albumName.isEmpty {
                            Text("·")
                                .foregroundStyle(.secondary)
                            Button {
                                sheet = .album
                            } label: {
                                Text(song.albumName)
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Spacer()
                Menu {
                    ForEach(Quality.allCases.reversed(), id: \.self) { quality in
                        Button {
                            library.preferredQuality = quality
                            player.reloadCurrent()
                        } label: {
                            if library.preferredQuality == quality {
                                Label(quality.displayName, systemImage: "checkmark")
                            } else {
                                Text(quality.displayName)
                            }
                        }
                    }
                } label: {
                    if let quality = player.currentQuality {
                        Badge(text: quality.badge,
                              highlighted: quality.rank >= Quality.flac.rank)
                    } else {
                        Badge(text: library.preferredQuality.badge)
                    }
                }
                Button {
                    library.toggleFavorite(song)
                } label: {
                    Image(systemName: library.isFavorite(song) ? "heart.fill" : "heart")
                        .font(.title3)
                        .foregroundStyle(library.isFavorite(song) ? Color.red : Color.secondary)
                }
            }

            // 进度
            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubValue : player.currentTime },
                        set: { scrubValue = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if editing {
                            isScrubbing = true
                            scrubValue = player.currentTime
                        } else {
                            player.seek(to: scrubValue)
                            isScrubbing = false
                        }
                    }
                )
                .tint(.red)
                .scaleEffect(isScrubbing ? 1.06 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: isScrubbing)
                .overlay(alignment: .top) {
                    if isScrubbing {
                        Text(formatTime(scrubValue))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .offset(y: -26)
                    }
                }
                HStack {
                    Text(formatTime(isScrubbing ? scrubValue : player.currentTime))
                    Spacer()
                    Text("-\(formatTime(max(0, player.duration - (isScrubbing ? scrubValue : player.currentTime))))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            // 主控制（模式 / 上一首 / 播放 / 下一首 / 队列，五等分居中）
            HStack(spacing: 0) {
                Button {
                    player.cycleMode()
                } label: {
                    Image(systemName: player.mode.iconName)
                        .font(.title3)
                        .foregroundStyle(player.mode != .sequence
                                         ? Color.red : Color.secondary)
                }
                .frame(maxWidth: .infinity)
                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 34))
                }
                .frame(maxWidth: .infinity)
                Button {
                    player.togglePlayPause()
                } label: {
                    if player.isLoading {
                        ProgressView()
                            .controlSize(.large)
                            .frame(width: 64, height: 64)
                    } else {
                        Image(systemName: player.isPlaying
                              ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity)
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 34))
                }
                .frame(maxWidth: .infinity)
                Button {
                    showQueue = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(.primary)

            if let error = player.errorMessage {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button("重试") {
                        player.errorMessage = nil
                        player.reloadCurrent()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                }
                .padding(10)
                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
            }

        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .onReceive(AVAudioSession.sharedInstance()
            .publisher(for: \.outputVolume)) { newVolume in
            volume = newVolume
        }
    }

    private var volumeIcon: String {
        if volume == 0 { return "speaker.slash" }
        if volume < 0.34 { return "speaker.wave.1" }
        if volume < 0.67 { return "speaker.wave.2" }
        return "speaker.wave.3"
    }

    private var sleepLabel: String {
        guard let end = player.sleepTimerEnd else { return "定时" }
        let minutes = max(1, Int(end.timeIntervalSinceNow / 60) + 1)
        return "\(minutes) 分钟"
    }

    private func rateText(_ rate: Float) -> String {
        rate == 1.0 ? "1.0x" : String(format: "%.2gx", rate)
    }

    private func downloadIcon(song: Song) -> String {
        if library.downloadRecord(for: song) != nil {
            return "arrow.down.circle.fill"
        }
        return downloads.isDownloading(song) ? "arrow.down.circle.dotted" : "arrow.down.circle"
    }

    private func downloadLabel(song: Song) -> String {
        if library.downloadRecord(for: song) != nil { return "已下载" }
        if downloads.isDownloading(song) {
            let percent = Int((downloads.progress[song.id] ?? 0) * 100)
            return "\(percent)%"
        }
        return "下载"
    }

    private func controlButton(
        icon: String, label: String, active: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            controlLabel(icon: icon, label: label, active: active)
        }
        .buttonStyle(.plain)
    }

    private func controlLabel(icon: String, label: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.body)
            Text(label)
                .font(.caption2)
        }
        .foregroundStyle(active ? Color.red : Color.secondary)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: 歌词

    private var lyricsView: some View {
        Group {
            if player.lyrics.isEmpty {
                EmptyStateView(icon: "quote.bubble", title: "暂无歌词",
                               message: "该平台未返回歌词")
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Menu {
                            ForEach([0.85, 1.0, 1.15, 1.3], id: \.self) { scale in
                                Button {
                                    lyricFontScale = scale
                                } label: {
                                    if lyricFontScale == scale {
                                        Label("\(Int(scale * 100))%",
                                              systemImage: "checkmark")
                                    } else {
                                        Text("\(Int(scale * 100))%")
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "textformat.size")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 4)
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(player.lyrics.enumerated()),
                                    id: \.element.id) { index, line in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.text)
                                        .font(.system(
                                            size: (index == player.currentLyricIndex
                                                   ? 20 : 17) * lyricFontScale,
                                            weight: index == player.currentLyricIndex
                                                ? .bold : .regular))
                                        .foregroundStyle(
                                            index == player.currentLyricIndex
                                                ? Color.primary : Color.secondary)
                                    if let translation = line.translation,
                                       !translation.isEmpty {
                                        Text(translation)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                                .onTapGesture {
                                    player.seek(to: line.time)
                                }
                            }
                        }
                        .padding(.vertical, 60)
                    }
                    .onChange(of: player.currentLyricIndex) { _, newIndex in
                        guard newIndex >= 0 else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                }
                }
            }
        }
    }
}

// MARK: - 播放队列

struct QueueView: View {
    @EnvironmentObject private var player: PlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("播放队列 · \(player.queue.count) 首") {
                    ForEach(Array(player.queue.enumerated()),
                            id: \.offset) { index, song in
                        HStack(spacing: 10) {
                            if index == player.currentIndex {
                                Image(systemName: player.isPlaying
                                      ? "speaker.wave.2.fill" : "pause.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .frame(width: 20)
                            } else {
                                Text("\(index + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                            }
                            CoverImage(url: song.cover, size: 40, cornerRadius: 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name)
                                    .lineLimit(1)
                                    .foregroundStyle(
                                        index == player.currentIndex
                                            ? Color.red : Color.primary)
                                Text(song.singer)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(song.platform.shortName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            player.playAt(index: index)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets.sorted(by: >) {
                            player.removeFromQueue(at: index)
                        }
                    }
                }
            }
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}


// MARK: - 黑胶唱片（网易云式 CD 机：唱片旋转 + 唱针，暂停停转）

struct VinylView: View {
    let cover: URL?
    let isPlaying: Bool
    @State private var rotation: Double = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // 唱片
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.22), Color.black,
                                     Color(white: 0.16), Color.black],
                            center: .center, startRadius: 60, endRadius: 150))
                    .frame(width: 300, height: 300)
                // 纹路
                ForEach([268, 238, 208], id: \.self) { diameter in
                    Circle()
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                        .frame(width: CGFloat(diameter), height: CGFloat(diameter))
                }
                // 封面圆标
                AsyncImage(url: cover) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        ZStack {
                            Color(.systemGray4)
                            Image(systemName: "music.note")
                                .foregroundStyle(.secondary)
                                .font(.system(size: 44))
                        }
                    }
                }
                .frame(width: 190, height: 190)
                .clipShape(Circle())
                // 中心孔
                Circle()
                    .fill(Color(.systemBackground))
                    .frame(width: 22, height: 22)
                Circle()
                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 1)
                    .frame(width: 22, height: 22)
            }
            .rotationEffect(.degrees(rotation))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
            .scaleEffect(isPlaying ? 1 : 0.96)
            .animation(.easeInOut(duration: 0.35), value: isPlaying)
            .onAppear { startRotation() }
            .onChange(of: isPlaying) { _, playing in
                if playing { startRotation() }
            }

            // 唱针
            TonearmView(isPlaying: isPlaying)
                .offset(x: 6, y: -18)
        }
        .frame(width: 320, height: 320)
    }

    private func startRotation() {
        // 一圈 20 秒，匀速无限转；暂停时动画在当前角度停住
        withAnimation(.linear(duration: 20).repeatForever(autoreverses: false)) {
            rotation += 360
        }
    }
}

struct TonearmView: View {
    let isPlaying: Bool

    var body: some View {
        ZStack(alignment: .top) {
            // 唱臂
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.55)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 7, height: 118)
                .offset(y: 14)
            // 针头
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(white: 0.3))
                .frame(width: 16, height: 26)
                .offset(y: 124)
            // 转轴底座
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.9), Color(white: 0.6)],
                                     center: .center, startRadius: 2, endRadius: 18))
                .frame(width: 36, height: 36)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            Circle()
                .fill(Color(white: 0.35))
                .frame(width: 10, height: 10)
                .offset(y: 13)
        }
        .frame(width: 40, height: 160)
        // 播放落针（转入唱片），暂停抬针
        .rotationEffect(.degrees(isPlaying ? 24 : 2), anchor: .top)
        .animation(.easeInOut(duration: 0.6), value: isPlaying)
    }
}


// MARK: - AirPlay / 音量

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .secondaryLabel
        view.activeTintColor = .systemRed
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

extension MPVolumeView {
    static func setVolume(_ volume: Float) {
        let volumeView = MPVolumeView()
        if let slider = volumeView.subviews.first(
            where: { $0 is UISlider }) as? UISlider {
            slider.value = volume
        }
    }
}

// MARK: - 歌词海报

struct LyricPosterView: View {
    let song: Song
    let lyricLines: [String]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.12), Color(white: 0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 18) {
                CoverImage(url: song.cover, size: 120, cornerRadius: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    Text(song.singer)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                if lyricLines.isEmpty {
                    Text("暂无歌词")
                        .foregroundStyle(.white.opacity(0.6))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(lyricLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                    }
                }
                Spacer()
                Text("LXPlayer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: 360, height: 480)
    }
}

// MARK: - 更多操作（底部弹出列表，替代工具栏 Menu 避免播放中重绘闪烁）

struct MoreActionsView: View {
    let song: Song
    var onArtist: () -> Void
    var onAlbum: () -> Void
    var onComments: () -> Void
    var onAirPlay: () -> Void
    var onPoster: () -> Void

    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        CoverImage(url: song.cover, size: 48, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.name).font(.headline).lineLimit(1)
                            Text(song.singer)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Section {
                    if !song.singer.isEmpty {
                        actionRow("歌手：\(song.singer)", icon: "person", action: onArtist)
                    }
                    if song.platform == .wy, song.albumId != nil {
                        actionRow("专辑：\(song.albumName)", icon: "square.stack",
                                  action: onAlbum)
                    }
                    if song.platform == .wy {
                        actionRow("评论", icon: "text.bubble", action: onComments)
                    }
                    if !library.playlists.isEmpty {
                        Menu {
                            ForEach(library.playlists) { playlist in
                                Button(playlist.name) {
                                    library.add(song, to: playlist)
                                    dismiss()
                                }
                            }
                        } label: {
                            Label("添加到歌单", systemImage: "text.badge.plus")
                                .foregroundStyle(.primary)
                        }
                    }
                    Button {
                        if library.downloadRecord(for: song) == nil,
                           !downloads.isDownloading(song) {
                            downloads.download(song: song)
                        }
                        dismiss()
                    } label: {
                        Label(downloadLabel, systemImage: downloadIcon)
                            .foregroundStyle(.primary)
                    }
                    .disabled(library.downloadRecord(for: song) != nil
                              || downloads.isDownloading(song))
                    actionRow("投放", icon: "airplayaudio", action: onAirPlay)
                }
                Section {
                    Menu {
                        ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                            Button {
                                player.setRate(rate)
                            } label: {
                                if player.rate == rate {
                                    Label(rateText(rate), systemImage: "checkmark")
                                } else {
                                    Text(rateText(rate))
                                }
                            }
                        }
                    } label: {
                        Label("倍速 \(rateText(player.rate))",
                              systemImage: "gauge.with.dots.needle.50percent")
                            .foregroundStyle(.primary)
                    }
                    Menu {
                        Button("关闭") { player.setSleepTimer(minutes: nil) }
                        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                            Button("\(minutes) 分钟后停止") {
                                player.setSleepTimer(minutes: minutes)
                            }
                        }
                    } label: {
                        Label(sleepText, systemImage: "moon.zzz")
                            .foregroundStyle(.primary)
                    }
                }
                Section {
                    ShareLink(item: shareText) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .foregroundStyle(.primary)
                    }
                    actionRow("歌词海报", icon: "photo", action: onPoster)
                }
            }
            .navigationTitle("更多")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func actionRow(_ title: String, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .foregroundStyle(.primary)
        }
    }

    private var shareText: String {
        var text = "《\(song.name)》- \(song.singer)"
        if song.platform == .wy {
            text += "\nhttps://music.163.com/song?id=\(song.songmid)"
        }
        return text
    }

    private var sleepText: String {
        guard let end = player.sleepTimerEnd else { return "定时关闭" }
        let minutes = max(1, Int(end.timeIntervalSinceNow / 60) + 1)
        return "定时关闭（\(minutes) 分钟）"
    }

    private func rateText(_ rate: Float) -> String {
        rate == 1.0 ? "1.0x" : String(format: "%.2gx", rate)
    }

    private var downloadIcon: String {
        if library.downloadRecord(for: song) != nil {
            return "arrow.down.circle.fill"
        }
        return downloads.isDownloading(song)
            ? "arrow.down.circle.dotted" : "arrow.down.circle"
    }

    private var downloadLabel: String {
        if library.downloadRecord(for: song) != nil { return "已下载" }
        if downloads.isDownloading(song) {
            let percent = Int((downloads.progress[song.id] ?? 0) * 100)
            return "下载中 \(percent)%"
        }
        return "下载"
    }
}
