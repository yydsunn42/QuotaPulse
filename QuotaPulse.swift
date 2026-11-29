import Cocoa
import SwiftUI

// MARK: - Data Models (CodexBar Usage JSON)

struct CodexBarEntry: Decodable {
    let provider: String
    let source: String?
    let usage: UsagePayload?
    let error: ErrorPayload?
}

struct ErrorPayload: Decodable {
    let message: String?
}

struct UsagePayload: Decodable {
    let loginMethod: String?
    let identity: IdentityPayload?
    let primary: RateWindow?
    let secondary: RateWindow?
    let extraRateWindows: [ExtraRateWindow]?
    let updatedAt: String?
}

struct IdentityPayload: Decodable {
    let loginMethod: String?
}

struct RateWindow: Decodable {
    let usedPercent: Double?
    let resetsAt: String?
    let resetDescription: String?
    let windowMinutes: Int?
}

struct ExtraRateWindow: Decodable {
    let id: String
    let title: String
    let window: RateWindow
}

// MARK: - Data Models (CodexBar Cost JSON)

struct CostSummary: Equatable {
    let todayTokens: Int
    let todayCost: Double
    let weekTokens: Int
    let weekCost: Double
    let monthTokens: Int
    let monthCost: Double
}

struct CostEntryJSON: Decodable {
    let provider: String?
    let last30DaysTokens: Int?
    let totals: CostTotalsJSON?
    let daily: [CostDailyJSON]?
}

struct CostTotalsJSON: Decodable {
    let totalTokens: Int?
    let totalCost: Double?
}

struct CostDailyJSON: Decodable {
    let date: String
    let totalTokens: Int?
    let totalCost: Double?
}

// MARK: - Display Model

enum ProviderKind: String {
    case codex
    case antigravityGemini
    case antigravityThirdParty
    case geminiWeb
    case other
}

struct QuotaItem: Identifiable, Equatable {
    let id: String
    let kind: ProviderKind
    let title: String
    let badge: String?
    let primaryLabel: String
    let primaryUsed: Double?       // 0...100
    let primaryResetsAt: Date?
    let primaryResetText: String?
    let secondaryLabel: String?
    let secondaryUsed: Double?     // 0...100
    let secondaryResetsAt: Date?
    let secondaryResetText: String?
    let costSummary: CostSummary?
    let errorMessage: String?
    let updatedAt: Date

    var isError: Bool { errorMessage != nil && primaryUsed == nil }

    var displayPercentText: String {
        if isError { return "!" }
        let val = Int((primaryUsed ?? 0).rounded())
        return "\(val)%"
    }

    /// Weekly reset remaining time progress: 1.0 when 7 full days remain, 0.0 when about to reset
    var weeklyTimeRemainingProgress: Double? {
        guard let resetsAt = secondaryResetsAt,
              resetsAt.timeIntervalSince1970 >= 1_577_836_800 else {
            return nil
        }
        let weekSeconds: Double = 7 * 86400
        let remaining = max(0, resetsAt.timeIntervalSinceNow)
        return max(0.0, min(1.0, remaining / weekSeconds))
    }
}

// MARK: - Formatters & Colors

func usageColor(for percent: Double?) -> Color {
    guard let p = percent else { return Color.gray.opacity(0.4) }
    if p >= 80 { return Color(red: 0.94, green: 0.27, blue: 0.27) }       // Red
    if p >= 50 { return Color(red: 0.96, green: 0.72, blue: 0.16) }       // Amber
    return Color(red: 0.16, green: 0.84, blue: 0.49)                      // Emerald Green
}

func formatTokens(_ count: Int) -> String {
    let d = Double(count)
    if d >= 1_000_000_000 {
        return String(format: "%.1fB", d / 1_000_000_000)
    } else if d >= 1_000_000 {
        return String(format: "%.1fM", d / 1_000_000)
    } else if d >= 1_000 {
        return String(format: "%.1fK", d / 1_000)
    }
    return "\(count)"
}

func formatCost(_ amount: Double) -> String {
    if amount >= 100 {
        return String(format: "$%.0f", amount)
    }
    return String(format: "$%.2f", amount)
}

func parseISO8601(_ str: String?) -> Date? {
    guard let str = str else { return nil }
    let f1 = ISO8601DateFormatter()
    f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f1.date(from: str) { return d }
    let f2 = ISO8601DateFormatter()
    f2.formatOptions = [.withInternetDateTime]
    return f2.date(from: str)
}

func formatResetCountdown(_ date: Date?, fallback: String?) -> String {
    guard let date = date else { return fallback ?? "" }
    // Ignore sentinel/epoch timestamps (e.g. 1970-01-01T00:00:00Z when window is already full/reset)
    if date.timeIntervalSince1970 < 1_577_836_800 {
        return "满额可用"
    }
    let now = Date()
    let diff = Int(date.timeIntervalSince(now))
    if diff <= 0 {
        return "已重置"
    }

    let timeFormatter = DateFormatter()
    timeFormatter.locale = Locale(identifier: "zh_CN")
    timeFormatter.dateFormat = "MM/dd HH:mm"
    let timeStr = timeFormatter.string(from: date)

    let days = diff / 86400
    let hours = (diff % 86400) / 3600
    let mins = (diff % 3600) / 60

    var parts: [String] = []
    if days > 0 { parts.append("\(days)天") }
    if hours > 0 { parts.append("\(hours)小时") }
    if days == 0 && mins > 0 { parts.append("\(mins)分") }
    if parts.isEmpty { parts.append("即将") }
    return "\(timeStr) 重置 (\(parts.joined()))"
}

func formatRelativeUpdated(_ date: Date) -> String {
    let diff = Int(Date().timeIntervalSince(date))
    if diff < 60 { return "刚刚" }
    if diff < 3600 { return "\(diff / 60) 分钟前" }
    return "\(diff / 3600) 小时前"
}

// MARK: - Store

@MainActor
final class QuotaStore: ObservableObject {
    @Published var items: [QuotaItem] = []
    @Published var isLoading: Bool = false
    @Published var lastUpdated: Date? = nil
    @Published var hoveredItemID: String? = nil {
        didSet {
            onHoverChange?(hoveredItemID != nil)
        }
    }

    var onHoverChange: ((Bool) -> Void)?
    var isHoveringCard: Bool = false
    var isHoveringDock: Bool = false
    private var hideTask: DispatchWorkItem? = nil
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func setHoveredItem(_ id: String?) {
        hideTask?.cancel()
        hoveredItemID = id
    }

    func toggleHoveredItem(_ id: String) {
        hideTask?.cancel()
        hoveredItemID = (hoveredItemID == id) ? nil : id
    }

    func cancelHide() {
        hideTask?.cancel()
    }

    func scheduleHideCheck() {
        hideTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self = self else { return }
                if !self.isHoveringDock && !self.isHoveringCard {
                    self.hoveredItemID = nil
                }
            }
        }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: task)
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true

        DispatchQueue.global(qos: .userInitiated).async {
            let group = DispatchGroup()
            var usageOutput: Data? = nil
            var codexCost: CostSummary? = nil
            var agyCost: CostSummary? = nil

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                usageOutput = Self.runCodexBarCLI(args: ["usage", "--format", "json"])
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                if let d = Self.runCodexBarCLI(args: ["cost", "--provider", "codex", "--format", "json"]) {
                    codexCost = Self.parseCostSummary(from: d)
                }
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                if let d = Self.runCodexBarCLI(args: ["cost", "--provider", "antigravity", "--format", "json"]) {
                    agyCost = Self.parseCostSummary(from: d)
                }
                group.leave()
            }

            group.wait()

            let widgetMap = Self.readCodexBarWidgetSnapshot()
            let costMap: [String: CostSummary] = [
                "codex": codexCost,
                "antigravity": agyCost
            ].compactMapValues { $0 }

            let parsed = Self.parseEntries(from: usageOutput, widgetFallback: widgetMap, costMap: costMap)

            DispatchQueue.main.async {
                if !parsed.isEmpty {
                    self.items = parsed
                }
                self.lastUpdated = Date()
                self.isLoading = false
            }
        }
    }

    private nonisolated static func runCodexBarCLI(args: [String]) -> Data? {
        let candidates = [
            "/opt/homebrew/bin/codexbar",
            "/usr/local/bin/codexbar"
        ]
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binary)
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        proc.environment = env

        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return data
        } catch {
            return nil
        }
    }

    private nonisolated static func parseCostSummary(from data: Data) -> CostSummary? {
        // Strip any leading non-JSON text if stderr leaked or prefix exists
        guard let str = String(data: data, encoding: .utf8),
              let bracketIdx = str.firstIndex(of: "["),
              let jsonData = String(str[bracketIdx...]).data(using: .utf8),
              let entries = try? JSONDecoder().decode([CostEntryJSON].self, from: jsonData),
              let first = entries.first else {
            return nil
        }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone.current
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekCutoff = cal.date(byAdding: .day, value: -6, to: today) ?? today
        let todayStr = df.string(from: today)

        var todayTokens = 0
        var todayCost = 0.0
        var weekTokens = 0
        var weekCost = 0.0
        var dailyTotalTokens = 0
        var dailyTotalCost = 0.0

        for day in first.daily ?? [] {
            let t = day.totalTokens ?? 0
            let c = day.totalCost ?? 0.0
            dailyTotalTokens += t
            dailyTotalCost += c
            if day.date == todayStr {
                todayTokens += t
                todayCost += c
            }
            if let d = df.date(from: day.date), d >= weekCutoff {
                weekTokens += t
                weekCost += c
            }
        }

        let monthTokens = first.last30DaysTokens ?? first.totals?.totalTokens ?? dailyTotalTokens
        let monthCost = first.totals?.totalCost ?? dailyTotalCost

        if monthTokens == 0 && monthCost == 0 && todayTokens == 0 {
            return nil
        }

        return CostSummary(
            todayTokens: todayTokens,
            todayCost: todayCost,
            weekTokens: weekTokens,
            weekCost: weekCost,
            monthTokens: monthTokens,
            monthCost: monthCost
        )
    }

    private nonisolated static func parseFlexibleDate(_ value: Any?) -> Date? {
        if let str = value as? String {
            return parseISO8601(str)
        }
        if let num = value as? Double {
            if num > 1_400_000_000 {
                return Date(timeIntervalSince1970: num)
            } else if num > 500_000_000 {
                return Date(timeIntervalSinceReferenceDate: num)
            }
        }
        return nil
    }

    private nonisolated static func extractWindow(from dict: [String: Any]?) -> (used: Double?, resetsAt: Date?, resetText: String?) {
        guard let d = dict else { return (nil, nil, nil) }
        let used = (d["usedPercent"] as? Double) ?? (d["usedPercent"] as? Int).map(Double.init)
        let resetsAt = parseFlexibleDate(d["resetsAt"])
        let resetText = d["resetDescription"] as? String
        return (used, resetsAt, resetText)
    }

    private nonisolated static func readCodexBarWidgetSnapshot() -> [String: [String: Any]] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/Library/Group Containers/Y5PE65HELJ.com.steipete.codexbar/widget-snapshot.json",
            "\(home)/Library/Group Containers/group.com.steipete.codexbar/widget-snapshot.json"
        ]

        var snapshotData: Data? = nil
        for path in candidates {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty {
                snapshotData = data
                break
            }
        }

        guard let data = snapshotData,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]] else {
            return [:]
        }

        var map: [String: [String: Any]] = [:]
        for entry in entries {
            if let provider = (entry["provider"] as? String)?.lowercased() {
                map[provider] = entry
            }
        }
        return map
    }

    private nonisolated static func parseEntries(
        from data: Data?,
        widgetFallback: [String: [String: Any]],
        costMap: [String: CostSummary]
    ) -> [QuotaItem] {
        guard let data = data, !data.isEmpty else { return [] }
        let now = Date()
        guard let entries = try? JSONDecoder().decode([CodexBarEntry].self, from: data) else {
            return []
        }

        var result: [QuotaItem] = []

        for entry in entries {
            let plan = entry.usage?.loginMethod ?? entry.usage?.identity?.loginMethod
            let updated = parseISO8601(entry.usage?.updatedAt) ?? now

            switch entry.provider.lowercased() {
            case "codex":
                result.append(QuotaItem(
                    id: "codex",
                    kind: .codex,
                    title: "Codex 用量",
                    badge: plan ?? "codex",
                    primaryLabel: "5 hours",
                    primaryUsed: entry.usage?.primary?.usedPercent,
                    primaryResetsAt: parseISO8601(entry.usage?.primary?.resetsAt),
                    primaryResetText: entry.usage?.primary?.resetDescription,
                    secondaryLabel: entry.usage?.secondary != nil ? "7 days" : nil,
                    secondaryUsed: entry.usage?.secondary?.usedPercent,
                    secondaryResetsAt: parseISO8601(entry.usage?.secondary?.resetsAt),
                    secondaryResetText: entry.usage?.secondary?.resetDescription,
                    costSummary: costMap["codex"],
                    errorMessage: entry.error?.message,
                    updatedAt: updated
                ))

            case "antigravity":
                let extras = entry.usage?.extraRateWindows ?? []
                let gemini5h = extras.first(where: { $0.id.contains("gemini-5h") })?.window ?? entry.usage?.primary
                let geminiWk = extras.first(where: { $0.id.contains("gemini-weekly") })?.window
                let third5h = extras.first(where: { $0.id.contains("3p-5h") })?.window ?? entry.usage?.secondary
                let thirdWk = extras.first(where: { $0.id.contains("3p-weekly") })?.window

                result.append(QuotaItem(
                    id: "antigravity-gemini",
                    kind: .antigravityGemini,
                    title: "Gemini 用量",
                    badge: "Antigravity",
                    primaryLabel: "5 hours",
                    primaryUsed: gemini5h?.usedPercent,
                    primaryResetsAt: parseISO8601(gemini5h?.resetsAt),
                    primaryResetText: gemini5h?.resetDescription,
                    secondaryLabel: geminiWk != nil ? "7 days" : nil,
                    secondaryUsed: geminiWk?.usedPercent,
                    secondaryResetsAt: parseISO8601(geminiWk?.resetsAt),
                    secondaryResetText: geminiWk?.resetDescription,
                    costSummary: costMap["antigravity"],
                    errorMessage: entry.error?.message,
                    updatedAt: updated
                ))

                if third5h != nil {
                    result.append(QuotaItem(
                        id: "antigravity-3p",
                        kind: .antigravityThirdParty,
                        title: "Claude / GPT 用量",
                        badge: "Antigravity",
                        primaryLabel: "5 hours",
                        primaryUsed: third5h?.usedPercent,
                        primaryResetsAt: parseISO8601(third5h?.resetsAt),
                        primaryResetText: third5h?.resetDescription,
                        secondaryLabel: thirdWk != nil ? "7 days" : nil,
                        secondaryUsed: thirdWk?.usedPercent,
                        secondaryResetsAt: parseISO8601(thirdWk?.resetsAt),
                        secondaryResetText: thirdWk?.resetDescription,
                        costSummary: costMap["antigravity"],
                        errorMessage: entry.error?.message,
                        updatedAt: updated
                    ))
                }

            case "gemini":
                if entry.usage?.primary?.usedPercent != nil {
                    result.append(QuotaItem(
                        id: "gemini-web",
                        kind: .geminiWeb,
                        title: "Gemini Web 用量",
                        badge: plan ?? "Web",
                        primaryLabel: "5 hours",
                        primaryUsed: entry.usage?.primary?.usedPercent,
                        primaryResetsAt: parseISO8601(entry.usage?.primary?.resetsAt),
                        primaryResetText: entry.usage?.primary?.resetDescription,
                        secondaryLabel: entry.usage?.secondary != nil ? "7 days" : nil,
                        secondaryUsed: entry.usage?.secondary?.usedPercent,
                        secondaryResetsAt: parseISO8601(entry.usage?.secondary?.resetsAt),
                        secondaryResetText: entry.usage?.secondary?.resetDescription,
                        costSummary: nil,
                        errorMessage: nil,
                        updatedAt: updated
                    ))
                } else if let wf = widgetFallback["gemini"] {
                    let usageDict = (wf["usage"] as? [String: Any]) ?? wf
                    let p = extractWindow(from: usageDict["primary"] as? [String: Any])
                    let s = extractWindow(from: usageDict["secondary"] as? [String: Any])
                    let wUpdated = parseFlexibleDate(wf["updatedAt"] ?? usageDict["updatedAt"]) ?? now
                    let wPlan = (wf["loginMethod"] as? String) ?? (usageDict["loginMethod"] as? String) ?? "Web"
                    if p.used != nil {
                        result.append(QuotaItem(
                            id: "gemini-web",
                            kind: .geminiWeb,
                            title: "Gemini Web 用量",
                            badge: wPlan,
                            primaryLabel: "5 hours",
                            primaryUsed: p.used,
                            primaryResetsAt: p.resetsAt,
                            primaryResetText: p.resetText,
                            secondaryLabel: s.used != nil ? "7 days" : nil,
                            secondaryUsed: s.used,
                            secondaryResetsAt: s.resetsAt,
                            secondaryResetText: s.resetText,
                            costSummary: nil,
                            errorMessage: nil,
                            updatedAt: wUpdated
                        ))
                    } else {
                        result.append(QuotaItem(
                            id: "gemini-web",
                            kind: .geminiWeb,
                            title: "Gemini Web 用量",
                            badge: "Web",
                            primaryLabel: "5 hours",
                            primaryUsed: nil,
                            primaryResetsAt: nil,
                            primaryResetText: nil,
                            secondaryLabel: nil,
                            secondaryUsed: nil,
                            secondaryResetsAt: nil,
                            secondaryResetText: nil,
                            costSummary: nil,
                            errorMessage: entry.error?.message,
                            updatedAt: updated
                        ))
                    }
                } else {
                    result.append(QuotaItem(
                        id: "gemini-web",
                        kind: .geminiWeb,
                        title: "Gemini Web 用量",
                        badge: "Web",
                        primaryLabel: "5 hours",
                        primaryUsed: nil,
                        primaryResetsAt: nil,
                        primaryResetText: nil,
                        secondaryLabel: nil,
                        secondaryUsed: nil,
                        secondaryResetsAt: nil,
                        secondaryResetText: nil,
                        costSummary: nil,
                        errorMessage: entry.error?.message,
                        updatedAt: updated
                    ))
                }

            default:
                result.append(QuotaItem(
                    id: entry.provider,
                    kind: .other,
                    title: "\(entry.provider.capitalized) 用量",
                    badge: plan,
                    primaryLabel: "5 hours",
                    primaryUsed: entry.usage?.primary?.usedPercent,
                    primaryResetsAt: parseISO8601(entry.usage?.primary?.resetsAt),
                    primaryResetText: entry.usage?.primary?.resetDescription,
                    secondaryLabel: entry.usage?.secondary != nil ? "7 days" : nil,
                    secondaryUsed: entry.usage?.secondary?.usedPercent,
                    secondaryResetsAt: parseISO8601(entry.usage?.secondary?.resetsAt),
                    secondaryResetText: entry.usage?.secondary?.resetDescription,
                    costSummary: nil,
                    errorMessage: entry.error?.message,
                    updatedAt: updated
                ))
            }
        }

        return result
    }
}

// MARK: - Brand Vector Icons

struct OpenAILogoView: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { i in
                Capsule()
                    .stroke(Color.white, lineWidth: max(1.1, size * 0.095))
                    .frame(width: size * 0.34, height: size * 0.62)
                    .offset(x: size * 0.14, y: -size * 0.14)
                    .rotationEffect(.degrees(Double(i) * 60))
            }
        }
        .frame(width: size, height: size)
    }
}

struct GeminiStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        let cy = rect.midY
        var p = Path()
        p.move(to: CGPoint(x: cx, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: cy), control: CGPoint(x: cx + w * 0.08, y: cy - h * 0.08))
        p.addQuadCurve(to: CGPoint(x: cx, y: rect.maxY), control: CGPoint(x: cx + w * 0.08, y: cy + h * 0.08))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: cy), control: CGPoint(x: cx - w * 0.08, y: cy + h * 0.08))
        p.addQuadCurve(to: CGPoint(x: cx, y: rect.minY), control: CGPoint(x: cx - w * 0.08, y: cy - h * 0.08))
        p.closeSubpath()
        return p
    }
}

struct AntigravityArchShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + w * 0.14, y: rect.maxY - h * 0.10))
        p.addCurve(
            to: CGPoint(x: rect.midX, y: rect.minY + h * 0.12),
            control1: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.38),
            control2: CGPoint(x: rect.midX - w * 0.14, y: rect.minY + h * 0.12)
        )
        p.addCurve(
            to: CGPoint(x: rect.maxX - w * 0.14, y: rect.maxY - h * 0.10),
            control1: CGPoint(x: rect.midX + w * 0.14, y: rect.minY + h * 0.12),
            control2: CGPoint(x: rect.maxX - w * 0.28, y: rect.minY + h * 0.38)
        )
        return p
    }
}

struct ClaudeSunburstView: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                Capsule()
                    .fill(Color(red: 0.87, green: 0.49, blue: 0.35))
                    .frame(width: max(1.2, size * 0.11), height: size * 0.46)
                    .offset(y: -size * 0.26)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
            Circle()
                .fill(Color(red: 0.87, green: 0.49, blue: 0.35))
                .frame(width: size * 0.26, height: size * 0.26)
        }
        .frame(width: size, height: size)
    }
}

struct ProviderGlyph: View {
    let kind: ProviderKind
    let size: CGFloat

    var body: some View {
        switch kind {
        case .codex:
            OpenAILogoView(size: size)
        case .antigravityGemini:
            AntigravityArchShape()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 0.26, green: 0.52, blue: 0.96),
                            Color(red: 0.20, green: 0.66, blue: 0.33),
                            Color(red: 0.98, green: 0.74, blue: 0.02),
                            Color(red: 0.92, green: 0.26, blue: 0.21)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: max(2.2, size * 0.22), lineCap: .round, lineJoin: .round)
                )
                .frame(width: size, height: size)
        case .antigravityThirdParty:
            ClaudeSunburstView(size: size)
        case .geminiWeb:
            GeminiStarShape()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.30, green: 0.56, blue: 1.0),
                            Color(red: 0.58, green: 0.42, blue: 0.98),
                            Color(red: 0.85, green: 0.40, blue: 0.62)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
        case .other:
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.8, weight: .semibold))
                .foregroundColor(.white)
        }
    }
}

// MARK: - Translucent Frosted Glass Helper

struct FrostedGlassBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - Concentric Ring Item View

struct RingItemView: View {
    let item: QuotaItem
    let isHovered: Bool

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                // Outermost thin ring: 7-day reset remaining time (100% = 7 days left, 0% = about to reset)
                // Color follows the same urgency scale: >50% left green, 20%-50% amber, <20% red
                if let timeRemaining = item.weeklyTimeRemainingProgress {
                    Circle()
                        .stroke(Color.white.opacity(0.08), lineWidth: 1.8)
                        .frame(width: 46, height: 46)

                    if timeRemaining > 0.005 {
                        Circle()
                            .trim(from: 0, to: CGFloat(timeRemaining))
                            .stroke(
                                usageColor(for: (1.0 - timeRemaining) * 100.0),
                                style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 46, height: 46)
                    }
                }

                // Middle ring track (5h)
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 3.4)
                    .frame(width: 38, height: 38)

                // Outer progress (5h)
                if !item.isError, let p = item.primaryUsed, p > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.015, min(1.0, p / 100.0))))
                        .stroke(
                            usageColor(for: p),
                            style: StrokeStyle(lineWidth: 3.4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: 38, height: 38)
                } else if item.isError {
                    Circle()
                        .stroke(Color.red.opacity(0.65), lineWidth: 3.0)
                        .frame(width: 38, height: 38)
                }

                // Inner track (7d)
                if let s = item.secondaryUsed {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 3.0)
                        .frame(width: 27, height: 27)

                    if s > 0 {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(0.015, min(1.0, s / 100.0))))
                            .stroke(
                                usageColor(for: s),
                                style: StrokeStyle(lineWidth: 3.0, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 27, height: 27)
                    }
                }

                // Center dark badge
                Circle()
                    .fill(Color.black.opacity(0.45))
                    .frame(width: 20, height: 20)

                ProviderGlyph(kind: item.kind, size: 12)
            }
            .scaleEffect(isHovered ? 1.07 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovered)

            Text(item.displayPercentText)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundColor(item.isError ? Color(red: 0.95, green: 0.35, blue: 0.35) : .white)
                .monospacedDigit()
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.12) : Color.clear)
        )
    }
}

// MARK: - Segmented Progress Bar

struct SegmentedBar: View {
    let percent: Double
    let segments: Int = 10

    var body: some View {
        let clamped = max(0, min(100, percent))
        let exactFilled = (clamped / 100.0) * Double(segments)
        let color = usageColor(for: clamped)

        HStack(spacing: 4) {
            ForEach(0..<segments, id: \.self) { idx in
                let fill = max(0, min(1, exactFilled - Double(idx)))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                        if fill > 0 {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(color)
                                .frame(width: geo.size.width * CGFloat(fill))
                        }
                    }
                }
                .frame(height: 7)
            }
        }
    }
}

// MARK: - Cost Footer Grid (Today / 7d / 30d)

struct CostFooterView: View {
    let cost: CostSummary

    var body: some View {
        HStack(spacing: 0) {
            costColumn(label: "今日", tokens: cost.todayTokens, amount: cost.todayCost)
            Spacer(minLength: 8)
            costColumn(label: "7 天", tokens: cost.weekTokens, amount: cost.weekCost)
            Spacer(minLength: 8)
            costColumn(label: "30 天", tokens: cost.monthTokens, amount: cost.monthCost)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }

    private func costColumn(label: String, tokens: Int, amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color.white.opacity(0.50))
            Text(formatTokens(tokens))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
            Text(formatCost(amount))
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundColor(Color.white.opacity(0.60))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Detail Popover Card

struct DetailCardView: View {
    let item: QuotaItem
    let isLoading: Bool
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Header
            HStack(spacing: 8) {
                ProviderGlyph(kind: item.kind, size: 17)
                Text(item.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if let badge = item.badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }

                Spacer()

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.7))
                        .rotationEffect(.degrees(isLoading ? 360 : 0))
                        .animation(isLoading ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: isLoading)
                }
                .buttonStyle(.plain)
                .help("刷新额度")
            }

            // Unified Subtitle (no email)
            Text("更新于 \(formatRelativeUpdated(item.updatedAt))")
                .font(.system(size: 11.5))
                .foregroundColor(Color.white.opacity(0.50))

            if item.isError, let err = item.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundColor(Color(red: 0.96, green: 0.42, blue: 0.42))
                            .font(.system(size: 13))
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(red: 0.98, green: 0.52, blue: 0.52))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("打开系统隐私设置") {
                        onOpenSettings()
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.14)))
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.red.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.red.opacity(0.35), lineWidth: 1)
                        )
                )
            } else {
                // Primary window (5 hours)
                if let primaryUsed = item.primaryUsed {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.primaryLabel)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("剩余 \(max(0, 100 - Int(primaryUsed.rounded())))%")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(usageColor(for: primaryUsed))
                        }

                        SegmentedBar(percent: primaryUsed)

                        HStack {
                            Text("已用 \(Int(primaryUsed.rounded()))%")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color.white.opacity(0.75))
                            Spacer()
                            Text(formatResetCountdown(item.primaryResetsAt, fallback: item.primaryResetText))
                                .font(.system(size: 11.5))
                                .foregroundColor(Color.white.opacity(0.55))
                        }
                    }
                }

                // Secondary window (7 days)
                if let secLabel = item.secondaryLabel, let secUsed = item.secondaryUsed {
                    Divider().background(Color.white.opacity(0.10))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(secLabel)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("剩余 \(max(0, 100 - Int(secUsed.rounded())))%")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(usageColor(for: secUsed))
                        }

                        SegmentedBar(percent: secUsed)

                        HStack {
                            Text("已用 \(Int(secUsed.rounded()))%")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color.white.opacity(0.75))
                            Spacer()
                            Text(formatResetCountdown(item.secondaryResetsAt, fallback: item.secondaryResetText))
                                .font(.system(size: 11.5))
                                .foregroundColor(Color.white.opacity(0.55))
                        }
                    }
                }

                // Token & Cost Footer (Today / 7d / 30d)
                if let cost = item.costSummary {
                    Divider().background(Color.white.opacity(0.10))
                    CostFooterView(cost: cost)
                }
            }
        }
        .padding(14)
        .frame(width: 276)
        .background(
            ZStack {
                FrostedGlassBackground(material: .hudWindow)
                Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.45)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
        )
    }
}

// MARK: - Combined Floating Overlay Root View

struct FloatingSidebarView: View {
    @ObservedObject var store: QuotaStore
    let onDragDelta: (CGFloat) -> Void
    let onOpenSettings: () -> Void

    private var activeItem: QuotaItem? {
        guard let id = store.hoveredItemID else { return nil }
        return store.items.first(where: { $0.id == id })
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Spacer(minLength: 0)

            // Left Detail Card
            if let item = activeItem {
                DetailCardView(
                    item: item,
                    isLoading: store.isLoading,
                    onRefresh: { store.refresh() },
                    onOpenSettings: onOpenSettings
                )
                .transition(.opacity.combined(with: .move(edge: .trailing)))
                .onHover { hovering in
                    store.isHoveringCard = hovering
                    if hovering {
                        store.cancelHide()
                    } else {
                        store.scheduleHideCheck()
                    }
                }
            }

            // Right Floating Pill Dock
            VStack(spacing: 4) {
                if store.items.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                        .padding(16)
                } else {
                    ForEach(store.items) { item in
                        RingItemView(item: item, isHovered: store.hoveredItemID == item.id)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                if hovering {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        store.setHoveredItem(item.id)
                                    }
                                }
                            }
                            .onTapGesture {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    store.toggleHoveredItem(item.id)
                                }
                            }
                    }
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 4)
            .background(
                ZStack {
                    FrostedGlassBackground(material: .hudWindow)
                    Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.42)
                }
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 18,
                        bottomLeadingRadius: 18,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 18,
                        bottomLeadingRadius: 18,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
            )
            .onHover { hovering in
                store.isHoveringDock = hovering
                if hovering {
                    store.cancelHide()
                } else {
                    store.scheduleHideCheck()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        onDragDelta(value.translation.height)
                    }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

// MARK: - Transparent Non-Activating Panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: FloatingPanel!
    private var statusItem: NSStatusItem!
    private var store: QuotaStore!
    private var isUserHidden: Bool = false
    private let collapsedWidth: CGFloat = 68
    private let expandedWidth: CGFloat = 358
    private let panelHeight: CGFloat = 400

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        store = QuotaStore()
        setupStatusBar()
        setupFloatingPanel()
        setupSpaceObservers()
    }

    private var statusMenu: NSMenu!

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "QuotaPulse")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        statusMenu = NSMenu()
        statusMenu.addItem(NSMenuItem(title: "立即刷新额度", action: #selector(refreshNow), keyEquivalent: "r"))
        statusMenu.addItem(NSMenuItem(title: "显示 / 隐藏侧边悬浮栏", action: #selector(togglePanel), keyEquivalent: "h"))
        statusMenu.addItem(NSMenuItem.separator())
        statusMenu.addItem(NSMenuItem(title: "退出 QuotaPulse", action: #selector(quitApp), keyEquivalent: "q"))
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusItem.menu = statusMenu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePanel()
        }
    }

    private func setupFloatingPanel() {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = screenFrame.maxX - collapsedWidth
        let originY = screenFrame.midY - panelHeight / 2

        panel = FloatingPanel(
            contentRect: NSRect(x: originX, y: originY, width: collapsedWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false

        store.onHoverChange = { [weak self] expanded in
            guard let self = self, let screen = NSScreen.main?.visibleFrame else { return }
            let targetWidth = expanded ? self.expandedWidth : self.collapsedWidth
            var frame = self.panel.frame
            frame.size.width = targetWidth
            frame.origin.x = screen.maxX - targetWidth
            self.panel.setFrame(frame, display: true)
        }

        let rootView = FloatingSidebarView(
            store: store,
            onDragDelta: { [weak self] dy in
                guard let self = self, let screen = NSScreen.main?.visibleFrame else { return }
                var frame = self.panel.frame
                let newY = max(screen.minY + 20, min(screen.maxY - frame.height - 20, frame.origin.y - dy))
                frame.origin.y = newY
                frame.origin.x = screen.maxX - frame.width
                self.panel.setFrame(frame, display: true)
            },
            onOpenSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
        panel.orderFrontRegardless()
    }

    private func setupSpaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            self,
            selector: #selector(ensurePanelVisibleAcrossSpaces),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        wsCenter.addObserver(
            self,
            selector: #selector(ensurePanelVisibleAcrossSpaces),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(ensurePanelVisibleAcrossSpaces),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func ensurePanelVisibleAcrossSpaces() {
        guard !isUserHidden, let panel = panel else { return }
        if let screen = NSScreen.main?.visibleFrame {
            var frame = panel.frame
            frame.origin.x = screen.maxX - frame.width
            frame.origin.y = max(screen.minY + 20, min(screen.maxY - frame.height - 20, frame.origin.y))
            panel.setFrame(frame, display: false)
        }
        panel.level = .statusBar
        panel.orderFrontRegardless()
    }

    @objc private func refreshNow() {
        store.refresh()
    }

    @objc private func togglePanel() {
        if panel.isVisible {
            isUserHidden = true
            panel.orderOut(nil)
        } else {
            isUserHidden = false
            ensurePanelVisibleAcrossSpaces()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Main Entry

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
