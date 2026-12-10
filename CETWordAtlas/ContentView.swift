import SwiftUI

struct ContentView: View {
    @State private var selectedTab = 0
    @State private var studyMode: StudyMode = .today
    @State private var studySession = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayView(
                selectedTab: $selectedTab, studyMode: $studyMode,
                studySession: $studySession)
                .tabItem { Label("今日", systemImage: "sun.max.fill") }
                .tag(0)
            StudyView(mode: $studyMode, session: $studySession)
                .tabItem { Label("学习", systemImage: "rectangle.stack.fill") }
                .tag(1)
            LibraryView()
                .tabItem { Label("词库", systemImage: "books.vertical.fill") }
                .tag(2)
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                .tag(3)
        }
        .preferredColorScheme(.light)
        .tint(.orange)
    }
}
