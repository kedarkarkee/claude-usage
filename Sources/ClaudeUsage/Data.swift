import Foundation

struct Entry {
    let id: String
    let date: Date
    let model: String
    let project: String
    let session: String
    let input: Int, output: Int, cacheWrite: Int, cacheRead: Int
    var cost: Double { Pricing.cost(model: model, input: input, output: output, cacheWrite: cacheWrite, cacheRead: cacheRead) }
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

/// USD per million tokens. Estimates only; edit to match your plan/pricing.
enum Pricing {
    struct Rate { let input, output, write, read: Double }
    static func rate(_ model: String) -> Rate {
        let m = model.lowercased()
        if m.contains("opus")   { return Rate(input: 15, output: 75, write: 18.75, read: 1.5) }
        if m.contains("haiku")  { return Rate(input: 1,  output: 5,  write: 1.25,  read: 0.1) }
        return Rate(input: 3, output: 15, write: 3.75, read: 0.3) // sonnet / default
    }
    static func cost(model: String, input: Int, output: Int, cacheWrite: Int, cacheRead: Int) -> Double {
        let r = rate(model)
        return (Double(input) * r.input + Double(output) * r.output + Double(cacheWrite) * r.write + Double(cacheRead) * r.read) / 1_000_000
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
            out.append(Entry(id: id, date: d, model: model, project: project,
                             session: o["sessionId"] as? String ?? url.deletingPathExtension().lastPathComponent,
                             input: u["input_tokens"] as? Int ?? 0, output: u["output_tokens"] as? Int ?? 0,
                             cacheWrite: u["cache_creation_input_tokens"] as? Int ?? 0,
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
