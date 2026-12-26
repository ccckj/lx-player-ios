import Foundation

/// 五大平台公开搜索接口适配，统一输出 Song 模型。
/// 注意：这些是各平台 web 端公开接口，可能随平台调整而失效；
/// 失效时对应平台搜索会报错提示，不影响其他平台与已导入音源取链。
enum SearchService {

    static func search(keyword: String, platform: Platform, page: Int = 1) async throws -> [Song] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        do {
            switch platform {
            case .wy: return try await searchNetEase(trimmed, page: page)
            case .tx: return try await searchQQ(trimmed, page: page)
            case .kw: return try await searchKuwo(trimmed, page: page)
            case .kg: return try await searchKugou(trimmed, page: page)
            case .mg: return try await searchMigu(trimmed, page: page)
            }
        } catch let error as LXError {
            if case .searchFailed = error { throw error }
            throw LXError.searchFailed(platform, error.localizedDescription)
        } catch {
            throw LXError.searchFailed(platform, error.localizedDescription)
        }
    }

    // MARK: - 网易云 wy

    private static func searchNetEase(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.postFormJSON(
            "https://music.163.com/api/cloudsearch/pc",
            form: [
                "s": keyword,
                "type": "1",
                "offset": "\((page - 1) * 30)",
                "limit": "30",
                "total": "true",
            ],
            headers: ["Referer": "https://music.163.com/"]
        )
        let songs = json.dict("result")?.array("songs") ?? []
        return songs.compactMap { parseNetEaseSong($0) }
    }

    static func parseNetEaseSong(_ item: [String: Any]) -> Song? {
        guard let id = item.int64("id"), let name = item.str("name") else { return nil }
        let artists = item.array("ar").compactMap { $0.str("name") }
        let legacyArtists = item.array("artists").compactMap { $0.str("name") }
        let album = item.dict("al") ?? item.dict("album") ?? [:]
        let durationMs = item.int("dt") ?? item.int("duration") ?? 0

        var qualities: [Quality] = [.k128]
        if let privilege = item.dict("privilege") {
            let maxBr = privilege.int("maxbr") ?? 0
            if maxBr >= 320_000 { qualities.append(.k320) }
            if maxBr >= 999_000 { qualities.append(.flac) }
            let level = privilege.str("maxBrLevel") ?? ""
            if level == "hires" || level == "jyeffect" || level == "sky" {
                if !qualities.contains(.flac) { qualities.append(.flac) }
                qualities.append(.flac24bit)
            }
        } else {
            qualities = [.k128, .k320, .flac]
        }

        return Song(
            songmid: "\(id)",
            platform: .wy,
            name: HTTPClient.stripHTML(name),
            singer: (artists.isEmpty ? legacyArtists : artists).joined(separator: "、"),
            albumName: album.str("name") ?? "",
            albumId: album.int64("id").map { "\($0)" },
            coverURL: album.str("picUrl") ?? album.str("blurPicUrl"),
            duration: durationMs > 0 ? durationMs / 1000 : nil,
            qualities: Array(Set(qualities)).sorted()
        )
    }

    // MARK: - QQ音乐 tx

    private static func searchQQ(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://c.y.qq.com/soso/fcgi-bin/client_search_cp",
            query: [
                "ct": "24",
                "qqmusic_ver": "1298",
                "new_json": "1",
                "remoteplace": "txt.yqq.song",
                "t": "0",
                "aggr": "1",
                "cr": "1",
                "catZhida": "1",
                "lossless": "0",
                "flag_qc": "0",
                "p": "\(page)",
                "n": "30",
                "w": keyword,
                "g_tk": "5381",
                "loginUin": "0",
                "hostUin": "0",
                "format": "json",
                "inCharset": "utf8",
                "outCharset": "utf-8",
                "notice": "0",
                "platform": "yqq.json",
                "needNewCode": "0",
            ],
            headers: ["Referer": "https://y.qq.com/"]
        )
        let list = json.dict("data")?.dict("song")?.array("list") ?? []
        return list.compactMap { item in
            guard let mid = item.str("mid"), let name = item.str("name") else { return nil }
            let singers = item.array("singer").compactMap { $0.str("name") }
            let album = item.dict("album") ?? [:]
            let file = item.dict("file") ?? [:]
            var qualities: [Quality] = []
            if (file.int("size_128mp3") ?? 0) > 0 { qualities.append(.k128) }
            if (file.int("size_320mp3") ?? 0) > 0 { qualities.append(.k320) }
            if (file.int("size_flac") ?? 0) > 0 { qualities.append(.flac) }
            if (file.int("size_hires") ?? 0) > 0 { qualities.append(.flac24bit) }
            if qualities.isEmpty { qualities = [.k128] }
            let albumMid = album.str("mid")
            let cover = albumMid.map {
                "https://y.qq.com/music/photo_new/T002R300x300M000\($0).jpg"
            }
            return Song(
                songmid: mid,
                platform: .tx,
                name: HTTPClient.stripHTML(name),
                singer: singers.joined(separator: "、"),
                albumName: album.str("name") ?? "",
                albumId: album.int64("id").map { "\($0)" },
                coverURL: cover,
                duration: item.int("interval"),
                qualities: qualities,
                strMediaMid: file.str("media_mid"),
                songIdNumeric: item.int64("id"),
                albumMid: albumMid
            )
        }
    }

    // MARK: - 酷我 kw

    private static func searchKuwo(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://search.kuwo.cn/r.s",
            query: [
                "client": "kt",
                "all": keyword,
                "pn": "\(page - 1)",
                "rn": "30",
                "uid": "794762570",
                "ver": "kwplayer_ar_9.2.2.1",
                "vipver": "1",
                "show_copyright_off": "1",
                "newver": "1",
                "ft": "music",
                "cluster": "0",
                "strategy": "2012",
                "encoding": "utf8",
                "rformat": "json",
                "vermerge": "1",
                "mobi": "1",
                "issubtitle": "1",
            ]
        )
        let list = json.array("abslist")
        return list.compactMap { item in
            let rid = item.str("MUSICRID") ?? item.str("DC_TARGETID") ?? ""
            let songmid = rid.replacingOccurrences(of: "MUSIC_", with: "")
            guard !songmid.isEmpty, let name = item.str("SONGNAME") else { return nil }

            var qualities: [Quality] = []
            if let minfo = item.str("N_MINFO") {
                // 形如 level:ff,bitrate:4000,format:flac,size:...;level:p,bitrate:128,...
                for part in minfo.components(separatedBy: ";") {
                    if part.contains("bitrate:4000") { qualities.append(.flac24bit) }
                    else if part.contains("bitrate:2000") { qualities.append(.flac) }
                    else if part.contains("bitrate:320") { qualities.append(.k320) }
                    else if part.contains("bitrate:128") { qualities.append(.k128) }
                }
            }
            if qualities.isEmpty { qualities = [.k128, .k320] }

            var cover: String?
            if let short = item.str("web_albumpic_short") {
                cover = "https://img1.kuwo.cn/star/albumcover/\(short)"
            } else if let pic = item.str("albumpic") {
                cover = pic
            }

            return Song(
                songmid: songmid,
                platform: .kw,
                name: HTTPClient.stripHTML(name),
                singer: HTTPClient.stripHTML(item.str("ARTIST") ?? ""),
                albumName: HTTPClient.stripHTML(item.str("ALBUM") ?? ""),
                albumId: item.str("ALBUMID"),
                coverURL: cover,
                duration: item.int("DURATION"),
                qualities: Array(Set(qualities)).sorted()
            )
        }
    }

    // MARK: - 酷狗 kg

    private static func searchKugou(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://songsearch.kugou.com/song_search_v2",
            query: [
                "keyword": keyword,
                "page": "\(page)",
                "pagesize": "30",
                "userid": "-1",
                "clientver": "",
                "platform": "WebFilter",
                "tag": "em",
                "filter": "2",
                "iscorrection": "1",
                "privilege_filter": "0",
            ]
        )
        let list = json.dict("data")?.array("lists") ?? []
        return list.compactMap { item in
            guard let hash = item.str("FileHash"),
                  let name = item.str("SongName") else { return nil }
            var qualities: [Quality] = [.k128]
            var qualityHashes: [String: String] = [Quality.k128.rawValue: hash]
            if let hq = item.str("HQFileHash"), !hq.isEmpty, hq != hash {
                qualities.append(.k320)
                qualityHashes[Quality.k320.rawValue] = hq
            }
            if let sq = item.str("SQFileHash"), !sq.isEmpty {
                qualities.append(.flac)
                qualityHashes[Quality.flac.rawValue] = sq
            }
            if let res = item.str("ResFileHash"), !res.isEmpty {
                qualities.append(.flac24bit)
                qualityHashes[Quality.flac24bit.rawValue] = res
            }
            let image = item.str("Image")?
                .replacingOccurrences(of: "{size}", with: "400")
            return Song(
                songmid: item.str("Audioid") ?? hash,
                platform: .kg,
                name: HTTPClient.stripHTML(name),
                singer: HTTPClient.stripHTML(item.str("SingerName") ?? ""),
                albumName: HTTPClient.stripHTML(item.str("AlbumName") ?? ""),
                albumId: item.str("AlbumID"),
                coverURL: image,
                duration: item.int("Duration"),
                qualities: qualities,
                hash: hash,
                albumAudioId: item.str("MixSongID"),
                qualityHashes: qualityHashes
            )
        }
    }

    // MARK: - 咪咕 mg

    private static func searchMigu(_ keyword: String, page: Int) async throws -> [Song] {
        do {
            return try await searchMiguPrimary(keyword, page: page)
        } catch {
            return try await searchMiguFallback(keyword, page: page)
        }
    }

    private static func searchMiguPrimary(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://pd.musicapp.migu.cn/MIGUM3.0/v1.0/content/search_all.do",
            query: [
                "isCorrect": "1",
                "isCopyright": "1",
                "searchSwitch": "{\"song\":1}",
                "pageSize": "30",
                "text": keyword,
                "pageNo": "\(page)",
                "sort": "0",
                "sid": "USS",
            ],
            headers: [
                "channel": "0146951",
                "Referer": "https://music.migu.cn/",
            ]
        )
        let results = json.dict("songResultData")?.array("result") ?? []
        let songs: [Song] = results.compactMap { item in
            guard let songId = item.str("songId"),
                  let name = item.str("name") else { return nil }
            let singers = item.array("singers").compactMap { $0.str("name") }
            var qualities: [Quality] = []
            for format in item.array("rateFormats") {
                switch format.str("formatType") {
                case "PQ": qualities.append(.k128)
                case "HQ": qualities.append(.k320)
                case "SQ": qualities.append(.flac)
                case "ZQ", "ZQ24": qualities.append(.flac24bit)
                default: break
                }
            }
            if qualities.isEmpty { qualities = [.k128] }
            let cover = item.array("imgItems").first?.str("img")
            return Song(
                songmid: songId,
                platform: .mg,
                name: HTTPClient.stripHTML(name),
                singer: singers.joined(separator: "、"),
                albumName: item.str("album") ?? "",
                albumId: item.str("albumId"),
                coverURL: cover,
                duration: nil,
                qualities: Array(Set(qualities)).sorted(),
                copyrightId: item.str("copyrightId"),
                lrcUrl: item.str("lrcUrl"),
                mrcUrl: item.str("mrcUrl"),
                trcUrl: item.str("trcUrl")
            )
        }
        if songs.isEmpty { throw LXError.network("咪咕主接口无结果") }
        return songs
    }

    private static func searchMiguFallback(_ keyword: String, page: Int) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://m.music.migu.cn/migu/remoting/scr_search_tag",
            query: [
                "rows": "30",
                "type": "2",
                "keyword": keyword,
                "pgc": "\(page)",
            ],
            headers: ["Referer": "https://m.music.migu.cn/"]
        )
        let musics = json.array("musics")
        return musics.compactMap { item in
            guard let songId = item.str("songId"),
                  let name = item.str("songName") else { return nil }
            return Song(
                songmid: songId,
                platform: .mg,
                name: HTTPClient.stripHTML(name),
                singer: HTTPClient.stripHTML(item.str("singerName") ?? ""),
                albumName: HTTPClient.stripHTML(item.str("albumName") ?? ""),
                albumId: item.str("albumId"),
                coverURL: item.str("picM") ?? item.str("picL") ?? item.str("cover"),
                duration: nil,
                qualities: [.k128, .k320],
                copyrightId: item.str("copyrightId"),
                lrcUrl: item.str("lrcUrl")
            )
        }
    }

    // MARK: - 发现页数据（网易云推荐歌单 + 排行榜）

    struct DiscoverData {
        var recommended: [RemotePlaylist] = []
        var hotSongs: [Song] = []
    }

    /// 网易云官方排行榜歌单 ID
    static let charts: [RemotePlaylist] = [
        RemotePlaylist(id: "3778678", name: "热歌榜", coverURL: nil, playCount: nil),
        RemotePlaylist(id: "19723756", name: "飙升榜", coverURL: nil, playCount: nil),
        RemotePlaylist(id: "3779629", name: "新歌榜", coverURL: nil, playCount: nil),
        RemotePlaylist(id: "2884035", name: "原创榜", coverURL: nil, playCount: nil),
    ]

    static func discover() async -> DiscoverData {
        var data = DiscoverData()
        async let recommended = fetchRecommendedPlaylists()
        async let hot = fetchPlaylistSongs(id: "3778678")
        data.recommended = (try? await recommended) ?? []
        data.hotSongs = Array(((try? await hot) ?? []).prefix(20))
        return data
    }

    static func fetchRecommendedPlaylists() async throws -> [RemotePlaylist] {
        let json = try await HTTPClient.getJSON(
            "https://music.163.com/api/personalized/playlist",
            query: ["limit": "12"],
            headers: ["Referer": "https://music.163.com/"]
        )
        return json.array("result").compactMap { item in
            guard let id = item.int64("id"), let name = item.str("name") else { return nil }
            return RemotePlaylist(
                id: "\(id)",
                name: name,
                coverURL: item.str("picUrl"),
                playCount: item.int64("playCount")
            )
        }
    }

    static func fetchPlaylistSongs(id: String) async throws -> [Song] {
        let json = try await HTTPClient.getJSON(
            "https://music.163.com/api/playlist/detail",
            query: ["id": id],
            headers: ["Referer": "https://music.163.com/"]
        )
        let tracks = json.dict("result")?.array("tracks") ?? []
        return tracks.compactMap { parseNetEaseSong($0) }
    }
}
