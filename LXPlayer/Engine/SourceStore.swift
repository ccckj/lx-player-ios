import Foundation

/// 音源脚本的导入 / 管理 / 解析调度。
/// 脚本原文存 Application Support/Sources/<uuid>.js，索引存 sources.json。
@MainActor
final class SourceStore: ObservableObject {

    @Published private(set) var sources: [LXSourceScript] = []
    @Published private(set) var statusText: [UUID: String] = [:]
    @Published private(set) var isLoading = false

    private var engines: [UUID: LXSourceEngine] = [:]

    private var directory: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LXPlayer/Sources", isDirectory: true)
    }

    private var indexURL: URL { directory.appendingPathComponent("sources.json") }

    init() {
        loadIndex()
    }

    var enabledSources: [LXSourceScript] { sources.filter { $0.enabled } }

    var hasEnabledSource: Bool { !enabledSources.isEmpty }

    // MARK: - 加载与持久化

    private func loadIndex() {
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([LXSourceScript].self, from: data)
        else { return }
        sources = decoded
    }

    private func saveIndex() {
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(sources) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func scriptText(for source: LXSourceScript) -> String? {
        let url = directory.appendingPathComponent(source.fileName)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// 启动时初始化所有已启用音源（串行，避免同时跑多个脚本）
    func initializeEnabledSources() async {
        isLoading = true
        defer { isLoading = false }
        for source in enabledSources {
            _ = try? await engine(for: source)
        }
    }

    private func engine(for source: LXSourceScript) async throws -> LXSourceEngine {
        if let cached = engines[source.id] { return cached }
        guard let text = scriptText(for: source) else {
            throw LXError.scriptInitFailed("脚本文件丢失")
        }
        statusText[source.id] = "初始化中…"
        let metadata = ScriptMetadata.parse(text)
        let engine = LXSourceEngine(script: text, metadata: metadata)
        do {
            let declared = try await engine.initialize()
            engines[source.id] = engine
            statusText[source.id] = "已就绪"
            if let index = sources.firstIndex(where: { $0.id == source.id }) {
                sources[index].declared = declared
                if let alert = engine.updateAlertMessage, !alert.isEmpty {
                    sources[index].lastMessage = alert
                }
                saveIndex()
            }
            return engine
        } catch {
            statusText[source.id] = "初始化失败"
            throw error
        }
    }

    // MARK: - 导入

    /// 从脚本原文导入：先真实初始化验证，成功才落盘
    @discardableResult
    func importScript(text: String, fallbackName: String) async throws -> LXSourceScript {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LXError.message("脚本内容为空")
        }
        guard trimmed.utf8.count <= 5 * 1024 * 1024 else {
            throw LXError.message("脚本超过 5MB 上限")
        }
        var metadata = ScriptMetadata.parse(trimmed)
        if metadata.name.isEmpty { metadata.name = fallbackName }

        let engine = LXSourceEngine(script: trimmed, metadata: metadata)
        let declared = try await engine.initialize()

        let id = UUID()
        let fileName = "\(id.uuidString).js"
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        try trimmed.write(
            to: directory.appendingPathComponent(fileName),
            atomically: true, encoding: .utf8)

        var source = LXSourceScript(
            id: id,
            name: metadata.name,
            version: metadata.version,
            author: metadata.author,
            description: metadata.description,
            homepage: metadata.homepage,
            fileName: fileName,
            enabled: true,
            declared: declared
        )
        if let alert = engine.updateAlertMessage, !alert.isEmpty {
            source.lastMessage = alert
        }
        sources.append(source)
        engines[id] = engine
        statusText[id] = "已就绪"
        saveIndex()
        return source
    }

    /// 从 HTTPS 链接导入
    @discardableResult
    func importFromURL(_ urlString: String) async throws -> LXSourceScript {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https" else {
            throw LXError.message("请输入有效的 HTTPS 脚本直链")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw LXError.network("下载脚本失败（HTTP \(http.statusCode)）")
        }
        guard data.count <= 5 * 1024 * 1024 else {
            throw LXError.message("脚本超过 5MB 上限")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw LXError.message("脚本不是 UTF-8 文本")
        }
        let fallback = url.deletingPathExtension().lastPathComponent
        return try await importScript(
            text: text, fallbackName: fallback.isEmpty ? "未命名音源" : fallback)
    }

    // MARK: - 管理

    func setEnabled(_ source: LXSourceScript, enabled: Bool) {
        guard let index = sources.firstIndex(where: { $0.id == source.id }) else { return }
        sources[index].enabled = enabled
        saveIndex()
        if enabled {
            Task { _ = try? await engine(for: sources[index]) }
        } else {
            engines[source.id] = nil
            statusText[source.id] = "已停用"
        }
    }

    func delete(_ source: LXSourceScript) {
        sources.removeAll { $0.id == source.id }
        engines[source.id] = nil
        statusText[source.id] = nil
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(source.fileName))
        saveIndex()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        sources.move(fromOffsets: offsets, toOffset: destination)
        saveIndex()
    }

    /// 测试解析：重新初始化脚本；若提供了样本歌曲，再真实取一次链验证
    func test(_ source: LXSourceScript, sampleSong: Song?) async throws -> String {
        engines[source.id] = nil
        statusText[source.id] = "测试中…"
        let engine = try await engine(for: source)
        var lines = ["初始化成功",
                     "支持平台：\(engine.declared.map { $0.platform.displayName }.joined(separator: "、"))"]
        let qualities = Set(engine.declared.flatMap { $0.qualities }).sorted()
        lines.append("声明音质：\(qualities.map { $0.badge }.joined(separator: " · "))")
        if let sampleSong,
           let declared = engine.declared.first(where: { $0.platform == sampleSong.platform }) {
            let quality = declared.qualities.sorted().first ?? .k128
            let url = try await engine.resolveMusicURL(song: sampleSong, quality: quality)
            lines.append("样本取链成功（\(sampleSong.name) / \(quality.badge)）")
            lines.append("直链域名：\(url.host ?? "-")")
        } else {
            lines.append("（暂无该平台样本歌曲，未做取链测试；播放任意歌曲即可验证）")
        }
        statusText[source.id] = "已就绪"
        return lines.joined(separator: "\n")
    }

    // MARK: - 解析调度

    struct ResolvedURL {
        var url: URL
        var quality: Quality
        var sourceId: UUID
        var sourceName: String
    }

    /// 按音源顺序逐个尝试：每个音源内按偏好音质逐级降级；
    /// excluding 中的音源跳过（播放失败换源重试时用）。
    func resolve(
        song: Song, preferredQuality: Quality, excluding: Set<UUID> = []
    ) async throws -> ResolvedURL {
        let candidates = enabledSources.filter { !excluding.contains($0.id) }
        guard !enabledSources.isEmpty else { throw LXError.noSourceEnabled }
        let supporting = candidates.filter {
            $0.declaredSource(for: song.platform) != nil
        }
        guard !supporting.isEmpty else {
            if excluding.isEmpty { throw LXError.noSourceSupports(song.platform) }
            throw LXError.resolveFailed("所有音源都已尝试")
        }

        var lastError: Error = LXError.resolveFailed("未知错误")
        for source in supporting {
            guard let declared = source.declaredSource(for: song.platform) else { continue }
            // 尝试音质 = 偏好降级链 ∩ 脚本声明 ∩ 曲目存在档位（曲目信息不完整时放宽）
            var attemptQualities = preferredQuality.downgradeChain
                .filter { declared.qualities.contains($0) }
            if attemptQualities.isEmpty {
                attemptQualities = declared.qualities.sorted()
            }
            let songFiltered = attemptQualities.filter { song.qualities.contains($0) }
            if !songFiltered.isEmpty { attemptQualities = songFiltered }

            do {
                let engine = try await engine(for: source)
                for quality in attemptQualities {
                    do {
                        let url = try await engine.resolveMusicURL(
                            song: song, quality: quality)
                        return ResolvedURL(
                            url: url, quality: quality,
                            sourceId: source.id, sourceName: source.name)
                    } catch {
                        lastError = error
                    }
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}
