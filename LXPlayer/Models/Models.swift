import Foundation

// MARK: - 平台

/// 洛雪音源协议中的平台标识：wy 网易云 / tx QQ音乐 / kw 酷我 / kg 酷狗 / mg 咪咕
enum Platform: String, Codable, CaseIterable, Identifiable, Hashable {
    case wy, tx, kw, kg, mg

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wy: return "网易云"
        case .tx: return "QQ音乐"
        case .kw: return "酷我"
        case .kg: return "酷狗"
        case .mg: return "咪咕"
        }
    }

    var shortName: String {
        switch self {
        case .wy: return "网易"
        case .tx: return "QQ"
        case .kw: return "酷我"
        case .kg: return "酷狗"
        case .mg: return "咪咕"
        }
    }
}

// MARK: - 音质

/// 洛雪自定义源协议只允许这四档音质
enum Quality: String, Codable, CaseIterable, Identifiable, Hashable, Comparable {
    case k128 = "128k"
    case k320 = "320k"
    case flac = "flac"
    case flac24bit = "flac24bit"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .k128: return "标准 128K"
        case .k320: return "高品质 320K"
        case .flac: return "无损 FLAC"
        case .flac24bit: return "Hi-Res 24bit"
        }
    }

    var badge: String {
        switch self {
        case .k128: return "128K"
        case .k320: return "320K"
        case .flac: return "FLAC"
        case .flac24bit: return "Hi-Res"
        }
    }

    /// 数值越大音质越高
    var rank: Int {
        switch self {
        case .k128: return 0
        case .k320: return 1
        case .flac: return 2
        case .flac24bit: return 3
        }
    }

    static func < (lhs: Quality, rhs: Quality) -> Bool { lhs.rank < rhs.rank }

    /// 从当前音质开始逐级降级的尝试顺序（包含自身）
    var downgradeChain: [Quality] {
        Quality.allCases.filter { $0.rank <= rank }.sorted { $0.rank > $1.rank }
    }
}

// MARK: - 歌曲

struct Song: Codable, Identifiable, Hashable {
    /// 平台内主 ID（洛雪 musicInfo.songmid）
    var songmid: String
    var platform: Platform
    var name: String
    var singer: String
    var albumName: String
    var albumId: String?
    var artistId: String?
    var coverURL: String?
    /// 时长（秒），未知为 nil
    var duration: Int?
    /// 该曲目在平台上存在的音质档位（搜索接口返回，可能不完整）
    var qualities: [Quality]

    // 平台专属标识（洛雪脚本取链时需要，见协议 musicInfo 旧形状）
    var hash: String?            // kg: FileHash
    var albumAudioId: String?    // kg: MixSongID
    var qualityHashes: [String: String]? // kg: 各音质对应的 hash
    var strMediaMid: String?     // tx: file.media_mid
    var songIdNumeric: Int64?    // tx: 数字 song id
    var albumMid: String?        // tx
    var copyrightId: String?     // mg
    var lrcUrl: String?          // mg
    var mrcUrl: String?          // mg
    var trcUrl: String?          // mg

    var id: String {
        if platform == .kg, let hash { return "\(songmid)_\(hash)" }
        return "\(platform.rawValue)_\(songmid)"
    }

    var cover: URL? {
        guard let coverURL, !coverURL.isEmpty else { return nil }
        return URL(string: coverURL)
    }

    /// 洛雪 interval 格式 mm:ss
    var interval: String? {
        guard let duration, duration > 0 else { return nil }
        return String(format: "%02d:%02d", duration / 60, duration % 60)
    }

    var durationText: String { interval ?? "--:--" }

    var bestQuality: Quality? { qualities.max() }

    /// 组装传给音源脚本的 musicInfo（洛雪旧形状，脚本按此取字段）
    func lxMusicInfo() -> [String: Any] {
        var types: [[String: Any]] = []
        var typeMap: [String: Any] = [:]
        for q in qualities {
            var entry: [String: Any] = ["type": q.rawValue, "size": NSNull()]
            if let h = qualityHashes?[q.rawValue] { entry["hash"] = h }
            types.append(entry)
            var mapEntry: [String: Any] = ["size": NSNull()]
            if let h = qualityHashes?[q.rawValue] { mapEntry["hash"] = h }
            typeMap[q.rawValue] = mapEntry
        }
        var info: [String: Any] = [
            "name": name,
            "singer": singer,
            "source": platform.rawValue,
            "songmid": songmid,
            "interval": interval ?? NSNull(),
            "albumName": albumName,
            "img": coverURL ?? "",
            "typeUrl": [String: Any](),
            "types": types,
            "_types": typeMap,
        ]
        if let albumId { info["albumId"] = albumId }
        if let hash { info["hash"] = hash }
        if let albumAudioId { info["albumAudioId"] = albumAudioId }
        if let strMediaMid { info["strMediaMid"] = strMediaMid }
        if let albumMid { info["albumMid"] = albumMid }
        if let songIdNumeric { info["songId"] = songIdNumeric }
        if let copyrightId { info["copyrightId"] = copyrightId }
        if let lrcUrl { info["lrcUrl"] = lrcUrl }
        if let mrcUrl { info["mrcUrl"] = mrcUrl }
        if let trcUrl { info["trcUrl"] = trcUrl }
        return info
    }
}

// MARK: - 歌单 / 下载 / 歌词

struct Playlist: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var songs: [Song] = []
    var createdAt: Date = Date()
}

struct DownloadRecord: Codable, Identifiable, Hashable {
    var song: Song
    var fileName: String
    var quality: Quality
    var fileSize: Int64
    var downloadedAt: Date = Date()

    var id: String { song.id }
}

struct LyricLine: Identifiable, Hashable {
    var time: TimeInterval
    var text: String
    var translation: String?

    var id: String { "\(time)-\(text)" }
}

/// 发现页远程歌单（网易云推荐歌单 / 排行榜）
struct RemotePlaylist: Identifiable, Hashable {
    var id: String
    var name: String
    var coverURL: String?
    var playCount: Int64?

    var cover: URL? {
        guard let coverURL, !coverURL.isEmpty else { return nil }
        return URL(string: coverURL)
    }

    var playCountText: String? {
        guard let playCount, playCount > 0 else { return nil }
        if playCount >= 100_000_000 {
            return String(format: "%.1f亿", Double(playCount) / 100_000_000)
        }
        if playCount >= 10_000 {
            return String(format: "%.1f万", Double(playCount) / 10_000)
        }
        return "\(playCount)"
    }
}

// MARK: - 音源脚本

/// 脚本在 inited 中声明的单个平台能力
struct DeclaredSource: Codable, Hashable {
    var platform: Platform
    var name: String
    var actions: [String]
    var qualities: [Quality]
}

/// 已导入的音源脚本元数据（脚本原文存沙盒文件，这里只存索引）
struct LXSourceScript: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var version: String
    var author: String
    var description: String
    var homepage: String
    var fileName: String
    var enabled: Bool = true
    var importedAt: Date = Date()
    var declared: [DeclaredSource] = []
    var lastMessage: String?

    var platformSummary: String {
        declared.map { $0.platform.shortName }.joined(separator: " / ")
    }

    var qualitySummary: String {
        let all = Set(declared.flatMap { $0.qualities })
        return all.sorted().map { $0.badge }.joined(separator: " · ")
    }

    func declaredSource(for platform: Platform) -> DeclaredSource? {
        declared.first { $0.platform == platform }
    }
}

/// 脚本头部注释元信息
struct ScriptMetadata {
    var name: String = ""
    var description: String = ""
    var version: String = ""
    var author: String = ""
    var homepage: String = ""

    /// 解析脚本开头的 /** ... */ 注释块中的 @name/@version/@author 等
    static func parse(_ script: String) -> ScriptMetadata {
        var meta = ScriptMetadata()
        let head = String(script.prefix(8192))
        guard let start = head.range(of: "/**"),
              let end = head.range(of: "*/", range: start.upperBound..<head.endIndex)
        else { return meta }
        let block = String(head[start.upperBound..<end.lowerBound])
        for rawLine in block.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: " *\t"))
            guard line.hasPrefix("@") else { continue }
            let parts = line.dropFirst().split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).lowercased()
            let value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "name": meta.name = String(value.prefix(64))
            case "description", "desc": meta.description = String(value.prefix(256))
            case "version": meta.version = String(value.prefix(64))
            case "author": meta.author = String(value.prefix(128))
            case "homepage": meta.homepage = String(value.prefix(1024))
            default: break
            }
        }
        return meta
    }
}

// MARK: - 通用错误

enum LXError: LocalizedError {
    case message(String)
    case noSourceEnabled
    case noSourceSupports(Platform)
    case resolveFailed(String)
    case scriptInitFailed(String)
    case timeout
    case network(String)
    case searchFailed(Platform, String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .noSourceEnabled:
            return "尚未导入并启用音源脚本，请到「我的 → 音源管理」导入 .js 音源"
        case .noSourceSupports(let p):
            return "已启用的音源都不支持\(p.displayName)平台"
        case .resolveFailed(let m): return "解析播放链接失败：\(m)"
        case .scriptInitFailed(let m): return "音源脚本初始化失败：\(m)"
        case .timeout: return "音源脚本响应超时"
        case .network(let m): return "网络错误：\(m)"
        case .searchFailed(let p, let m): return "\(p.displayName)搜索失败：\(m)"
        }
    }
}
