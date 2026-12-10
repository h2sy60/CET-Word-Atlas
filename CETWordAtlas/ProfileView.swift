import SwiftUI
import UniformTypeIdentifiers

struct ProfileView: View {
    @EnvironmentObject private var store: Store

    @State private var showImporter = false
    @State private var showResetConfirm = false
    @State private var message: String?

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

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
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
        VStack(alignment: .leading, spacing: 10) {
            Text("数据来源与许可").font(.headline)
            Text("词条结构、插画与录音来自开源项目「词光 · Word Atlas」（designfuchen/word-atlas），数据按 CC BY 4.0 使用，署名 Word Atlas contributors（词光）；插画与录音在线加载。")
            Text("四六级词表来自 exam-data/CETVocabulary（《全国大学英语四、六级考试大纲（2016 年修订版）》5278 词），数据按 CC BY-NC-SA 4.0 使用（非商业、相同方式共享）。")
            Text("间隔复习为本地实现的 FSRS-5 算法（默认权重），与参考项目所用 ts-fsrs 同模型，学习步简化为单步。")
            Text("释义与例句未经逐条人工审校，可能存在错误；本应用与四六级考试主办方无关。")
                .foregroundStyle(.secondary)
            Link("word-atlas 仓库",
                 destination: URL(string: "https://github.com/designfuchen/word-atlas")!)
            Link("CETVocabulary 仓库",
                 destination: URL(string: "https://github.com/exam-data/CETVocabulary")!)
        }
        .font(.subheadline)
        .padding(18)
        .glassCard()
    }
}
