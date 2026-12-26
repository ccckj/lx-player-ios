import Foundation

/// 本地曲库：收藏 / 自建歌单 / 最近播放 / 下载记录，Codable + JSON 文件持久化。
@MainActor
final class LibraryStore: ObservableObject {

    @Published private(set) var favorites: [Song] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var recent: [Song] = []
    @Published private(set) var downloads: [DownloadRecord] = []

    /// 偏好播放音质（UserDefaults）
    @Published var preferredQuality: Quality {
        didSet {
            UserDefaults.standard.set(preferredQuality.rawValue, forKey: "preferredQuality")
        }
    }

    private struct LibraryData: Codable {
        var favorites: [Song] = []
        var playlists: [Playlist] = []
        var recent: [Song] = []
        var downloads: [DownloadRecord] = []
    }

    private var fileURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LXPlayer/library.json")
    }

    /// 下载音频目录（Documents/Downloads，可在文件 App 中看到）
    var downloadsDirectory: URL {
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Downloads", isDirectory: true)
    }

    init() {
        let raw = UserDefaults.standard.string(forKey: "preferredQuality")
        preferredQuality = raw.flatMap { Quality(rawValue: $0) } ?? .flac
        load()
    }

    // MARK: 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(LibraryData.self, from: data)
        else { return }
        favorites = decoded.favorites
        playlists = decoded.playlists
        recent = decoded.recent
        downloads = decoded.downloads
    }

    private func save() {
        let data = LibraryData(
            favorites: favorites, playlists: playlists,
            recent: recent, downloads: downloads)
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(data) {
            try? encoded.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: 收藏

    func isFavorite(_ song: Song) -> Bool {
        favorites.contains { $0.id == song.id }
    }

    func toggleFavorite(_ song: Song) {
        if isFavorite(song) {
            favorites.removeAll { $0.id == song.id }
        } else {
            favorites.insert(song, at: 0)
        }
        save()
    }

    // MARK: 歌单

    @discardableResult
    func createPlaylist(name: String) -> Playlist {
        let playlist = Playlist(name: name)
        playlists.append(playlist)
        save()
        return playlist
    }

    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    func renamePlaylist(_ playlist: Playlist, name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].name = name
        save()
    }

    func add(_ song: Song, to playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        if !playlists[index].songs.contains(where: { $0.id == song.id }) {
            playlists[index].songs.append(song)
            save()
        }
    }

    func removeSong(_ song: Song, from playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].songs.removeAll { $0.id == song.id }
        save()
    }

    func playlist(id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    // MARK: 最近播放

    func addRecent(_ song: Song) {
        recent.removeAll { $0.id == song.id }
        recent.insert(song, at: 0)
        if recent.count > 100 { recent = Array(recent.prefix(100)) }
        save()
    }

    func clearRecent() {
        recent = []
        save()
    }

    // MARK: 下载

    func downloadRecord(for song: Song) -> DownloadRecord? {
        downloads.first { $0.song.id == song.id }
    }

    func localFileURL(for song: Song) -> URL? {
        guard let record = downloadRecord(for: song) else { return nil }
        let url = downloadsDirectory.appendingPathComponent(record.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func addDownload(_ record: DownloadRecord) {
        downloads.removeAll { $0.song.id == record.song.id }
        downloads.insert(record, at: 0)
        save()
    }

    func removeDownload(_ record: DownloadRecord) {
        try? FileManager.default.removeItem(
            at: downloadsDirectory.appendingPathComponent(record.fileName))
        downloads.removeAll { $0.song.id == record.song.id }
        save()
    }

    func clearAllDownloads() {
        for record in downloads {
            try? FileManager.default.removeItem(
                at: downloadsDirectory.appendingPathComponent(record.fileName))
        }
        downloads = []
        save()
    }

    var downloadsTotalSize: Int64 {
        downloads.reduce(0) { $0 + $1.fileSize }
    }

    var downloadsSizeText: String {
        ByteCountFormatter.string(
            fromByteCount: downloadsTotalSize, countStyle: .file)
    }
}
