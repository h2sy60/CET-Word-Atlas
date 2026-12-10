import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject private var store: Store

    @State private var showImporter = false
    @State private var showResetConfirm = false
    @State private var message: String?
    @State private var showCustomImport = false
    @State private var customText = ""
    @State private var updateState: UpdateState = .idle

    private enum UpdateState: Equatable {
        case idle
        case checking
        case latest
        case noRelease
        case available(String, URL)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    settingsCard
                    statsCard
                    dataCard
                    aboutCard
                }
                .padding(20)
            }
            .appBackground()
            .navigationTitle("我的")
            .toolbarBackground(.hidden, for: .navigationBar)
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.json]
            ) { result in
                handleImport(result)
            }
            .sheet(isPresented: $showCustomImport) {
                NavigationStack {
                    VStack(spacing: 16) {
                        Text("粘贴单词列表（空格、逗号或换行分隔），命中的词会加入生词本。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        TextEditor(text: $customText)
                            .frame(minHeight: 220)
                            .padding(8)
                            .glassCard(cornerRadius: 16)
                        Button("导入") {
                            let result = store.importCustomWords(customText)
                            showCustomImport = false
                            message = "导入完成：\(result.matched)/\(result.total) 个词命中并加入生词本"
                            customText = ""
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(customText.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                    }
                    .padding(20)
                    .appBackground()
                    .navigationTitle("自定义导入")
                    .toolbarBackground(.hidden, for: .navigationBar)
                }
            }
            .alert("重置进度", isPresented: $showResetConfirm) {
                Button("取消", role: .cancel) {}
                Button("重置", role: .destructive) {
                    store.resetProgress()
                    message = "进度已重置"
                }
            } message: {
                Text("所有学习记录和每日日志都会被清除，设置会保留。此操作不可撤销。")
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好") { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("学习设置").font(.headline)
            Stepper(
                "每日新词：\(store.settings.dailyNew)",
                value: Binding(
                    get: { store.settings.dailyNew },
                    set: { value in store.updateSettings { $0.dailyNew = value } }
                ),
                in: 0...100, step: 5
            )
            Stepper(
                "每组词数：\(store.settings.groupSize)",
                value: Binding(
                    get: { store.settings.groupSize },
                    set: { value in store.updateSettings { $0.groupSize = value } }
                ),
                in: 5...30, step: 5
            )
            Toggle("高频词优先学", isOn: Binding(
                get: { store.settings.freqFirst },
                set: { value in store.updateSettings { $0.freqFirst = value } }
            ))
            HStack {
                Text("默认口音")
                Spacer()
                Picker("默认口音", selection: Binding(
                    get: { store.settings.accent },
                    set: { value in store.updateSettings { $0.accent = value } }
                )) {
                    ForEach(Accent.allCases, id: \.self) { accent in
                        Text(accent.title).tag(accent)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("目标记忆率")
                    Spacer()
                    Text("\(Int(store.settings.retention * 100))%")
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { store.settings.retention },
                        set: { value in store.updateSettings { $0.retention = value } }
                    ),
                    in: 0.80...0.97, step: 0.01
                )
                Text("越高复习越频繁。FSRS 间隔复习按此目标安排下次复习。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .glassCard()
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("进度统计").font(.headline)
            statRow("四级已学", "\(store.learnedCount(book: .cet4)) / \(store.bookWords(.cet4).count)")
            statRow("六级已学（含四级）", "\(store.learnedCount(book: .cet6)) / \(store.bookWords(.cet6).count)")
            statRow("已掌握", "\(store.masteredCount(book: .cet6))")
            statRow("连续学习", "\(store.streak()) 天")
            statRow("今日新词 / 复习",
                    "\(store.todayLog().newCount) / \(store.todayLog().reviewCount)")
        }
        .padding(18)
        .glassCard()
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }

    private var dataCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("数据").font(.headline)
            Text("进度只保存在本机。换设备前请先导出备份。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("导出进度", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glass)
                }
                Button {
                    showImporter = true
                } label: {
                    Label("导入进度", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
            }
            Button {
                showCustomImport = true
            } label: {
                Label("自定义导入单词（进生词本）", systemImage: "text.badge.plus")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
            Button(role: .destructive) {
                showResetConfirm = true
            } label: {
                Label("重置进度", systemImage: "trash")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
        }
        .padding(18)
        .glassCard()
    }

    /// Writes a fresh export file each time the view renders the share link.
    private var exportURL: URL? {
        guard let data = store.exportData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cet-word-atlas-progress.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                try store.importData(data)
                message = "进度导入成功"
            } catch {
                message = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            message = "导入失败：\(error.localizedDescription)"
        }
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("关于").font(.headline)
            statRow("应用", "上岸计划")
            statRow("作者", "h2sy60")
            statRow("版本", appVersion)
            Link(destination: URL(
                string: "https://github.com/h2sy60/CET-Word-Atlas")!) {
                Label("GitHub 仓库", systemImage: "link")
            }
            Button {
                Task { await checkForUpdate() }
            } label: {
                HStack {
                    if updateState == .checking {
                        ProgressView()
                    }
                    Label(updateState == .checking ? "正在检测…" : "检测更新",
                          systemImage: "arrow.triangle.2.circlepath")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.glass)
            .disabled(updateState == .checking)
            updateStatusView
        }
        .font(.subheadline)
        .padding(18)
        .glassCard()
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    @ViewBuilder
    private var updateStatusView: some View {
        switch updateState {
        case .idle, .checking:
            EmptyView()
        case .latest:
            Text("已是最新版本").foregroundStyle(.green)
        case .noRelease:
            Text("仓库暂无发布版，当前为最新构建").foregroundStyle(.secondary)
        case .available(let tag, let url):
            VStack(alignment: .leading, spacing: 6) {
                Text("发现新版本 \(tag)").foregroundStyle(.orange)
                Link("前往下载", destination: url)
            }
        case .failed(let reason):
            Text("检测失败：\(reason)").foregroundStyle(.red)
        }
    }

    private func checkForUpdate() async {
        updateState = .checking
        let url = URL(string:
            "https://api.github.com/repos/h2sy60/CET-Word-Atlas/releases/latest")!
        do {
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json",
                             forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 {
                updateState = .noRelease
                return
            }
            guard status == 200 else {
                updateState = .failed("HTTP \(status)")
                return
            }
            struct Release: Decodable {
                let tag_name: String
                let html_url: String
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name
                .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            let current = Bundle.main.infoDictionary?[
                "CFBundleShortVersionString"] as? String ?? "0"
            if latest.compare(current, options: .numeric) == .orderedDescending,
               let page = URL(string: release.html_url) {
                updateState = .available(release.tag_name, page)
            } else {
                updateState = .latest
            }
        } catch {
            updateState = .failed(error.localizedDescription)
        }
    }
}
