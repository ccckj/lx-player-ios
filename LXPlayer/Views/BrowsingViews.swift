import SwiftUI

// MARK: - 歌手页

struct ArtistView: View {
    /// 网易云歌手 ID（非网易云歌曲传 nil，按歌手名查找）
    let artistId: String?
    let artistName: String

    @State private var info: ArtistInfo?
    @State private var hotSongs: [Song] = []
    @State private var albums: [AlbumInfo] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CoverImage(url: info?.cover, size: 88, cornerRadius: 44)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(info?.name ?? artistName)
                            .font(.title3.weight(.bold))
                        if let brief = info?.brief, !brief.isEmpty {
                            Text(brief)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                }
                .listRowSeparator(.hidden)
                if !hotSongs.isEmpty {
                    PlayAllButton(songs: hotSongs)
                        .listRowSeparator(.hidden)
                }
            }
            if isLoading {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else if let errorText {
                Section {
                    EmptyStateView(icon: "exclamationmark.triangle",
                                   title: "加载失败", message: errorText)
                }
            } else {
                if !albums.isEmpty {
                    Section("专辑") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 12) {
                                ForEach(albums) { album in
                                    NavigationLink {
                                        AlbumView(album: album)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            CoverImage(url: album.cover, size: 110,
                                                       cornerRadius: 10)
                                            Text(album.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .frame(width: 110, alignment: .leading)
                                            if let year = album.yearText {
                                                Text(year)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowSeparator(.hidden)
                    }
                }
                Section("热门歌曲") {
                    ForEach(Array(hotSongs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song, queue: hotSongs, showIndex: index + 1)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(info?.name ?? artistName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            var id = artistId
            if id == nil {
                id = await SearchService.searchArtistId(name: artistName)
            }
            guard let id else {
                errorText = "未找到歌手信息"
                isLoading = false
                return
            }
            let (fetchedInfo, songs) = try await SearchService.fetchArtist(id: id)
            info = fetchedInfo
            hotSongs = songs
            albums = (try? await SearchService.fetchArtistAlbums(id: id)) ?? []
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 专辑页

struct AlbumView: View {
    let album: AlbumInfo
    @State private var info: AlbumInfo?
    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CoverImage(url: (info ?? album).cover, size: 88, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 6) {
                        Text((info ?? album).name)
                            .font(.title3.weight(.bold))
                        if let year = (info ?? album).yearText {
                            Text(year)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(songs.count) 首歌曲")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                PlayAllButton(songs: songs)
                    .listRowSeparator(.hidden)
            }
            Section {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let errorText {
                    EmptyStateView(icon: "exclamationmark.triangle",
                                   title: "加载失败", message: errorText)
                } else {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song, queue: songs, showIndex: index + 1)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(album.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            let (fetched, fetchedSongs) = try await SearchService.fetchAlbum(id: album.id)
            info = fetched
            songs = fetchedSongs
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 歌单广场

struct PlaylistSquareView: View {
    @State private var categories: [String] = []
    @State private var selected = "华语"
    @State private var playlists: [RemotePlaylist] = []
    @State private var isLoading = false
    @State private var page = 1
    @State private var canLoadMore = false

    private let columns = [GridItem(.flexible(), spacing: 14),
                           GridItem(.flexible(), spacing: 14),
                           GridItem(.flexible(), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { category in
                        Button {
                            selected = category
                            Task { await load(reset: true) }
                        } label: {
                            Text(category)
                                .font(.subheadline.weight(
                                    selected == category ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(selected == category
                                                ? Color.red : Color(.systemGray6),
                                            in: Capsule())
                                .foregroundStyle(selected == category
                                                 ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            ScrollView {
                if isLoading && playlists.isEmpty {
                    ProgressView().padding(.vertical, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(playlists) { playlist in
                            NavigationLink {
                                RemotePlaylistView(playlist: playlist)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    CoverImage(url: playlist.cover, size: 110,
                                               cornerRadius: 10)
                                    Text(playlist.name)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(width: 110, height: 32, alignment: .topLeading)
                                    if let count = playlist.playCountText {
                                        Text("\(count) 次播放")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    if canLoadMore {
                        Button {
                            Task { await load(reset: false) }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                Text("加载更多").foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 16)
                    }
                }
            }
            .refreshable { await load(reset: true) }
        }
        .navigationTitle("歌单广场")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if categories.isEmpty {
                categories = (try? await SearchService.fetchPlaylistCategories())
                    ?? ["华语", "流行", "摇滚", "民谣", "电子", "欧美", "日语", "韩语"]
                await load(reset: true)
            }
        }
    }

    private func load(reset: Bool) async {
        if reset { page = 1 }
        isLoading = true
        let fetched = (try? await SearchService.fetchPlaylists(
            category: selected, page: page)) ?? []
        if reset {
            playlists = fetched
        } else {
            let existing = Set(playlists.map { $0.id })
            playlists.append(contentsOf: fetched.filter { !existing.contains($0.id) })
        }
        canLoadMore = fetched.count >= 30
        page += 1
        isLoading = false
    }
}

// MARK: - 评论区

struct CommentsView: View {
    let song: Song
    @Environment(\.dismiss) private var dismiss
    @State private var total = 0
    @State private var hot: [SongComment] = []
    @State private var latest: [SongComment] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                } else if let errorText {
                    EmptyStateView(icon: "exclamationmark.triangle",
                                   title: "评论加载失败", message: errorText)
                        .listRowSeparator(.hidden)
                } else {
                    if !hot.isEmpty {
                        Section("精彩评论") {
                            ForEach(hot) { comment in
                                CommentRow(comment: comment)
                            }
                        }
                    }
                    Section("最新评论") {
                        ForEach(latest) { comment in
                            CommentRow(comment: comment)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(total > 0 ? "评论 \(total)" : "评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        guard song.platform == .wy else {
            errorText = "评论仅支持网易云歌曲"
            return
        }
        isLoading = true
        errorText = nil
        do {
            let result = try await SearchService.fetchComments(songId: song.songmid)
            total = result.total
            hot = result.hot
            latest = result.latest
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}

struct CommentRow: View {
    let comment: SongComment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CoverImage(url: comment.avatarURL.flatMap { URL(string: $0) },
                       size: 36, cornerRadius: 18)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(comment.nickname)
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Label("\(comment.likedCount)", systemImage: "hand.thumbsup")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(comment.content)
                    .font(.body)
                if !comment.timeText.isEmpty {
                    Text(comment.timeText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
