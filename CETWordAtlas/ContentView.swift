import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: Store
    @State private var selectedTab = 0
    @State private var studyMode: StudyMode = .today
    @State private var showStudy = false

    var body: some View {
        Group {
            if store.progress.settings.bookChosen {
                tabs
            } else {
                BookPickerView()
            }
        }
        .preferredColorScheme(.light)
        .tint(.orange)
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            TodayView(studyMode: $studyMode, showStudy: $showStudy)
                .tabItem { Label("今日", systemImage: "sun.max.fill") }
                .tag(0)
            NavigationStack { PracticeView() }
                .tabItem { Label("练习", systemImage: "pencil.and.list.clipboard") }
                .tag(1)
            LibraryView()
                .tabItem { Label("词库", systemImage: "books.vertical.fill") }
                .tag(2)
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                .tag(3)
        }
        .fullScreenCover(isPresented: $showStudy) {
            StudyView(mode: $studyMode)
        }
    }
}

/// First-launch word book selection.
struct BookPickerView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text("上岸计划")
                .font(.system(size: 40, weight: .bold, design: .rounded))
            Text("先选一本词书，之后随时能在首页切换。")
                .foregroundStyle(.secondary)
            ForEach(Book.allCases, id: \.self) { book in
                Button {
                    store.updateSettings {
                        $0.book = book
                        $0.bookChosen = true
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title)
                                .font(.title3.bold())
                                .foregroundStyle(.primary)
                            Text(book.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(store.bookWords(book).count) 词")
                            .foregroundStyle(.orange)
                            .font(.headline)
                    }
                    .padding(20)
                    .glassCard()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
    }
}
