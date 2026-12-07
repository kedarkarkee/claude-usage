import SwiftUI
import Charts

@main
struct ClaudeUsageApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        MenuBarExtra {
            ContentView().environmentObject(store)
        } label: {
            Image(systemName: "sparkle")
            Text(store.menuTitle)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var snap = Snapshot()
    @Published var loading = false
    private var timer: Timer?
    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
    var menuTitle: String { "\(fmtTokens(snap.today.active)) · \(fmtCost(snap.today.cost))" }
    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .utility) {
            let s = Snapshot.build(Loader.loadAll())
            await MainActor.run { self.snap = s; self.loading = false }
        }
    }
}

func fmtTokens(_ n: Int) -> String {
    switch n {
    case 1_000_000_000...: return String(format: "%.2fB", Double(n) / 1e9)
    case 1_000_000...: return String(format: "%.1fM", Double(n) / 1e6)
    case 1_000...: return String(format: "%.1fK", Double(n) / 1e3)
    default: return "\(n)"
    }
}
func fmtCost(_ c: Double) -> String { c >= 100 ? String(format: "$%.0f", c) : String(format: "$%.2f", c) }

enum Tab: String, CaseIterable { case overview = "Overview", projects = "Projects", models = "Models", log = "Log" }

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var tab: Tab = .overview
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Claude Usage").font(.headline)
                Spacer()
                Text("Updated \(store.snap.updated.formatted(date: .omitted, time: .standard))")
                    .font(.caption2).foregroundStyle(.secondary)
                Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.borderless).help("Quit")
            }
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).labelsHidden()
            ScrollView {
                switch tab {
                case .overview: Overview(s: store.snap)
                case .projects: NameList(items: store.snap.projects, title: "Projects · last 30 days")
                case .models: NameList(items: store.snap.models, title: "Models · last 30 days")
                case .log: LogView(s: store.snap)
                }
            }
            Text("Costs are API-rate estimates from local ~/.claude logs.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(14).frame(width: 400, height: 560)
    }
}

enum Theme {
    static let clay = Color(red: 0.851, green: 0.467, blue: 0.341)      // Claude terracotta
    static let clayDeep = Color(red: 0.69, green: 0.33, blue: 0.21)
    static let sand = Color(red: 0.80, green: 0.70, blue: 0.58)
    static let stone = Color(red: 0.62, green: 0.60, blue: 0.55)
    static let card = Color.primary.opacity(0.055)
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct Stat: View {
    let title: String, t: Totals
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(fmtCost(t.cost)).font(.system(.headline, design: .rounded).monospacedDigit())
            Text(fmtTokens(t.active)).font(.caption2).foregroundStyle(.tertiary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Ring: View {
    let progress: Double, label: String, sub: String
    var body: some View {
        ZStack {
            Circle().stroke(Theme.clay.opacity(0.18), lineWidth: 9)
            Circle().trim(from: 0, to: max(0.02, progress))
                .stroke(Theme.clay, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(label).font(.system(.callout, design: .rounded).bold().monospacedDigit())
                Text(sub).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }.frame(width: 74, height: 74)
    }
}

struct Overview: View {
    let s: Snapshot
    var body: some View {
        VStack(spacing: 10) {
            // Hero: current 5-hour window, across every session running at once
            Panel {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("CURRENT 5-HOUR WINDOW").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(Theme.clay)
                        if let b = s.block {
                            Text(fmtCost(b.totals.cost))
                                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                            Text("\(fmtTokens(b.totals.active)) tokens · \(b.totals.messages) requests")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("\(b.start.formatted(date: .omitted, time: .shortened)) – \(b.end.formatted(date: .omitted, time: .shortened))")
                                .font(.caption2).foregroundStyle(.tertiary)
                        } else {
                            Text(fmtCost(0))
                                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                            Text("No activity in the last 5 hours").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let b = s.block {
                        let left = max(0, b.end.timeIntervalSinceNow)
                        Ring(progress: 1 - left / (5 * 3600),
                             label: "\(Int(left) / 3600)h \(Int(left) % 3600 / 60)m", sub: "left in window")
                    } else {
                        Ring(progress: 0, label: "Idle", sub: "no window")
                    }
                }
            }
            // Period stats
            Panel {
                HStack { Stat(title: "Today", t: s.today); Divider().frame(height: 34)
                         Stat(title: "7 days", t: s.week); Divider().frame(height: 34)
                         Stat(title: "30 days", t: s.month); Divider().frame(height: 34)
                         Stat(title: "All time", t: s.all) }
            }
            // Daily chart
            Panel {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Daily cost").font(.caption).foregroundStyle(.secondary)
                    let days = Array(s.days.suffix(14))
                    Chart(days) { d in
                        BarMark(x: .value("Day", d.day, unit: .day), y: .value("Cost", d.totals.cost), width: .fixed(14))
                            .foregroundStyle(Calendar.current.isDateInToday(d.day) ? Theme.clay : Theme.clay.opacity(0.35))
                            .cornerRadius(3)
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                        AxisValueLabel(format: .dateTime.day(), centered: true).font(.system(size: 9)) } }
                    .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.quaternary)
                        AxisValueLabel(format: FloatingPointFormatStyle<Double>.Currency(code: "USD").precision(.fractionLength(0)))
                            .font(.system(size: 9)) } }
                    .frame(height: 100)
                }
            }
            // Token mix
            Panel {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Token mix today").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f%% cached", s.today.cacheHitRate * 100))
                            .font(.caption.weight(.medium)).foregroundStyle(Theme.clay)
                    }
                    let parts: [(String, Int, Color)] = [
                        ("Input", s.today.input, Theme.clay), ("Output", s.today.output, Theme.clayDeep),
                        ("Cache write", s.today.cacheWrite, Theme.sand), ("Cache read", s.today.cacheRead, Theme.stone.opacity(0.45))]
                    let total = max(1, parts.reduce(0) { $0 + $1.1 })
                    GeometryReader { g in
                        HStack(spacing: 2) {
                            ForEach(parts, id: \.0) { p in
                                if p.1 > 0 { Capsule().fill(p.2).frame(width: max(4, g.size.width * CGFloat(p.1) / CGFloat(total))) }
                            }
                        }
                    }.frame(height: 8).clipShape(Capsule())
                    HStack {
                        ForEach(parts, id: \.0) { p in
                            HStack(spacing: 4) {
                                Circle().fill(p.2).frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(p.0).font(.system(size: 9)).foregroundStyle(.secondary)
                                    Text(fmtTokens(p.1)).font(.caption2.monospacedDigit())
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

struct NameList: View {
    let items: [NameStat], title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            let maxC = items.map(\.totals.cost).max() ?? 1
            ForEach(items) { i in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(i.name).font(.callout).lineLimit(1)
                        Spacer()
                        Text(fmtCost(i.totals.cost)).font(.callout.bold().monospacedDigit())
                    }
                    ProgressView(value: i.totals.cost, total: max(maxC, 0.0001)).tint(Theme.clay)
                    Text("\(fmtTokens(i.totals.active)) tok · cache read \(fmtTokens(i.totals.cacheRead)) · \(i.totals.messages) msgs · \(i.last.formatted(.relative(presentation: .named)))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if items.isEmpty { Text("No data").foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LogView: View {
    let s: Snapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent requests").font(.caption).foregroundStyle(.secondary)
            ForEach(s.recent, id: \.id) { e in
                HStack(alignment: .firstTextBaseline) {
                    Text(e.date.formatted(date: .omitted, time: .standard)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(e.project) · \(shortModel(e.model))").font(.caption).lineLimit(1)
                        Text("in \(fmtTokens(e.input)) · out \(fmtTokens(e.output)) · cache \(fmtTokens(e.cacheRead))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(fmtCost(e.cost)).font(.caption.monospacedDigit())
                }
                Divider()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
