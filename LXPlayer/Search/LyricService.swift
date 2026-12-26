import Foundation

/// 按平台取歌词并解析 LRC。网易云 / QQ 带翻译合并；酷我 / 酷狗 / 咪咕取原文。
enum LyricService {

    static func lyrics(for song: Song) async -> [LyricLine] {
        do {
            switch song.platform {
            case .wy: return try await netEaseLyrics(song)
            case .tx: return try await qqLyrics(song)
            case .kw: return try await kuwoLyrics(song)
            case .kg: return try await kugouLyrics(song)
            case .mg: return try await miguLyrics(song)
            }
        } catch {
            return []
        }
    }

    // MARK: 各平台

    private static func netEaseLyrics(_ song: Song) async throws -> [LyricLine] {
        let json = try await HTTPClient.getJSON(
            "https://music.163.com/api/song/lyric",
            query: ["id": song.songmid, "lv": "1", "kv": "1", "tv": "-1"],
            headers: ["Referer": "https://music.163.com/"]
        )
        let original = json.dict("lrc")?.str("lyric") ?? ""
        let translation = json.dict("tlyric")?.str("lyric")
        return parseLRC(original, translation: translation)
    }

    private static func qqLyrics(_ song: Song) async throws -> [LyricLine] {
        let json = try await HTTPClient.getJSON(
            "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg",
            query: [
                "songmid": song.songmid,
                "g_tk": "5381",
                "format": "json",
                "inCharset": "utf8",
                "outCharset": "utf-8",
                "nobase64": "1",
            ],
            headers: ["Referer": "https://y.qq.com/portal/player.html"]
        )
        let original = decodeMaybeBase64(json.str("lyric") ?? "")
        let translation = json.str("trans").map(decodeMaybeBase64)
        return parseLRC(original, translation: translation)
    }

    private static func kuwoLyrics(_ song: Song) async throws -> [LyricLine] {
        let json = try await HTTPClient.getJSON(
            "https://m.kuwo.cn/newh5/singles/songinfoandlrc",
            query: ["musicId": song.songmid, "httpsStatus": "1"],
            headers: ["Referer": "https://m.kuwo.cn/"]
        )
        let list = json.dict("data")?.array("lrclist") ?? []
        return list.compactMap { item in
            guard let timeString = item.str("time"),
                  let time = Double(timeString),
                  let text = item.str("lineLyric"),
                  !text.isEmpty
            else { return nil }
            return LyricLine(time: time, text: text, translation: nil)
        }.sorted { $0.time < $1.time }
    }

    private static func kugouLyrics(_ song: Song) async throws -> [LyricLine] {
        guard let hash = song.hash else { return [] }
        let search = try await HTTPClient.getJSON(
            "https://lyrics.kugou.com/search",
            query: [
                "ver": "1",
                "man": "yes",
                "client": "mobi",
                "keyword": "\(song.name) \(song.singer)",
                "duration": "\((song.duration ?? 0) * 1000)",
                "hash": hash,
            ]
        )
        guard let candidate = search.array("candidates").first,
              let id = candidate.str("id"),
              let accessKey = candidate.str("accesskey")
        else { return [] }
        let download = try await HTTPClient.getJSON(
            "https://lyrics.kugou.com/download",
            query: [
                "ver": "1",
                "client": "pc",
                "id": id,
                "accesskey": accessKey,
                "fmt": "lrc",
                "charset": "utf8",
            ]
        )
        guard let content = download.str("content"),
              let data = Data(base64Encoded: content),
              let text = String(data: data, encoding: .utf8)
        else { return [] }
        return parseLRC(text, translation: nil)
    }

    private static func miguLyrics(_ song: Song) async throws -> [LyricLine] {
        guard let lrcUrl = song.lrcUrl, !lrcUrl.isEmpty else { return [] }
        let data = try await HTTPClient.getData(lrcUrl)
        let text = String(data: data, encoding: .utf8) ?? ""
        return parseLRC(text, translation: nil)
    }

    // MARK: LRC 解析

    static func parseLRC(_ lrc: String, translation: String?) -> [LyricLine] {
        var translationMap: [Int: String] = [:]
        if let translation {
            for line in parseRaw(translation) {
                translationMap[Int((line.time * 100).rounded())] = line.text
            }
        }
        return parseRaw(lrc).map { line in
            var merged = line
            merged.translation = translationMap[Int((line.time * 100).rounded())]
            return merged
        }
    }

    private static func parseRaw(_ lrc: String) -> [LyricLine] {
        var result: [LyricLine] = []
        // [mm:ss.xx] / [mm:ss] / 一行多个时间标签
        let pattern = "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let matches = regex.matches(
                in: rawLine, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }
            let textStart = matches.last!.range.location + matches.last!.range.length
            let text = nsLine.substring(from: textStart)
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for match in matches {
                let minutes = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
                var fraction: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let digits = nsLine.substring(with: match.range(at: 3))
                    fraction = (Double(digits) ?? 0) / pow(10, Double(digits.count))
                }
                result.append(LyricLine(
                    time: minutes * 60 + seconds + fraction,
                    text: text,
                    translation: nil
                ))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private static func decodeMaybeBase64(_ string: String) -> String {
        if string.contains("[") { return string }
        if let data = Data(base64Encoded: string),
           let decoded = String(data: data, encoding: .utf8),
           decoded.contains("[") {
            return decoded
        }
        return string
    }
}
