import Foundation

struct Entry {
    let id: String
    let date: Date
    let model: String
    let project: String
    let session: String
    let fast: Bool
    let input: Int, output: Int
    /// Total cache writes; `cacheWrite1h` is the part written with the 1-hour TTL (billed at 2x input).
    let cacheWrite: Int, cacheWrite1h: Int
    let cacheRead: Int
    var cost: Double { Pricing.cost(self) }
}

struct Totals {
    var input = 0, output = 0, cacheWrite = 0, cacheRead = 0, messages = 0
    var cost = 0.0
    mutating func add(_ e: Entry) {
        input += e.input; output += e.output; cacheWrite += e.cacheWrite; cacheRead += e.cacheRead
        messages += 1; cost += e.cost
    }
    /// Tokens the model actually read fresh + wrote (excludes cache reads).
    var active: Int { input + output + cacheWrite }
    var all: Int { active + cacheRead }
    var cacheHitRate: Double {
        let d = Double(input + cacheRead + cacheWrite); return d == 0 ? 0 : Double(cacheRead) / d
    }
}

/// Anthropic API list prices, USD per million tokens. Edit to match your pricing.
/// Cache writes are 1.25x input (5-minute TTL) or 2x input (1-hour TTL); fast mode is 2x.
enum Pricing {
    struct Rate { let input, output, read: Double }
    /// Checked in order, first substring match wins, so more specific ids come first.
    static let table: [(String, Rate)] = [
        ("fable-5-2",   Rate(input: 8,    output: 40,   read: 0.20)),
        ("mythos-5-2",  Rate(input: 8,    output: 40,   read: 0.20)),
        ("fable-5-1",   Rate(input: 10,   output: 50,   read: 0.25)),
        ("mythos-5-1",  Rate(input: 10,   output: 50,   read: 0.25)),
        ("fable",       Rate(input: 10,   output: 50,   read: 1.00)),
        ("mythos",      Rate(input: 10,   output: 50,   read: 1.00)),
        ("opus-5-5",    Rate(input: 4,    output: 20,   read: 0.20)),
        ("opus-5",      Rate(input: 5,    output: 25,   read: 0.50)),
        ("opus-4-8",    Rate(input: 5,    output: 25,   read: 0.50)),
        ("opus-4-7",    Rate(input: 5,    output: 25,   read: 0.50)),
        ("opus-4-6",    Rate(input: 5,    output: 25,   read: 0.50)),
        ("opus-4-5",    Rate(input: 5,    output: 25,   read: 0.50)),
        ("opus",        Rate(input: 15,   output: 75,   read: 1.50)),  // Opus 4.1 and older
        ("sonnet-5-5",  Rate(input: 2,    output: 10,   read: 0.10)),
        ("sonnet-5",    Rate(input: 2,    output: 10,   read: 0.20)),
        ("haiku-5-5",   Rate(input: 0.10, output: 0.50, read: 0.01)),
        ("haiku-4",     Rate(input: 1,    output: 5,    read: 0.10)),
        ("3-5-haiku",   Rate(input: 0.80, output: 4,    read: 0.08)),
        ("haiku",       Rate(input: 0.25, output: 1.25, read: 0.03)),
    ]
    static let fallback = Rate(input: 3, output: 15, read: 0.30) // Sonnet 4.x / 3.x

    static func rate(_ model: String, prompt: Int) -> Rate {
        let m = model.lowercased()
        // Haiku 5.5 is priced higher for prompts over 100K tokens.
        if m.contains("haiku-5-5"), prompt > 100_000 { return Rate(input: 0.50, output: 2.50, read: 0.05) }
        return table.first { m.contains($0.0) }?.1 ?? fallback
    }
    static func cost(_ e: Entry) -> Double {
        let r = rate(e.model, prompt: e.input + e.cacheWrite + e.cacheRead)
        let w5 = e.cacheWrite - e.cacheWrite1h
        let usd = Double(e.input) * r.input + Double(e.output) * r.output + Double(e.cacheRead) * r.read
            + Double(w5) * r.input * 1.25 + Double(e.cacheWrite1h) * r.input * 2
        return usd / 1_000_000 * (e.fast ? 2 : 1)
    }
}

func shortModel(_ m: String) -> String {
    var s = m.replacingOccurrences(of: "claude-", with: "")
    if let r = s.range(of: #"-\d{8}$"#, options: .regularExpression) { s.removeSubrange(r) }
    return s
}

enum Loader {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    nonisolated(unsafe) static var cache: [String: (Date, [Entry])] = [:]
    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static let iso2 = ISO8601DateFormatter()

    static func loadAll() -> [Entry] {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var all: [Entry] = []
        var seen = Set<String>()
        var live = Set<String>()
        for case let url as URL in en where url.pathExtension == "jsonl" {
            let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            live.insert(url.path)
            let entries: [Entry]
            if let c = cache[url.path], c.0 == mod { entries = c.1 }
            else { entries = parse(url); cache[url.path] = (mod, entries) }
            for e in entries where seen.insert(e.id).inserted { all.append(e) }
        }
        cache = cache.filter { live.contains($0.key) }
        return all.sorted { $0.date < $1.date }
    }

    static func parse(_ url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        var out: [Entry] = []
        let fallbackProject = url.deletingLastPathComponent().lastPathComponent
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard line.count > 20, line.range(of: Data(#""usage""#.utf8)) != nil,
                  let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  o["type"] as? String == "assistant",
                  let msg = o["message"] as? [String: Any],
                  let u = msg["usage"] as? [String: Any],
                  let ts = o["timestamp"] as? String,
                  let d = iso.date(from: ts) ?? iso2.date(from: ts) else { continue }
            let model = msg["model"] as? String ?? "unknown"
            if model == "<synthetic>" { continue }
            let id = (msg["id"] as? String ?? UUID().uuidString) + "|" + (o["requestId"] as? String ?? "")
            let cwd = o["cwd"] as? String
            let project = cwd.map { ($0 as NSString).lastPathComponent } ?? fallbackProject
            let cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
            let breakdown = u["cache_creation"] as? [String: Any]
            out.append(Entry(id: id, date: d, model: model, project: project,
                             session: o["sessionId"] as? String ?? url.deletingPathExtension().lastPathComponent,
                             fast: u["speed"] as? String == "fast",
                             input: u["input_tokens"] as? Int ?? 0, output: u["output_tokens"] as? Int ?? 0,
                             cacheWrite: cacheWrite,
                             cacheWrite1h: min(cacheWrite, breakdown?["ephemeral_1h_input_tokens"] as? Int ?? 0),
                             cacheRead: u["cache_read_input_tokens"] as? Int ?? 0))
        }
        return out
    }
}

struct Block { let start: Date; let end: Date; var totals: Totals; var active: Bool }
struct DayStat: Identifiable { let day: Date; var totals: Totals; var id: Date { day } }
struct NameStat: Identifiable { let name: String; var totals: Totals; var last: Date; var id: String { name } }

struct Snapshot {
    var today = Totals(), week = Totals(), month = Totals(), all = Totals()
    var days: [DayStat] = []
    var projects: [NameStat] = []
    var models: [NameStat] = []
    var sessions: [NameStat] = []
    var recent: [Entry] = []
    var block: Block?
    var updated = Date()

    static func build(_ es: [Entry]) -> Snapshot {
        var s = Snapshot()
        let cal = Calendar.current, now = Date()
        let sod = cal.startOfDay(for: now)
        let wk = cal.date(byAdding: .day, value: -6, to: sod)!
        let mo = cal.date(byAdding: .day, value: -29, to: sod)!
        var days: [Date: Totals] = [:]
        var proj: [String: NameStat] = [:], mod: [String: NameStat] = [:], ses: [String: NameStat] = [:]
        for e in es {
            s.all.add(e)
            if e.date >= sod { s.today.add(e) }
            if e.date >= wk { s.week.add(e) }
            guard e.date >= mo else { continue }
            s.month.add(e)
            days[cal.startOfDay(for: e.date), default: Totals()].add(e)
            func bump(_ d: inout [String: NameStat], _ k: String, _ name: String) {
                var v = d[k] ?? NameStat(name: name, totals: Totals(), last: e.date)
                v.totals.add(e); v.last = max(v.last, e.date); d[k] = v
            }
            bump(&proj, e.project, e.project); bump(&mod, e.model, shortModel(e.model))
            bump(&ses, e.session, "\(e.project) · \(e.session.prefix(6))")
        }
        for i in 0..<30 {
            let d = cal.date(byAdding: .day, value: -29 + i, to: sod)!
            s.days.append(DayStat(day: d, totals: days[d] ?? Totals()))
        }
        s.projects = proj.values.sorted { $0.totals.cost > $1.totals.cost }
        s.models = mod.values.sorted { $0.totals.cost > $1.totals.cost }
        s.sessions = ses.values.sorted { $0.last > $1.last }
        s.recent = Array(es.suffix(40).reversed())
        // 5-hour rolling billing blocks, anchored at the hour of the first message.
        var cur: Block?
        for e in es where e.date >= now.addingTimeInterval(-24 * 3600) {
            if let b = cur, e.date < b.end { cur!.totals.add(e); _ = b } else {
                let start = cal.dateInterval(of: .hour, for: e.date)!.start
                var t = Totals(); t.add(e)
                cur = Block(start: start, end: start.addingTimeInterval(5 * 3600), totals: t, active: false)
            }
        }
        if var b = cur, b.end > now { b.active = true; s.block = b }
        return s
    }
}
