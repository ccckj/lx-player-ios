import SwiftUI

struct DiscoverView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var library: LibraryStore
    @State private var data = SearchService.DiscoverData()
    @State private var isLoading = false
    @State private var loadFailed = false

    private let categories = ["华语流行", "欧美流行", "日语", "韩语", "民谣", "电子", "说唱", "轻音乐"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !sourceStore.hasEnabledSource {
                        sourceBanner
                    }

                    if isLoading && data.hotSongs.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    } else if loadFailed && data.hotSongs.isEmpty {
                        EmptyStateView(
                            icon: "wifi.exclamationmark",
                            title: "发现页加载失败",
                            message: "排行榜接口暂时不可用，下拉刷新重试；搜索功能不受影响")
                    } else {
                        if !data.recommended.isEmpty {
                            recommendedSection
                        }
                        chartSection
                        if !data.hotSongs.isEmpty {
                            hotSongsSection
                        }
                    }

                    categorySection

                    if !library.recent.isEmpty {
                        recentSection
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("发现")
            .refreshable { await load() }
            .task {
                if data.hotSongs.isEmpty { await load() }
            }
        }
    }

    private var sourceBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("尚未导入音源")
                    .font(.body.weight(.semibold))
                Text("播放需要洛雪音源脚本：到「我的 → 音源管理」导入 .js 文件或链接")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color.red.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("推荐歌单")
                    .font(.title3.weight(.bold))
                Spacer()
                NavigationLink {
                    PlaylistSquareView()
                } label: {
                    HStack(spacing: 2) {
                        Text("歌单广场")
                        Image(systemName: "chevron.right")
                            .font(.caption)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.red)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(data.recommended) { playlist in
                        NavigationLink {
                            RemotePlaylistView(playlist: playlist)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverImage(url: playlist.cover, size: 150, cornerRadius: 12)
                                Text(playlist.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(height: 40, alignment: .topLeading)
                                if let count = playlist.playCountText {
                                    Text("\(count) 次播放")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("排行榜")
                .font(.title3.weight(.bold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(data.charts.isEmpty ? SearchService.charts : data.charts) { chart in
                        NavigationLink {
                            RemotePlaylistView(playlist: chart)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                CoverImage(url: chart.cover, size: 120, cornerRadius: 12)
                                Text(chart.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 120, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var hotSongsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("热歌榜")
                    .font(.title3.weight(.bold))
                Spacer()
                PlayAllButton(songs: data.hotSongs)
                    .frame(width: 120)
            }
            .padding(.bottom, 8)
            ForEach(Array(data.hotSongs.enumerated()), id: \.element.id) { index, song in
                SongRow(song: song, queue: data.hotSongs, showIndex: index + 1)
                    .padding(.vertical, 5)
                if index < data.hotSongs.count - 1 {
                    Divider().padding(.leading, 96)
                }
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("分类")
                .font(.title3.weight(.bold))
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10
            ) {
                ForEach(categories, id: \.self) { category in
                    NavigationLink {
                        CategorySongsView(keyword: category)
                    } label: {
                        Text(category)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemBackground),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("最近播放")
                .font(.title3.weight(.bold))
                .padding(.bottom, 8)
            ForEach(Array(library.recent.prefix(10).enumerated()), id: \.element.id) { index, song in
                SongRow(song: song, queue: library.recent)
                    .padding(.vertical, 5)
                if index < min(library.recent.count, 10) - 1 {
                    Divider().padding(.leading, 60)
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        let result = await SearchService.discover()
        data = result
        loadFailed = result.hotSongs.isEmpty && result.recommended.isEmpty
        isLoading = false
    }
}

// MARK: - 远程歌单详情（推荐歌单 / 排行榜）

struct RemotePlaylistView: View {
    let playlist: RemotePlaylist
    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CoverImage(url: playlist.cover, size: 88, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(playlist.name)
                            .font(.title3.weight(.bold))
                        if let count = playlist.playCountText {
                            Text("\(count) 次播放")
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
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        SongRow(song: song, queue: songs, showIndex: index + 1)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            songs = try await SearchService.fetchPlaylistSongs(id: playlist.id)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - 分类歌曲（按关键词跨平台搜索网易云）

struct CategorySongsView: View {
    let keyword: String
    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                PlayAllButton(songs: songs)
                    .listRowSeparator(.hidden)
            }
            Section {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let errorText {
                    EmptyStateView(icon: "exclamationmark.triangle",
                                   title: "加载失败", message: errorText)
                } else if songs.isEmpty {
                    EmptyStateView(icon: "music.note", title: "暂无歌曲")
                } else {
                    ForEach(songs) { song in
                        SongRow(song: song, queue: songs)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(keyword)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            songs = try await SearchService.search(keyword: keyword, platform: .wy)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}
