import SwiftUI
import WidgetKit

struct WidgetWord: Decodable {
    let w: String
    let lv: Int
    let s: [[String]]
    let media: String?

    var primaryZH: String {
        guard let first = s.first, first.count > 1 else { return "" }
        return first[1]
    }
}

/// Mirror of DailyWordBlocklist in the app (Models.swift): grim
/// illustrations never become the daily word. Keep both sets and the
/// pool formula identical so widget and home show the same word.
private let dailyWordBlocklist: Set<String> = [
    "orphan", "tomb", "grave", "death", "dead", "funeral",
    "cemetery", "corpse", "kill", "murder", "suicide", "widow",
    "bury", "die", "slaughter", "massacre", "ghost", "devil",
    "hell",
]

private func dailyWord(for date: Date) -> WidgetWord? {
    guard let url = Bundle.main.url(
        forResource: "cet-words", withExtension: "json"),
        let data = try? Data(contentsOf: url),
        let words = try? JSONDecoder().decode([WidgetWord].self, from: data)
    else { return nil }
    let pool = words.filter {
        $0.lv == 4 && $0.media != nil
            && !dailyWordBlocklist.contains($0.w.lowercased())
    }
    guard !pool.isEmpty else { return words.first }
    let day = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
    let year = Calendar.current.component(.year, from: date)
    return pool[(year * 372 + day) % pool.count]
}

struct DailyEntry: TimelineEntry {
    let date: Date
    let word: WidgetWord?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> DailyEntry {
        DailyEntry(date: Date(), word: dailyWord(for: Date()))
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (DailyEntry) -> Void
    ) {
        completion(DailyEntry(date: Date(), word: dailyWord(for: Date())))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<DailyEntry>) -> Void
    ) {
        let now = Date()
        let tomorrow = Calendar.current.startOfDay(
            for: Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now)
        let entries = [
            DailyEntry(date: now, word: dailyWord(for: now)),
            DailyEntry(date: tomorrow, word: dailyWord(for: tomorrow)),
        ]
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct DailyWordWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DailyEntry

    var body: some View {
        Group {
            if family == .accessoryInline {
                Text(entry.word.map { "\($0.w) · \($0.primaryZH)" } ?? "上岸计划")
            } else if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日一词").font(.caption2)
                    Text(entry.word?.w ?? "上岸计划")
                        .font(.headline)
                    Text(entry.word?.primaryZH ?? "")
                        .font(.caption)
                        .lineLimit(1)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "sun.max.fill")
                            .foregroundStyle(.teal)
                        Text("上岸计划 · 每日一词")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.word?.w ?? "—")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text(entry.word?.primaryZH ?? "")
                        .font(.subheadline)
                        .lineLimit(2)
                    Spacer()
                    Text("点开学习今天的词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .containerBackground(
            LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.05, blue: 0.16),
                    Color(red: 0.10, green: 0.08, blue: 0.30),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing),
            for: .widget)
        .foregroundStyle(.white)
    }
}

struct CETWordAtlasWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DailyWord", provider: Provider()) { entry in
            DailyWordWidgetView(entry: entry)
        }
        .configurationDisplayName("每日一词")
        .description("上岸计划每日一词，桌面与锁屏都能看。")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryRectangular, .accessoryInline,
        ])
    }
}

@main
struct CETWordAtlasWidgetBundle: WidgetBundle {
    var body: some Widget {
        CETWordAtlasWidget()
    }
}
