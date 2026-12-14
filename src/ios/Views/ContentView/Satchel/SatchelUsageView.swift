//
//  SatchelUsageView.swift
//  Satchel
//
//  The Usage screen: what each provider reports of its own limits (OpenCode
//  Go's three meters from its usage endpoint, any other provider through the
//  app's quota adapters), then tokens per model from the app's own record
//  of every request it sent.
//
//  Endpoint (opencode.ai/docs/go): GET https://opencode.ai/inference/go/v1/usage
//  with the Go API key as a Bearer token. The reply holds three meters,
//  `rolling` (5 hours), `weekly` and `monthly`, each with `status`, `percent`
//  (0-100, share of the limit used) and `resetsAt` (ISO 8601).
//

import SQLite3
import SwiftUI
import UIKit

struct OpenCodeGoUsage: Decodable {
    struct Meter: Decodable {
        let status: String?
        let percent: Double?
        let resetsAt: String?
    }
    struct Meters: Decodable {
        let rolling: Meter?
        let weekly: Meter?
        let monthly: Meter?
    }
    let usage: Meters
}

private struct OpenCodeErrorBody: Decodable {
    struct Inner: Decodable { let message: String? }
    let error: Inner?
}

@MainActor
final class SatchelUsageModel: ObservableObject {
    enum AccountState {
        case loading
        case loaded(OpenCodeGoUsage, Date)
        case failed(String)
    }
    struct Account: Identifiable {
        let id: String
        let label: String
        var state: AccountState
    }

    @Published var accounts: [Account] = []
    @Published var hasOpenCodeProvider = true

    static let endpoint = URL(string: "https://opencode.ai/inference/go/v1/usage")!

    func refresh() async {
        // Only providers pointed at opencode.ai itself: the key must never be
        // sent to a relay or any other host.
        let instances = ProviderConfigStore.shared.instances.filter { $0.isEnabled && $0.isOpenCodeChannel }
        hasOpenCodeProvider = !instances.isEmpty
        if accounts.map(\.id) != instances.map(\.id) {
            accounts = instances.map { Account(id: $0.id, label: $0.label, state: .loading) }
        }
        for instance in instances {
            let state = await Self.fetch(instanceId: instance.id)
            if let i = accounts.firstIndex(where: { $0.id == instance.id }) {
                accounts[i].state = state
            }
        }
    }

    private static func fetch(instanceId: String) async -> AccountState {
        guard let key = ProviderKeychainHelper.loadAPIKey(instanceId: instanceId), !key.isEmpty else {
            return .failed("No API key is saved for this provider.")
        }
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                if let body = try? JSONDecoder().decode(OpenCodeErrorBody.self, from: data),
                   let message = body.error?.message, !message.isEmpty {
                    return .failed(message)
                }
                if code == 401 { return .failed("OpenCode did not accept this API key.") }
                return .failed("OpenCode answered with status \(code).")
            }
            let usage = try JSONDecoder().decode(OpenCodeGoUsage.self, from: data)
            return .loaded(usage, Date())
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func resetDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

/// The one number worth seeing without opening Usage: how full the fullest
/// OpenCode limit is. Fetched at most every five minutes, when the list shows.
@MainActor
final class SatchelUsageSummary: ObservableObject {
    static let shared = SatchelUsageSummary()

    @Published private(set) var highestPercent: Int?
    private var lastFetch = Date.distantPast
    private let model = SatchelUsageModel()

    func refreshIfStale() {
        guard Date().timeIntervalSince(lastFetch) > 300 else { return }
        lastFetch = Date()
        Task {
            await model.refresh()
            var highest: Double?
            for account in model.accounts {
                guard case .loaded(let usage, _) = account.state else { continue }
                for meter in [usage.usage.rolling, usage.usage.weekly, usage.usage.monthly] {
                    if let percent = meter?.percent { highest = max(highest ?? 0, percent) }
                }
            }
            highestPercent = highest.map { Int($0.rounded()) }
        }
    }
}

struct SatchelUsageView: View {
    @StateObject private var model = SatchelUsageModel()
    @StateObject private var breakdown = SatchelUsageBreakdown()
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    /// Set by a provider's "open its console" row.
    @State private var consoleURL: URL?

    /// Providers other than OpenCode Go. Each shows whatever its own service
    /// reports (a balance, a subscription window), or nothing if it reports
    /// nothing.
    private var otherProviders: [ProviderInstance] {
        store.instances.filter { $0.isEnabled && !$0.isOpenCodeChannel }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.instances.filter(\.isEnabled).isEmpty {
                    Section {
                        Text("Add a provider in Settings to see its limits and what you have used.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(model.accounts) { account in
                    Section {
                        accountContent(account)
                    } header: {
                        Text(verbatim: account.label.isEmpty ? "OpenCode Go" : account.label)
                    } footer: {
                        if case .loaded(_, let at) = account.state {
                            Text("Limits come from OpenCode. Updated \(at.formatted(date: .omitted, time: .shortened)).")
                        }
                    }
                }
                ForEach(otherProviders) { instance in
                    ProviderQuotaSection(instance: instance, consoleURL: $consoleURL)
                }
                byModelSection
            }
            .navigationTitle("Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(Text("Refresh usage"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await refreshAll() }
            .task { await refreshAll() }
            .onChange(of: consoleURL) { url in
                guard let url else { return }
                UIApplication.shared.open(url)
                consoleURL = nil
            }
        }
    }

    private func refreshAll() async {
        async let limits: Void = model.refresh()
        async let counts: Void = breakdown.load()
        _ = await (limits, counts)
    }

    // MARK: By model

    @ViewBuilder
    private var byModelSection: some View {
        Section {
            Picker("Period", selection: $breakdown.period) {
                ForEach(SatchelUsageBreakdown.Period.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            if breakdown.rows.isEmpty {
                Text(breakdown.isLoaded ? "Nothing used in this period." : "Counting")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(breakdown.rows) { row in
                    SatchelUsageModelRow(row: row, largest: breakdown.rows.first?.total ?? 1)
                }
                if breakdown.subAgentTokens > 0, breakdown.totalTokens > 0 {
                    LabeledContent("Sub Agent Work") {
                        Text(verbatim: SatchelUsageBreakdown.share(breakdown.subAgentTokens, of: breakdown.totalTokens)
                             + " of tokens")
                    }
                    .font(.subheadline)
                }
            }
            NavigationLink {
                UsageStatsView()
            } label: {
                Label("All-Time Detail", systemImage: "chart.bar")
            }
        } header: {
            Text("By Model")
        } footer: {
            Text("Counted by Satchel from the requests it sent, for any provider. Use from other apps on the same key is not included, though it does count toward the limits above.")
        }
    }

    @ViewBuilder
    private func accountContent(_ account: SatchelUsageModel.Account) -> some View {
        switch account.state {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking limits")
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label {
                Text(verbatim: message)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .foregroundStyle(.secondary)
        case .loaded(let usage, _):
            SatchelUsageMeterRow(title: "5 hour window", meter: usage.usage.rolling)
            SatchelUsageMeterRow(title: "This week", meter: usage.usage.weekly)
            SatchelUsageMeterRow(title: "This month", meter: usage.usage.monthly)
        }
    }
}

// MARK: - What each model used

/// Tokens per model over a period, from the app's own record of every
/// request it sent. Works for any provider, because nothing is asked of one.
@MainActor
final class SatchelUsageBreakdown: ObservableObject {
    enum Period: Int, CaseIterable, Identifiable {
        case today, week, month, all
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .today: return "Today"
            case .week: return "7 Days"
            case .month: return "30 Days"
            case .all: return "All"
            }
        }
        var start: Date {
            let calendar = Calendar.current
            switch self {
            case .today: return calendar.startOfDay(for: Date())
            case .week: return calendar.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
            case .month: return calendar.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
            case .all: return .distantPast
            }
        }
    }

    struct Row: Identifiable {
        let id: String
        var name: String
        var input = 0
        var output = 0
        var cached = 0
        var requests = 0
        var subAgent = 0
        var total: Int { input + output + cached }
    }

    @Published var period: Period = .week {
        didSet { rebuild() }
    }
    @Published private(set) var rows: [Row] = []
    @Published private(set) var totalTokens = 0
    @Published private(set) var subAgentTokens = 0
    @Published private(set) var isLoaded = false

    private var records: [ChatStore.UsageRecord] = []
    private var children: Set<String> = []

    func load() async {
        records = await ChatStore.shared.fetchUsageStats()
        children = await ChatStore.shared.satchelChildSessionIds()
        isLoaded = true
        rebuild()
    }

    private func rebuild() {
        let start = period.start
        let known = Dictionary(ProviderConfigStore.shared.modelEntries.map { ($0.model.id, $0.model.displayName) },
                               uniquingKeysWith: { first, _ in first })
        var byModel: [String: Row] = [:]
        var all = 0
        var handedOff = 0
        for record in records where record.date >= start {
            let key = record.modelId.isEmpty ? "?" : record.modelId
            let name = record.modelDisplayName.flatMap { $0.isEmpty ? nil : $0 }
                ?? known[record.modelId]
                ?? (record.modelId.isEmpty ? "Unknown Model" : record.modelId)
            var row = byModel[key] ?? Row(id: key, name: name)
            let cached = record.usage.cacheReadTokens + record.usage.cacheCreationTokens
            row.input += record.usage.inputTokens
            row.output += record.usage.outputTokens
            row.cached += cached
            row.requests += 1
            let sum = record.usage.inputTokens + record.usage.outputTokens + cached
            if children.contains(record.sessionId) {
                row.subAgent += sum
                handedOff += sum
            }
            all += sum
            byModel[key] = row
        }
        rows = byModel.values.sorted { $0.total > $1.total }
        totalTokens = all
        subAgentTokens = handedOff
    }

    static func count(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 10_000 { return String(format: "%.0fk", Double(value) / 1000) }
        if value >= 1000 { return String(format: "%.1fk", Double(value) / 1000) }
        return String(value)
    }

    static func share(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "0%" }
        let percent = Double(part) / Double(whole) * 100
        return percent > 0 && percent < 1 ? "<1%" : String(format: "%.0f%%", percent)
    }
}

struct SatchelUsageModelRow: View {
    let row: SatchelUsageBreakdown.Row
    let largest: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: row.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: SatchelUsageBreakdown.count(row.total))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
            }
            ProgressView(value: Double(row.total), total: Double(max(largest, 1)))
                .tint(Color.accentColor)
            Text(verbatim: detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = ["In " + SatchelUsageBreakdown.count(row.input), "Out " + SatchelUsageBreakdown.count(row.output)]
        if row.cached > 0 { parts.append("Cached " + SatchelUsageBreakdown.count(row.cached)) }
        parts.append(row.requests == 1 ? "1 request" : "\(row.requests) requests")
        if row.subAgent > 0 {
            parts.append(SatchelUsageBreakdown.share(row.subAgent, of: row.total) + " by sub agents")
        }
        return parts.joined(separator: " · ")
    }
}

extension ChatStore {
    /// The chats that are a sub agent's own hidden session.
    func satchelChildSessionIds() -> Set<String> {
        var statement: OpaquePointer?
        var ids: Set<String> = []
        if sqlite3_prepare_v2(db, "SELECT id FROM sessions WHERE parent_session_id IS NOT NULL", -1, &statement, nil) == SQLITE_OK {
            while sqlite3_step(statement) == SQLITE_ROW {
                if let text = sqlite3_column_text(statement, 0) { ids.insert(String(cString: text)) }
            }
        }
        sqlite3_finalize(statement)
        return ids
    }
}

struct SatchelUsageMeterRow: View {
    let title: String
    let meter: OpenCodeGoUsage.Meter?

    private var percent: Double { min(max(meter?.percent ?? 0, 0), 100) }
    private var isLimited: Bool { meter?.status == "rate-limited" }

    private var tint: Color {
        if isLimited || percent >= 100 { return .red }
        if percent >= 80 { return .orange }
        return .accentColor
    }

    private var resetText: String {
        guard let date = SatchelUsageModel.resetDate(meter?.resetsAt) else { return "" }
        let relative = date.formatted(.relative(presentation: .named))
        return isLimited ? "Limit reached. Resets \(relative)" : "Resets \(relative)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title)
                    .font(.body.weight(.semibold))
                Spacer()
                if meter == nil {
                    Text("No data")
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: "\(Int(percent.rounded()))%")
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                }
            }
            ProgressView(value: percent, total: 100)
                .tint(tint)
            if !resetText.isEmpty {
                Text(verbatim: resetText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: "\(Int(percent.rounded())) percent used. \(resetText)"))
    }
}
