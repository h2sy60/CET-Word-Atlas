import SwiftUI

struct ContentView: View {
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            TodayView(selectedTab: $selectedTab)
                .tabItem { Label("今日", systemImage: "sun.max.fill") }
                .tag(0)
            StudyView()
                .tabItem { Label("学习", systemImage: "rectangle.stack.fill") }
                .tag(1)
            PracticeView()
                .tabItem { Label("练习", systemImage: "pencil.and.list.clipboard") }
                .tag(2)
            LibraryView()
                .tabItem { Label("词库", systemImage: "books.vertical.fill") }
                .tag(3)
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                .tag(4)
        }
        .preferredColorScheme(.dark)
    }
}
