import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.dismiss) private var dismiss

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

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
                        showQueue = true
                    } label: {
                        Image(systemName: "list.bullet")
                    }
                }
            }
            .sheet(isPresented: $showQueue) {
                QueueView()
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func content(song: Song) -> some View {
        VStack(spacing: 18) {
            if showLyrics {
                lyricsView
                    .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 8)
                CoverImage(url: song.cover, size: 300, cornerRadius: 12)
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
                    .scaleEffect(player.isPlaying ? 1 : 0.94)
                    .animation(.easeInOut(duration: 0.35), value: player.isPlaying)
                Spacer(minLength: 8)
            }

            // 歌名 / 歌手 / 收藏
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.title3.weight(.bold))
                        .lineLimit(1)
                    Text(song.singer)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let quality = player.currentQuality {
                    Badge(text: quality.badge, highlighted: quality.rank >= Quality.flac.rank)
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
                HStack {
                    Text(formatTime(isScrubbing ? scrubValue : player.currentTime))
                    Spacer()
                    Text("-\(formatTime(max(0, player.duration - (isScrubbing ? scrubValue : player.currentTime))))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            // 主控制
            HStack(spacing: 44) {
                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 34))
                }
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
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 34))
                }
            }
            .foregroundStyle(.primary)

            // 次级控制
            HStack(spacing: 0) {
                controlButton(
                    icon: player.mode.iconName,
                    label: player.mode.displayName,
                    active: player.mode != .sequence
                ) {
                    player.cycleMode()
                }
                controlButton(
                    icon: showLyrics ? "quote.bubble.fill" : "quote.bubble",
                    label: "歌词",
                    active: showLyrics
                ) {
                    withAnimation { showLyrics.toggle() }
                }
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
                    controlLabel(icon: "gauge.with.dots.needle.50percent",
                                 label: rateText(player.rate),
                                 active: player.rate != 1.0)
                }
                Menu {
                    Button("关闭") { player.setSleepTimer(minutes: nil) }
                    ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                        Button("\(minutes) 分钟后停止") {
                            player.setSleepTimer(minutes: minutes)
                        }
                    }
                } label: {
                    controlLabel(icon: "moon.zzz",
                                 label: player.sleepTimerEnd == nil ? "定时" : "定时中",
                                 active: player.sleepTimerEnd != nil)
                }
                controlButton(
                    icon: downloadIcon(song: song),
                    label: downloadLabel(song: song),
                    active: library.downloadRecord(for: song) != nil
                ) {
                    if library.downloadRecord(for: song) == nil {
                        downloads.download(song: song)
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
    }

    private func rateText(_ rate: Float) -> String {
        rate == 1.0 ? "1.0x" : String(format: "%.2gx", rate)
    }

    private func downloadIcon(song: Song) -> String {
        if library.downloadRecord(for: song) != nil {
            return "arrow.down.circle.fill"
        }
        return downloads.isDownloading(song) ? "arrow.down.circle" : "arrow.down.circle"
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
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(player.lyrics.enumerated()),
                                    id: \.element.id) { index, line in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.text)
                                        .font(index == player.currentLyricIndex
                                              ? .title3.weight(.bold) : .body)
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
