import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerManager
    @State private var showClearDownloads = false
    @State private var showClearRecent = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        SourceManagerView()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "waveform")
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.red,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("音源管理")
                                Text(sourceStore.sources.isEmpty
                                     ? "未导入音源，播放需要先导入"
                                     : "\(sourceStore.enabledSources.count)/\(sourceStore.sources.count) 个已启用")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("播放") {
                    Picker("偏好音质", selection: $library.preferredQuality) {
                        ForEach(Quality.allCases.reversed()) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }
                    Text("实际音质取决于曲目与音源脚本共同支持的档位，解析失败会自动降级")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("播放倍速", selection: Binding(
                        get: { player.rate },
                        set: { player.setRate($0) }
                    )) {
                        ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                            Text(rate == 1.0 ? "正常" : String(format: "%.2gx", rate))
                                .tag(rate)
                        }
                    }
                    Menu {
                        Button("关闭") { player.setSleepTimer(minutes: nil) }
                        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                            Button("\(minutes) 分钟后") {
                                player.setSleepTimer(minutes: minutes)
                            }
                        }
                    } label: {
                        HStack {
                            Text("定时关闭").foregroundStyle(.primary)
                            Spacer()
                            Text(sleepTimerText).foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("存储") {
                    HStack {
                        Text("已下载歌曲")
                        Spacer()
                        Text("\(library.downloads.count) 首 · \(library.downloadsSizeText)")
                            .foregroundStyle(.secondary)
                    }
                    Button("清空全部下载", role: .destructive) {
                        showClearDownloads = true
                    }
                    .disabled(library.downloads.isEmpty)
                    Button("清空最近播放", role: .destructive) {
                        showClearRecent = true
                    }
                    .disabled(library.recent.isEmpty)
                }

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("1.0.0").foregroundStyle(.secondary)
                    }
                    Text("本 App 不内置任何音源脚本，播放链接由你自行导入的洛雪音源脚本解析；搜索与歌词来自各平台公开接口。请支持正版音乐。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("我的")
            .alert("清空全部下载？", isPresented: $showClearDownloads) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    library.clearAllDownloads()
                }
            } message: {
                Text("将删除 \(library.downloads.count) 首已下载歌曲（\(library.downloadsSizeText)）")
            }
            .alert("清空最近播放？", isPresented: $showClearRecent) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    library.clearRecent()
                }
            }
        }
    }

    private var sleepTimerText: String {
        guard let end = player.sleepTimerEnd else { return "关闭" }
        let minutes = max(0, Int(end.timeIntervalSinceNow / 60))
        return "约 \(minutes) 分钟后"
    }
}

// MARK: - 音源管理

struct SourceManagerView: View {
    @EnvironmentObject private var sourceStore: SourceStore
    @EnvironmentObject private var library: LibraryStore
    @State private var showFileImporter = false
    @State private var showLinkImport = false
    @State private var linkText = ""
    @State private var isImporting = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?
    @State private var testingId: UUID?

    var body: some View {
        List {
            Section {
                Button {
                    showFileImporter = true
                } label: {
                    Label("从文件导入 .js", systemImage: "doc.badge.plus")
                }
                Button {
                    linkText = ""
                    showLinkImport = true
                } label: {
                    Label("从链接导入", systemImage: "link")
                }
                if isImporting {
                    HStack {
                        ProgressView()
                        Text("正在导入并验证脚本…")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("导入时会真实运行脚本验证初始化；脚本只在沙盒中通过 lx.request 发网络请求。解析顺序即下方列表顺序，可拖动排序。")
            }

            Section("已导入音源") {
                if sourceStore.sources.isEmpty {
                    EmptyStateView(
                        icon: "waveform.slash",
                        title: "还没有音源",
                        message: "导入洛雪 .js 音源脚本后即可播放\n脚本请从你信任的来源获取")
                        .listRowSeparator(.hidden)
                }
                ForEach(sourceStore.sources) { source in
                    sourceRow(source)
                }
                .onDelete { offsets in
                    for index in offsets {
                        sourceStore.delete(sourceStore.sources[index])
                    }
                }
                .onMove { offsets, destination in
                    sourceStore.move(from: offsets, to: destination)
                }
            }
        }
        .navigationTitle("音源管理")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.javaScript, .text, .data],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .alert("从链接导入", isPresented: $showLinkImport) {
            TextField("https://…/source.js", text: $linkText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("导入") {
                importFromLink()
            }
        } message: {
            Text("粘贴可信的 HTTPS 脚本直链（GitHub 请用 Raw 地址）")
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func sourceRow(_ source: LXSourceScript) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name)
                        .font(.body.weight(.semibold))
                    Text([
                        source.version.isEmpty ? nil : "v\(source.version)",
                        source.author.isEmpty ? nil : source.author,
                        sourceStore.statusText[source.id],
                    ].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { sourceStore.setEnabled(source, enabled: $0) }
                ))
                .labelsHidden()
            }
            if !source.declared.isEmpty {
                HStack(spacing: 4) {
                    Badge(text: source.platformSummary)
                    if !source.qualitySummary.isEmpty {
                        Badge(text: source.qualitySummary)
                    }
                }
            }
            if !source.description.isEmpty {
                Text(source.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let message = source.lastMessage, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
            HStack {
                Button {
                    testSource(source)
                } label: {
                    if testingId == source.id {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试解析", systemImage: "checkmark.seal")
                            .font(.caption)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(testingId != nil)
                Spacer()
                Text(source.importedAt, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .opacity(source.enabled ? 1 : 0.55)
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertTitle = "导入失败"
            alertMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            isImporting = true
            Task {
                defer { isImporting = false }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    let fallback = url.deletingPathExtension().lastPathComponent
                    let source = try await sourceStore.importScript(
                        text: text,
                        fallbackName: fallback.isEmpty ? "未命名音源" : fallback)
                    alertTitle = "导入成功"
                    alertMessage = "「\(source.name)」已启用，支持 \(source.platformSummary)"
                } catch {
                    alertTitle = "导入失败"
                    alertMessage = error.localizedDescription
                }
            }
        }
    }

    private func importFromLink() {
        let link = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                let source = try await sourceStore.importFromURL(link)
                alertTitle = "导入成功"
                alertMessage = "「\(source.name)」已启用，支持 \(source.platformSummary)"
            } catch {
                alertTitle = "导入失败"
                alertMessage = error.localizedDescription
            }
        }
    }

    private func testSource(_ source: LXSourceScript) {
        testingId = source.id
        Task {
            defer { testingId = nil }
            // 用最近播放里该音源支持平台的歌曲做真实取链测试
            let sample = library.recent.first { song in
                source.declaredSource(for: song.platform) != nil
            }
            do {
                let report = try await sourceStore.test(source, sampleSong: sample)
                alertTitle = "测试结果 · \(source.name)"
                alertMessage = report
            } catch {
                alertTitle = "测试失败 · \(source.name)"
                alertMessage = error.localizedDescription
            }
        }
    }
}
