import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: Store
    @Binding var selectedTab: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerLine
                    dailyWallpaper
                    bookPicker
                    startButtons
                    featureButtons
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
            .appBackground()
            .navigationTitle("上岸计划")
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private var headerLine: some View {
        HStack(spacing: 8) {
            Label("连续 \(store.streak()) 天", systemImage: "flame.fill")
            if store.settings.examDate > 0 {
                let exam = Date(timeIntervalSince1970: store.settings.examDate)
                let days = max(0, Calendar.current.dateComponents(
                    [.day], from: Calendar.current.startOfDay(for: Date()),
                    to: Calendar.current.startOfDay(for: exam)).day ?? 0)
                Text("· 距考试 \(days) 天")
            }
            Spacer()
            Text("\(store.learnedCount(book: store.book))/\(store.bookWords(store.book).count)")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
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
    }

    private var startButtons: some View {
        let due = store.dueWords(book: store.book).count
        let quota = max(0, store.settings.dailyNew - store.todayLog().newCount)
        let newToday = min(quota, store.remainingNewCount(book: store.book))
        return Button {
            selectedTab = 1
        } label: {
            VStack(spacing: 2) {
                Text("开始学习").font(.headline)
                Text("待复习 \(due) · 今日新词 \(newToday)")
                    .font(.caption).opacity(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
        .buttonStyle(.glassProminent)
    }

    private var featureButtons: some View {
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
                PracticeView()
            } label: {
                featureLabel("练习", icon: "pencil.and.list.clipboard")
            }
        }
    }

    private func featureLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.teal)
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .glassCard(cornerRadius: 16)
    }

}

struct HeatmapCardView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("近 90 天").font(.headline)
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
