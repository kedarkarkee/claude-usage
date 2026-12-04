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

struct Card: View {
    let title: String, t: Totals
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(fmtCost(t.cost)).font(.title3.bold().monospacedDigit())
            Text("\(fmtTokens(t.active)) tok · \(t.messages) msgs").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct Overview: View {
    let s: Snapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let b = s.block {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("Current 5-hour window", systemImage: "timer").font(.caption.bold())
                        Spacer()
                        Text("resets \(b.end.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(1, Date().timeIntervalSince(b.start) / (5 * 3600)))
                    Text("\(fmtTokens(b.totals.active)) tokens · \(fmtCost(b.totals.cost)) · \(b.totals.messages) msgs")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("No active 5-hour window").font(.caption).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { Card(title: "Today", t: s.today); Card(title: "Last 7 days", t: s.week) }
                GridRow { Card(title: "Last 30 days", t: s.month); Card(title: "All time", t: s.all) }
            }
            Text("Daily cost · 30 days").font(.caption).foregroundStyle(.secondary)
            Chart(s.days) { d in
                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Cost", d.totals.cost))
                    .foregroundStyle(Color.orange.gradient)
            }
            .chartYAxis { AxisMarks(position: .leading) { AxisValueLabel(format: FloatingPointFormatStyle<Double>.Currency(code: "USD").precision(.fractionLength(0))) } }
            .frame(height: 110)
            Text("Today's token breakdown").font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 4) {
                row("Input", s.today.input); row("Output", s.today.output)
                row("Cache write", s.today.cacheWrite); row("Cache read", s.today.cacheRead)
                HStack { Text("Cache hit rate").font(.caption); Spacer()
                    Text(String(format: "%.0f%%", s.today.cacheHitRate * 100)).font(.caption.monospacedDigit()) }
            }
        }
    }
    func row(_ n: String, _ v: Int) -> some View {
        HStack { Text(n).font(.caption); Spacer(); Text(fmtTokens(v)).font(.caption.monospacedDigit()) }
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
                    ProgressView(value: i.totals.cost, total: max(maxC, 0.0001)).tint(.orange)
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
