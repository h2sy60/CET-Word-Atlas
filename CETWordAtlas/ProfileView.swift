import Charts
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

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
                VStack(spacing: 16) {
                    entriesCard
                    menuCard
                }
                .padding(16)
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

    private var menuCard: some View {
        VStack(spacing: 0) {
            entryRow("词书切换", icon: "books.vertical.fill",
                     value: store.book.title) {
                subPage("词书切换") { bookCard }
            }
            Divider().opacity(0.4)
            entryRow("学习设置", icon: "slider.horizontal.3", value: "") {
                subPage("学习设置") { settingsCard }
            }
            Divider().opacity(0.4)
            entryRow("学习数据", icon: "chart.bar.fill", value: "") {
                subPage("学习数据") {
                    statsCard
                    retentionCard
                    weeklyCard
                    forecastCard
                    HeatmapCardView()
                    ReportShareButton()
                }
            }
            Divider().opacity(0.4)
            entryRow("数据", icon: "externaldrive.fill", value: "") {
                subPage("数据") { dataCard }
            }
            Divider().opacity(0.4)
            entryRow("关于", icon: "info.circle.fill", value: appVersion) {
                subPage("关于") { aboutCard }
            }
        }
        .padding(.horizontal, 16)
        .glassCard()
    }

    private var bookCard: some View {
        VStack(spacing: 12) {
            ForEach(Book.allCases, id: \.self) { book in
                Button {
                    store.updateSettings { $0.book = book }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(book.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(store.bookWords(book).count) 词")
                            .foregroundStyle(.orange)
                        if store.book == book {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(16)
                    .glassCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func subPage<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            VStack(spacing: 16) { content() }
                .padding(16)
        }
        .appBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private var entriesCard: some View {
        VStack(spacing: 0) {
            entryRow("生词本", icon: "star.fill",
                     value: "\(store.favoriteWords.count)") { FavoritesView() }
            Divider().opacity(0.4)
            entryRow("错题本", icon: "xmark.circle.fill",
                     value: "\(store.wrongWords.count)") { WrongBookView() }
            Divider().opacity(0.4)
            entryRow("组队打卡", icon: "person.2.fill",
                     value: store.progress.team.name) { TeamView() }
            Divider().opacity(0.4)
            entryRow("练习", icon: "pencil.and.list.clipboard",
                     value: "") { PracticeView() }
        }
        .padding(.horizontal, 16)
        .glassCard()
    }

    private func entryRow<Destination: View>(
        _ title: String, icon: String, value: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(.orange)
                    .frame(width: 24)
                Text(title).foregroundStyle(.primary)
                Spacer()
                if !value.isEmpty {
                    Text(value).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            Toggle("听音盲测（复习遮拼写）", isOn: Binding(
                get: { store.settings.blindListen },
                set: { value in store.updateSettings { $0.blindListen = value } }
            ))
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
            Toggle("复习提醒", isOn: Binding(
                get: { store.settings.reminderOn },
                set: { value in
                    store.updateSettings { $0.reminderOn = value }
                    scheduleReminder()
                }
            ))
            if store.settings.reminderOn {
                DatePicker(
                    "提醒时间",
                    selection: Binding(
                        get: {
                            Calendar.current.date(
                                bySettingHour: store.settings.reminderHour,
                                minute: store.settings.reminderMinute,
                                second: 0, of: Date()) ?? Date()
                        },
                        set: { date in
                            let c = Calendar.current.dateComponents(
                                [.hour, .minute], from: date)
                            store.updateSettings {
                                $0.reminderHour = c.hour ?? 20
                                $0.reminderMinute = c.minute ?? 0
                            }
                            scheduleReminder()
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
            }
            DatePicker(
                "考试日期",
                selection: Binding(
                    get: {
                        store.settings.examDate > 0
                            ? Date(timeIntervalSince1970: store.settings.examDate)
                            : Date()
                    },
                    set: { date in
                        store.updateSettings {
                            $0.examDate = date.timeIntervalSince1970
                        }
                    }
                ),
                displayedComponents: .date
            )
            if let suggested = store.suggestedDailyNew() {
                HStack {
                    Text("建议每日新词")
                    Spacer()
                    Text("\(suggested) 个（考前留 20 天缓冲）")
                        .foregroundStyle(.secondary)
                    Button("采用") {
                        store.updateSettings { $0.dailyNew = suggested }
                    }
                    .buttonStyle(.glass)
                }
                .font(.subheadline)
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
                Toggle("冲刺保留率（考前30天自动提到94%）", isOn: Binding(
                    get: { store.settings.sprintRetention },
                    set: { value in store.updateSettings { $0.sprintRetention = value } }
                ))
                .font(.subheadline)
                Text("越高复习越频繁。FSRS-6 间隔复习按此目标安排下次复习。")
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

    private var retentionCard: some View {
        let result = store.trueRetention()
        return VStack(alignment: .leading, spacing: 10) {
            Text("真实留存率（近 30 天）").font(.headline)
            if result.total == 0 {
                Text("暂无到期复习记录，复习几次后这里会显示实际答对率。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                let rate = Double(result.correct) / Double(result.total)
                HStack {
                    Text("\(Int((rate * 100).rounded()))%")
                        .font(.title2.bold())
                    Text("（\(result.correct)/\(result.total) 次到期复习答对，目标 \(Int(store.settings.retention * 100))%）")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text(retentionAdvice(rate: rate, total: result.total))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .glassCard()
    }

    private func retentionAdvice(rate: Double, total: Int) -> String {
        if total < 20 { return "样本还少，先继续复习，攒够 20 次再看建议。" }
        if rate > 0.95 {
            return "实际留存高于目标，可把目标记忆率调低到 85% 左右，少做冗余复习。"
        }
        if rate < 0.82 {
            return "实际留存偏低，建议降低每日新词量，或把目标记忆率调高一点。"
        }
        return "实际留存与目标接近，当前节奏合适。"
    }

    private var forecastCard: some View {
        let counts = store.dueForecast()
        let labels = ["今天", "明天", "后天", "+3天", "+4天", "+5天", "+6天"]
        return VStack(alignment: .leading, spacing: 12) {
            Text("未来 7 天待复习").font(.headline)
            Chart(Array(zip(labels, counts)), id: \.0) { item in
                BarMark(
                    x: .value("日期", item.0),
                    y: .value("待复习", item.1)
                )
                .foregroundStyle(.orange)
                .annotation(position: .top) {
                    Text("\(item.1)").font(.caption2)
                }
            }
            .frame(height: 130)
        }
        .padding(18)
        .glassCard()
    }

    private var weeklyCard: some View {
        let cal = Calendar.current
        let days: [(label: String, activity: Int)] = (0..<7).reversed()
            .compactMap { offset in
                guard let day = cal.date(
                    byAdding: .day, value: -offset,
                    to: cal.startOfDay(for: Date())) else { return nil }
                let f = DateFormatter()
                f.dateFormat = "E"
                f.locale = Locale(identifier: "zh_CN")
                return (f.string(from: day), store.log(for: day).activity)
            }
        return VStack(alignment: .leading, spacing: 12) {
            Text("学习周报").font(.headline)
            Chart(days, id: \.label) { day in
                BarMark(
                    x: .value("星期", day.label),
                    y: .value("活动", day.activity)
                )
                .foregroundStyle(.teal)
            }
            .frame(height: 130)
            Text("近 7 天总活动 \(days.reduce(0) { $0 + $1.activity }) 次 · 连续学习 \(store.streak()) 天")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(18)
        .glassCard()
    }

    private func scheduleReminder() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(
            withIdentifiers: ["daily-review"])
        guard store.settings.reminderOn else { return }
        center.requestAuthorization(options: [.alert, .sound, .badge]) {
            granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "上岸计划"
            content.body = "到复习时间了，打开看看今天的待复习词。"
            content.sound = .default
            var components = DateComponents()
            components.hour = store.settings.reminderHour
            components.minute = store.settings.reminderMinute
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components, repeats: true)
            center.add(UNNotificationRequest(
                identifier: "daily-review", content: content, trigger: trigger))
        }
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
