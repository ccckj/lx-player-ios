import Foundation
import Combine

/// 下载歌曲到沙盒（Documents/Downloads），下载后可离线播放。
@MainActor
final class DownloadManager: ObservableObject {

    @Published private(set) var downloadingIds: Set<String> = []
    @Published private(set) var progress: [String: Double] = [:]
    @Published var errorMessage: String?

    private let sourceStore: SourceStore
    private let library: LibraryStore
    private var tasks: [String: Task<Void, Never>] = [:]

    init(sourceStore: SourceStore, library: LibraryStore) {
        self.sourceStore = sourceStore
        self.library = library
    }

    func isDownloading(_ song: Song) -> Bool {
        downloadingIds.contains(song.id)
    }

    func download(song: Song) {
        guard library.downloadRecord(for: song) == nil,
              !downloadingIds.contains(song.id) else { return }
        downloadingIds.insert(song.id)
        progress[song.id] = 0
        tasks[song.id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.performDownload(song: song)
            } catch {
                if !Task.isCancelled {
                    self.errorMessage = "下载「\(song.name)」失败：\(error.localizedDescription)"
                }
            }
            self.downloadingIds.remove(song.id)
            self.progress[song.id] = nil
            self.tasks[song.id] = nil
        }
    }

    func cancel(song: Song) {
        tasks[song.id]?.cancel()
        tasks[song.id] = nil
        downloadingIds.remove(song.id)
        progress[song.id] = nil
    }

    private func performDownload(song: Song) async throws {
        let resolved = try await sourceStore.resolve(
            song: song, preferredQuality: library.preferredQuality)

        let directory = library.downloadsDirectory
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)

        let ext = Self.fileExtension(for: resolved.url, quality: resolved.quality)
        let safeName = song.id.replacingOccurrences(
            of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let fileName = "\(safeName).\(ext)"
        let destination = directory.appendingPathComponent(fileName)

        var request = URLRequest(url: resolved.url)
        request.setValue(HTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120

        // 带进度的下载：completion 里必须先把临时文件移到目标位置；
        // 取消时通过 box 取消底层 URLSessionDownloadTask
        let session = URLSession(configuration: .default)
        defer { session.finishTasksAndInvalidate() }
        let box = DownloadTaskBox()
        var progressCancellable: AnyCancellable?
        let statusCode: Int = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.downloadTask(with: request) { tempURL, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let tempURL else {
                        continuation.resume(throwing: LXError.network("下载未返回文件"))
                        return
                    }
                    do {
                        if FileManager.default.fileExists(atPath: destination.path) {
                            try FileManager.default.removeItem(at: destination)
                        }
                        try FileManager.default.moveItem(at: tempURL, to: destination)
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
                        continuation.resume(returning: code)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                progressCancellable = task.progress.publisher(for: \.fractionCompleted)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] fraction in
                        Task { @MainActor in
                            self?.progress[song.id] = fraction
                        }
                    }
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
        progressCancellable?.cancel()
        guard (200...299).contains(statusCode) else {
            try? FileManager.default.removeItem(at: destination)
            throw LXError.network("下载返回 HTTP \(statusCode)")
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 10_000 else {
            try? FileManager.default.removeItem(at: destination)
            throw LXError.message("下载到的文件异常（\(size) 字节），可能直链已失效")
        }
        library.addDownload(DownloadRecord(
            song: song, fileName: fileName,
            quality: resolved.quality, fileSize: size))
    }

    private static func fileExtension(for url: URL, quality: Quality) -> String {
        let ext = url.pathExtension.lowercased()
        if ["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"].contains(ext) {
            return ext
        }
        switch quality {
        case .flac, .flac24bit: return "flac"
        case .k128, .k320: return "mp3"
        }
    }
}

/// 线程安全的下载任务持有者，用于 Task 取消时取消底层下载
private final class DownloadTaskBox {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    func set(_ task: URLSessionDownloadTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }
}
