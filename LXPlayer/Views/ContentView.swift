import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var downloads: DownloadManager
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            DiscoverView()
                .tabItem { Label("发现", systemImage: "house.fill") }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            PlaylistsView()
                .tabItem { Label("歌单", systemImage: "music.note.list") }
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
        }
        .safeAreaInset(edge: .bottom) {
            if player.currentSong != nil {
                MiniPlayerView {
                    showNowPlaying = true
                }
                .padding(.horizontal, 12)
                // iOS 26 悬浮 Tab 栏高度约 64+，播放条抬到其上方避免重叠
                .padding(.bottom, 72)
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .alert("提示", isPresented: Binding(
            get: { player.errorMessage != nil },
            set: { if !$0 { player.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { player.errorMessage = nil }
        } message: {
            Text(player.errorMessage ?? "")
        }
        .alert("下载提示", isPresented: Binding(
            get: { downloads.errorMessage != nil },
            set: { if !$0 { downloads.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { downloads.errorMessage = nil }
        } message: {
            Text(downloads.errorMessage ?? "")
        }
    }
}

// MARK: - 迷你播放条（毛玻璃胶囊，贴合 Tab 栏上方）

struct MiniPlayerView: View {
    var onTap: () -> Void
    @EnvironmentObject private var player: PlayerManager

    var body: some View {
        if let song = player.currentSong {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    CoverImage(url: song.cover, size: 40, cornerRadius: 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(player.currentLyricText ?? song.singer)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if player.isLoading {
                        ProgressView()
                            .frame(width: 36, height: 36)
                    } else {
                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .frame(width: 36, height: 36)
                        }
                    }
                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)

                // 底部进度细线
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.08))
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: geometry.size.width * progressFraction)
                    }
                }
                .frame(height: 2)
            }
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .contentShape(Rectangle())
            .onTapGesture { onTap() }
        }
    }

    private var progressFraction: CGFloat {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, player.currentTime / player.duration))
    }
}
