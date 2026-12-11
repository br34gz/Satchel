//
//  SatchelUsageView.swift
//  Satchel
//
//  The Usage screen: how much of each OpenCode Go limit is used, straight
//  from OpenCode's usage endpoint, plus a way into the app's own token
//  statistics.
//
//  Endpoint (opencode.ai/docs/go): GET https://opencode.ai/inference/go/v1/usage
//  with the Go API key as a Bearer token. The reply holds three meters,
//  `rolling` (5 hours), `weekly` and `monthly`, each with `status`, `percent`
//  (0-100, share of the limit used) and `resetsAt` (ISO 8601).
//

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
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !model.hasOpenCodeProvider {
                    Section {
                        Text("Add an OpenCode Go provider in Settings to see its limits here.")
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
                Section {
                    NavigationLink {
                        UsageStatsView()
                    } label: {
                        Label("Token use on this device", systemImage: "chart.bar")
                    }
                } footer: {
                    Text("Counted by Satchel from your chats, per model.")
                }
            }
            .navigationTitle("Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(Text("Refresh usage"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await model.refresh() }
            .task { await model.refresh() }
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
