import SwiftUI

struct SearchView: View {
    @State private var keyword = ""
    /// nil = 全部平台聚合
    @State private var filter: Platform?
    @State private var results: [Song] = []
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var hasSearched = false
    @State private var page = 1
    @State private var canLoadMore = false
    @State private var platformCounts: [Platform: Int] = [:]

    @AppStorage("searchHistory") private var historyData: Data = Data()
    @State private var history: [String] = []

    private var filtered: [Song] {
        guard let filter else { return results }
        return results.filter { $0.platform == filter }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                platformPicker
                content
            }
            .navigationTitle("搜索")
            .onAppear { loadHistory() }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("歌曲、歌手、专辑", text: $keyword)
                    .submitLabel(.search)
                    .onSubmit { Task { await search(reset: true) } }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.systemGray6),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button("搜索") {
                Task { await search(reset: true) }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.red)
            .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var platformPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: hasSearched ? "全部 \(results.count)" : "全部",
                     selected: filter == nil) {
                    filter = nil
                }
                ForEach(Platform.allCases) { item in
                    let count = platformCounts[item] ?? 0
                    chip(title: hasSearched ? "\(item.displayName) \(count)" : item.displayName,
                         selected: filter == item) {
                        filter = item
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func chip(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selected ? Color.red : Color(.systemGray6),
                            in: Capsule())
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        if isSearching && results.isEmpty {
            Spacer()
            ProgressView("聚合搜索五大平台…")
            Spacer()
        } else if let errorText, results.isEmpty {
            Spacer()
            EmptyStateView(
                icon: "exclamationmark.triangle",
                title: "搜索失败",
                message: errorText)
            Spacer()
        } else if !hasSearched {
            historyView
        } else if filtered.isEmpty {
            Spacer()
            EmptyStateView(
                icon: "magnifyingglass",
                title: "没有找到相关歌曲",
                message: filter == nil
                    ? "换个关键词试试"
                    : "\(filter!.displayName)暂无结果（接口受限时为空），切到「全部」看其他平台")
            Spacer()
        } else {
            List {
                Section {
                    HStack {
                        PlayAllButton(songs: filtered)
                        Text("共 \(filtered.count) 首")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .listRowSeparator(.hidden)
                }
                ForEach(filtered) { song in
                    SongRow(song: song, queue: filtered, showPlatform: filter == nil)
                }
                if canLoadMore && filter == nil {
                    Button {
                        Task { await search(reset: false) }
                    } label: {
                        HStack {
                            Spacer()
                            if isSearching {
                                ProgressView()
                            } else {
                                Text("加载更多").foregroundStyle(.red)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private var historyView: some View {
        List {
            if history.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "聚合搜索五大平台",
                    message: "一次搜索网易云、QQ音乐、酷我、酷狗、咪咕\n播放由你导入的洛雪音源解析")
                    .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(history, id: \.self) { item in
                        Button {
                            keyword = item
                            Task { await search(reset: true) }
                        } label: {
                            Label(item, systemImage: "clock.arrow.circlepath")
                                .foregroundStyle(.primary)
                        }
                    }
                    .onDelete { offsets in
                        history.remove(atOffsets: offsets)
                        saveHistory()
                    }
                } header: {
                    HStack {
                        Text("搜索历史")
                        Spacer()
                        Button("清空") {
                            history = []
                            saveHistory()
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    /// 五平台并发聚合搜索；单平台失败/受限不影响其他平台。
    private func search(reset: Bool) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if reset {
            page = 1
            results = []
            platformCounts = [:]
        }
        isSearching = true
        errorText = nil
        hasSearched = true

        let currentPage = page
        var collected: [Song] = []
        var counts: [Platform: Int] = [:]
        var failures = 0
        await withTaskGroup(of: (Platform, [Song]?).self) { group in
            for platform in Platform.allCases {
                group.addTask {
                    let songs = try? await SearchService.search(
                        keyword: trimmed, platform: platform, page: currentPage)
                    return (platform, songs)
                }
            }
            for await (platform, songs) in group {
                if let songs {
                    counts[platform] = songs.count
                    collected.append(contentsOf: songs)
                } else {
                    failures += 1
                    counts[platform] = 0
                }
            }
        }

        if collected.isEmpty && failures == Platform.allCases.count {
            errorText = "所有平台都搜索失败，检查网络后重试"
            canLoadMore = false
        } else {
            let order: [Platform] = [.wy, .tx, .kw, .kg, .mg]
            let sorted = collected.sorted {
                (order.firstIndex(of: $0.platform) ?? 9)
                    < (order.firstIndex(of: $1.platform) ?? 9)
            }
            if reset {
                results = sorted
            } else {
                let existing = Set(results.map { $0.id })
                results.append(contentsOf: sorted.filter { !existing.contains($0.id) })
            }
            platformCounts = counts
            canLoadMore = collected.count >= 20
            page += 1
            addHistory(trimmed)
        }
        isSearching = false
    }

    // MARK: 搜索历史

    private func loadHistory() {
        history = (try? JSONDecoder().decode([String].self, from: historyData)) ?? []
    }

    private func saveHistory() {
        historyData = (try? JSONEncoder().encode(history)) ?? Data()
    }

    private func addHistory(_ keyword: String) {
        history.removeAll { $0 == keyword }
        history.insert(keyword, at: 0)
        if history.count > 20 { history = Array(history.prefix(20)) }
        saveHistory()
    }
}
