import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: Store
    @Binding var studyMode: StudyMode
    @Binding var showStudy: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                wallpaperBackground
                VStack(spacing: 16) {
                    HStack { headerLine; Spacer() }
                    Spacer()
                    dailyCard
                    Spacer()
                    bookPicker
                    learnReviewButtons
                    featureButtons
                }
                .padding(16)
                .padding(.bottom, 8)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .tabBar)
        }
    }

    @ViewBuilder
    private var wallpaperBackground: some View {
        if let daily = store.dailyWord(book: store.book),
           let url = daily.imageURL {
            GeometryReader { geo in
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        AppBackground()
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .ignoresSafeArea()
            LinearGradient(
                colors: [.white.opacity(0.25), .clear, .white.opacity(0.35)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        } else {
            AppBackground()
        }
    }

    @ViewBuilder
    private var dailyCard: some View {
        if let daily = store.dailyWord(book: store.book) {
            NavigationLink {
                ScrollView {
                    WordDetailView(word: daily).padding(16)
                }
                .appBackground()
                .navigationTitle(daily.headword)
                .toolbarBackground(.hidden, for: .navigationBar)
            } label: {
                VStack(spacing: 6) {
                    Text("每日一词 · \(Store.dayKey(Date()))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(daily.headword)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(daily.primaryZH)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28))
                .contentShape(RoundedRectangle(cornerRadius: 28))
            }
            .buttonStyle(.plain)
            if let error = store.loadError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private var learnReviewButtons: some View {
        let due = store.dueWords(book: store.book).count
        let quota = max(0, store.settings.dailyNew - store.todayLog().newCount)
        let newToday = min(quota, store.remainingNewCount(book: store.book))
        return HStack(spacing: 12) {
            learnReviewButton(title: "Learn", count: newToday, mode: .learn)
            learnReviewButton(title: "Review", count: due, mode: .review)
        }
    }

    private func learnReviewButton(
        title: String, count: Int, mode: StudyMode
    ) -> some View {
        Button {
            studyMode = mode
            showStudy = true
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                Text("\(count)")
                    .font(.headline)
                    .foregroundStyle(.orange)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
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
            Text("· \(store.learnedCount(book: store.book))/\(store.bookWords(store.book).count)")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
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
            Image(systemName: icon).foregroundStyle(.orange)
            Text(title).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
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
        case 0: return .black.opacity(0.06)
        case 1..<10: return .orange.opacity(0.35)
        case 10..<30: return .orange.opacity(0.65)
        default: return .orange
        }
    }
}
