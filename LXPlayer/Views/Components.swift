import SwiftUI

// MARK: - 封面

struct CoverImage: View {
    let url: URL?
    var size: CGFloat = 48
    var cornerRadius: CGFloat = 6

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                ZStack {
                    Color(.systemGray5)
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                        .font(.system(size: size * 0.4))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - 徽章

struct Badge: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                highlighted ? Color.red.opacity(0.12) : Color(.systemGray6),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .foregroundStyle(highlighted ? Color.red : Color.secondary)
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    let song: Song
    var queue: [Song] = []
    var showIndex: Int?
    var showPlatform: Bool = false

    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager
    @State private var sheet: SongSheet?

    enum SongSheet: Identifiable {
        case artist, album, comments
        var id: Int { hashValue }
    }

    private var isCurrent: Bool { player.currentSong?.id == song.id }

    var body: some View {
        Button {
            player.play(song: song, in: queue.isEmpty ? [song] : queue)
        } label: {
            HStack(spacing: 12) {
                if let showIndex {
                    Text("\(showIndex)")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                }
                CoverImage(url: song.cover, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(song.name)
                            .font(.body)
                            .foregroundStyle(isCurrent ? Color.red : Color.primary)
                            .lineLimit(1)
                        if isCurrent {
                            Image(systemName: player.isPlaying
                                  ? "speaker.wave.2.fill" : "pause.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    Text((showPlatform ? "[\(song.platform.displayName)] " : "")
                         + (song.singer.isEmpty ? song.albumName
                            : "\(song.singer) · \(song.albumName)"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        Badge(text: song.platform.shortName)
                        if let best = song.bestQuality, best.rank >= Quality.k320.rank {
                            Badge(text: best.badge, highlighted: best.rank >= Quality.flac.rank)
                        }
                    }
                    HStack(spacing: 4) {
                        if library.downloadRecord(for: song) != nil {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(song.durationText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(item: $sheet) { item in
            switch item {
            case .artist:
                NavigationStack {
                    ArtistView(artistId: song.platform == .wy ? song.artistId : nil,
                               artistName: song.singer)
                }
            case .album:
                NavigationStack {
                    AlbumView(album: AlbumInfo(id: song.albumId ?? "",
                                               name: song.albumName,
                                               coverURL: song.coverURL,
                                               publishTime: nil))
                }
            case .comments:
                CommentsView(song: song)
            }
        }
        .contextMenu {
            Button {
                library.toggleFavorite(song)
            } label: {
                Label(library.isFavorite(song) ? "取消喜欢" : "喜欢",
                      systemImage: library.isFavorite(song) ? "heart.slash" : "heart")
            }
            if !library.playlists.isEmpty {
                Menu {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) {
                            library.add(song, to: playlist)
                        }
                    }
                } label: {
                    Label("添加到歌单", systemImage: "text.badge.plus")
                }
            }
            if library.downloadRecord(for: song) == nil {
                Button {
                    downloads.download(song: song)
                } label: {
                    Label(downloads.isDownloading(song) ? "下载中…" : "下载",
                          systemImage: "arrow.down.circle")
                }
                .disabled(downloads.isDownloading(song))
            }
            if !song.singer.isEmpty {
                Button {
                    sheet = .artist
                } label: {
                    Label("歌手：\(song.singer)", systemImage: "person")
                }
            }
            if song.platform == .wy, let albumId = song.albumId {
                Button {
                    sheet = .album
                } label: {
                    Label("专辑：\(song.albumName)", systemImage: "square.stack")
                }
                .disabled(albumId.isEmpty)
            }
            if song.platform == .wy {
                Button {
                    sheet = .comments
                } label: {
                    Label("评论", systemImage: "text.bubble")
                }
            }
            Button {
                player.play(song: song, in: queue.isEmpty ? [song] : queue)
            } label: {
                Label("播放", systemImage: "play.fill")
            }
        }
    }
}

// MARK: - 空状态

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 32)
    }
}

// MARK: - 播放全部按钮

struct PlayAllButton: View {
    let songs: [Song]
    @EnvironmentObject private var player: PlayerManager

    var body: some View {
        Button {
            player.playQueue(songs)
        } label: {
            Label("播放全部", systemImage: "play.fill")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.red, in: RoundedRectangle(
                    cornerRadius: 10, style: .continuous))
                .foregroundStyle(.white)
        }
        .disabled(songs.isEmpty)
        .opacity(songs.isEmpty ? 0.4 : 1)
    }
}

func formatTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}
