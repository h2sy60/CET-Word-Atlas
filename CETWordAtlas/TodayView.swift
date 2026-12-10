import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: Store
    @Binding var selectedTab: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    dailyWallpaper
                    bookPicker
                    progressCard
                    statsRow
                    startButtons
                    featureButtons
                    featureButtons2
                    countdownCard
                    ReportShareButton()
                    heatmapCard
                }
                .padding(20)
            }
            .appBackground()
            .navigationTitle("上岸计划")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    /// 每日壁纸 + 每日一词， modeled on 不背单词's home screen.
    @ViewBuilder
    private var dailyWallpaper: some View {
        if let daily = store.dailyWord(book: store.book) {
            NavigationLink {
                ScrollView {
                    WordDetailView(word: daily).padding(20)
                }
                .appBackground()
                .navigationTitle(daily.headword)
                .toolbarBackground(.hidden, for: .navigationBar)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    WordIllustration(word: daily, height: 230)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.72)],
                        startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("每日一词 · \(Store.dayKey(Date()))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        HStack(spacing: 10) {
                            Text(daily.headword)
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                            FreqBadge(word: daily)
                        }
                        Text(daily.primaryZH)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(18)
                }
                .clipShape(RoundedRectangle(cornerRadius: 24))
            }
            .buttonStyle(.plain)
            if let error = store.loadError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var bookPicker: some View {
        Picker("词书", selection: Binding(
            get: { store.book },
            set: { newBook in store.updateSettings { $0.book = newBook } }
        )) {
            ForEach(Book.allCases, id: \.self) { book in
                Text("\(book.title) · \(store.bookWords(book).count) 词").tag(book)
            }
        }
        .pickerStyle(.segmented)
        .padding(6)
        .glassCard(cornerRadius: 18)
    }

    private var progressCard: some View {
        let total = max(1, store.bookWords(store.book).count)
        let learned = store.learnedCount(book: store.book)
        let mastered = store.masteredCount(book: store.book)
        return HStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.15), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: CGFloat(learned) / CGFloat(total))
                    .stroke(
                        AngularGradient(colors: [.teal, .indigo, .teal], center: .center),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(Double(learned) / Double(total) * 100))%")
                        .font(.title2.bold())
                    Text("已学").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 8) {
                statLine("已学", "\(learned) / \(total)")
                statLine("已掌握", "\(mastered)")
                statLine("连续学习", "\(store.streak()) 天")
                statLine("今日练习", "\(store.todayLog().practiceCorrect)/\(store.todayLog().practiceTotal)")
            }
            Spacer()
        }
        .padding(18)
        .glassCard()
    }

    private func statLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.subheadline)
    }

    private var statsRow: some View {
        let due = store.dueWords(book: store.book).count
        let quota = max(0, store.settings.dailyNew - store.todayLog().newCount)
        let newToday = min(quota, store.remainingNewCount(book: store.book))
        return GlassEffectContainer(spacing: 14) {
            HStack(spacing: 14) {
                statTile(title: "待复习", value: due, icon: "arrow.triangle.2.circlepath", tint: .orange)
                statTile(title: "今日新词", value: newToday, icon: "sparkles", tint: .teal)
            }
        }
    }

    private func statTile(title: String, value: Int, icon: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint)
            Text("\(value)").font(.title.bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassCard(cornerRadius: 20, tint: tint.opacity(0.18))
    }

    private var startButtons: some View {
        VStack(spacing: 12) {
            Button {
                selectedTab = 1
            } label: {
                Label("开始学习 / 复习", systemImage: "rectangle.stack.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)

            Button {
                selectedTab = 2
            } label: {
                Label("练习一下", systemImage: "pencil.and.list.clipboard")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
        }
    }

    private var featureButtons: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                NavigationLink {
                    ListenView()
                } label: {
                    featureLabel("随身听", icon: "headphones")
                }
                NavigationLink {
                    QuickReviewView()
                } label: {
                    featureLabel("快速刷词", icon: "bolt.fill")
                }
                NavigationLink {
                    FavoritesView()
                } label: {
                    featureLabel(
                        "生词本 \(store.favoriteWords.count)", icon: "star.fill")
                }
            }
        }
    }

    private var featureButtons2: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                NavigationLink {
                    WrongBookView()
                } label: {
                    featureLabel(
                        "错题本 \(store.wrongWords.count)", icon: "xmark.circle.fill")
                }
                NavigationLink {
                    TeamView()
                } label: {
                    featureLabel("组队打卡", icon: "person.2.fill")
                }
                NavigationLink {
                    ListenView(source: .wrong)
                } label: {
                    featureLabel("听错题", icon: "headphones")
                }
            }
        }
    }

    @ViewBuilder
    private var countdownCard: some View {
        if store.settings.examDate > 0 {
            let exam = Date(timeIntervalSince1970: store.settings.examDate)
            let days = max(0, Calendar.current.dateComponents(
                [.day], from: Calendar.current.startOfDay(for: Date()),
                to: Calendar.current.startOfDay(for: exam)).day ?? 0)
            let remaining = store.remainingNewCount(book: store.book)
            let perDay = days > 0
                ? Int(ceil(Double(remaining) / Double(days))) : remaining
            HStack(spacing: 14) {
                Image(systemName: "calendar.badge.clock")
                    .font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("距考试 \(days) 天")
                        .font(.headline)
                    Text("还剩 \(remaining) 个新词，每天约学 \(perDay) 个可学完")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("按此设定") {
                    store.updateSettings { $0.dailyNew = min(100, max(0, perDay)) }
                }
                .buttonStyle(.glass)
            }
            .padding(16)
            .glassCard(cornerRadius: 20, tint: .orange.opacity(0.15))
        }
    }

    private func featureLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.teal)
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .glassCard(cornerRadius: 20)
    }

    private var heatmapCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("近 90 天").font(.headline)
                Spacer()
                Text("学过的词，汇成自己的星图")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 15),
                spacing: 4
            ) {
                ForEach(heatmapDays, id: \.self) { day in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(cellColor(activity: store.log(for: day).activity))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
        }
        .padding(18)
        .glassCard()
    }

    private var heatmapDays: [Date] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<90).reversed().compactMap {
            cal.date(byAdding: .day, value: -$0, to: today)
        }
    }

    private func cellColor(activity: Int) -> Color {
        switch activity {
        case 0: return .white.opacity(0.10)
        case 1..<10: return .teal.opacity(0.35)
        case 10..<30: return .teal.opacity(0.65)
        default: return .teal
        }
    }
}
