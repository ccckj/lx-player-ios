import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showCreate = false
    @State private var newPlaylistName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SongListView(title: "我喜欢", songs: library.favorites,
                                     emptyIcon: "heart", emptyTitle: "还没有喜欢的歌曲",
                                     emptyMessage: "在歌曲上长按或播放页点爱心添加")
                    } label: {
                        libraryRow(icon: "heart.fill", color: .red,
                                   title: "我喜欢", count: library.favorites.count)
                    }
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        libraryRow(icon: "arrow.down.circle.fill", color: .blue,
                                   title: "本地下载", count: library.downloads.count)
                    }
                    NavigationLink {
                        SongListView(title: "最近播放", songs: library.recent,
                                     emptyIcon: "clock", emptyTitle: "暂无播放记录",
                                     emptyMessage: nil)
                    } label: {
                        libraryRow(icon: "clock.fill", color: .orange,
                                   title: "最近播放", count: library.recent.count)
                    }
                }

                Section("我的歌单") {
                    if library.playlists.isEmpty {
                        Text("暂无歌单，点右上角 + 新建")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(library.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistId: playlist.id)
                        } label: {
                            HStack(spacing: 12) {
                                CoverImage(url: playlist.songs.first?.cover,
                                           size: 48, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                    Text("\(playlist.songs.count) 首")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            library.deletePlaylist(library.playlists[index])
                        }
                    }
                }
            }
            .navigationTitle("歌单")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newPlaylistName = ""
                        showCreate = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
            }
            .alert("新建歌单", isPresented: $showCreate) {
                TextField("歌单名称", text: $newPlaylistName)
                Button("取消", role: .cancel) {}
                Button("创建") {
                    let name = newPlaylistName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        library.createPlaylist(name: name)
                    }
                }
            }
        }
    }

    private func libraryRow(icon: String, color: Color, title: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title)
            Spacer()
            Text("\(count)")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 通用歌曲列表（我喜欢 / 最近播放）

struct SongListView: View {
    let title: String
    let songs: [Song]
    let emptyIcon: String
    let emptyTitle: String
    let emptyMessage: String?

    var body: some View {
        List {
            if songs.isEmpty {
                EmptyStateView(icon: emptyIcon, title: emptyTitle, message: emptyMessage)
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    PlayAllButton(songs: songs)
                        .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(songs) { song in
                        SongRow(song: song, queue: songs)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
    }
}

// MARK: - 自建歌单详情

struct PlaylistDetailView: View {
    let playlistId: UUID
    @EnvironmentObject private var library: LibraryStore
    @State private var showRename = false
    @State private var renameText = ""

    var body: some View {
        let playlist = library.playlist(id: playlistId)
        List {
            if let playlist {
                if playlist.songs.isEmpty {
                    EmptyStateView(icon: "music.note.list", title: "歌单是空的",
                                   message: "在任意歌曲上长按，选择「添加到歌单」")
                        .listRowSeparator(.hidden)
                } else {
                    Section {
                        PlayAllButton(songs: playlist.songs)
                            .listRowSeparator(.hidden)
                    }
                    Section {
                        ForEach(playlist.songs) { song in
                            SongRow(song: song, queue: playlist.songs)
                        }
                        .onDelete { offsets in
                            for index in offsets {
                                library.removeSong(playlist.songs[index], from: playlist)
                            }
                        }
                    }
                }
            } else {
                EmptyStateView(icon: "exclamationmark.triangle", title: "歌单不存在")
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(playlist?.name ?? "歌单")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        renameText = playlist?.name ?? ""
                        showRename = true
                    } label: {
                        Label("重命名", systemImage: "pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                EditButton()
            }
        }
        .alert("重命名歌单", isPresented: $showRename) {
            TextField("歌单名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = renameText.trimmingCharacters(in: .whitespaces)
                if let playlist, !name.isEmpty {
                    library.renamePlaylist(playlist, name: name)
                }
            }
        }
    }
}

// MARK: - 本地下载

struct DownloadsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        List {
            if library.downloads.isEmpty {
                EmptyStateView(icon: "arrow.down.circle", title: "暂无下载",
                               message: "长按歌曲选择「下载」，下载后可离线播放")
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    PlayAllButton(songs: library.downloads.map { $0.song })
                        .listRowSeparator(.hidden)
                    HStack {
                        Text("共 \(library.downloads.count) 首 · \(library.downloadsSizeText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(library.downloads) { record in
                        VStack(alignment: .leading, spacing: 2) {
                            SongRow(song: record.song,
                                    queue: library.downloads.map { $0.song })
                            HStack(spacing: 6) {
                                Badge(text: record.quality.badge)
                                Text(ByteCountFormatter.string(
                                    fromByteCount: record.fileSize, countStyle: .file))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 60)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            library.removeDownload(library.downloads[index])
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("本地下载")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
    }
}
