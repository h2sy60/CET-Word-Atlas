import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: Store
    @Binding var selectedTab: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    bookPicker
                    progressCard
                    statsRow
                    startButtons
                    featureButtons
                    heatmapCard
                }
                .padding(20)
            }
            .appBackground()
            .navigationTitle("上岸计划")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("把单词变成画面，让复习有迹可循")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let error = store.loadError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
