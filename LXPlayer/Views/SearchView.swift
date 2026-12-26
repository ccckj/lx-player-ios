import SwiftUI

struct SearchView: View {
    @State private var keyword = ""
    @State private var platform: Platform = .wy
    @State private var results: [Song] = []
    @State private var isSearching = false
    @State private var errorText: String?
    @State private var hasSearched = false
    @State private var page = 1
    @State private var canLoadMore = false
    @Environment(\.dismissSearch) private var dismissSearch

    @AppStorage("searchHistory") private var historyData: Data = Data()
    @State private var history: [String] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                platformPicker
                content
            }
            .navigationTitle("搜索")
            .searchable(text: $keyword, prompt: "歌曲、歌手、专辑")
            .onSubmit(of: .search) {
                Task { await search(reset: true) }
            }
            .onAppear { loadHistory() }
        }
    }

    private var platformPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Platform.allCases) { item in
                    Button {
                        platform = item
                        if hasSearched {
                            Task { await search(reset: true) }
                        }
                    } label: {
                        Text(item.displayName)
                            .font(.subheadline.weight(platform == item ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                platform == item ? Color.red : Color(.systemGray6),
                                in: Capsule())
                            .foregroundStyle(platform == item ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isSearching && results.isEmpty {
            Spacer()
            ProgressView("搜索中…")
            Spacer()
        } else if let errorText, results.isEmpty {
            Spacer()
            EmptyStateView(
                icon: "exclamationmark.triangle",
                title: "搜索失败",
                message: "\(errorText)\n可切换其他平台重试")
            Spacer()
        } else if !hasSearched {
            historyView
        } else if results.isEmpty {
            Spacer()
            EmptyStateView(icon: "magnifyingglass", title: "没有找到相关歌曲",
                           message: "换个关键词或切换平台试试")
            Spacer()
        } else {
            List {
                ForEach(results) { song in
                    SongRow(song: song, queue: results)
                }
                if canLoadMore {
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
                    title: "搜索五大平台歌曲",
                    message: "支持网易云、QQ音乐、酷我、酷狗、咪咕\n播放由你导入的洛雪音源解析")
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

    private func search(reset: Bool) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        dismissSearch()
        if reset {
            page = 1
            results = []
        }
        isSearching = true
        errorText = nil
        hasSearched = true
        do {
            let songs = try await SearchService.search(
                keyword: trimmed, platform: platform, page: page)
            if reset {
                results = songs
            } else {
                let existing = Set(results.map { $0.id })
                results.append(contentsOf: songs.filter { !existing.contains($0.id) })
            }
            canLoadMore = songs.count >= 20
            page += 1
            addHistory(trimmed)
        } catch {
            errorText = error.localizedDescription
            canLoadMore = false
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
