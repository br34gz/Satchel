//
//  SatchelSettingsSearch.swift
//  Satchel
//
//  Search for Settings. Each page is listed with the settings found inside
//  it, so typing "return key" or "font" finds the page that holds it.
//

import SwiftUI
import UIKit

enum SatchelSettingsPage: String, Hashable, CaseIterable, Identifiable {
    case providers, modelGroups, tokenUsage
    case appearance, chat
    case tools, subAgents, skills, personality, memory, mcp, environment
    case browser, linux
    case storage, sharedFolders, mountedFolders, iCloud, backup
    case permissions, faceID
    case logs, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .providers: return "Manage Providers"
        case .modelGroups: return "Models"
        case .tokenUsage: return "Token Usage"
        case .appearance: return "Appearance"
        case .chat: return "Chat"
        case .tools: return "Agent Tools"
        case .subAgents: return "Sub Agents"
        case .skills: return "Skills"
        case .personality: return "Personality"
        case .memory: return "Memory"
        case .mcp: return "MCP Integrations"
        case .environment: return "Environment Variables"
        case .browser: return "Browser"
        case .linux: return "Linux System"
        case .storage: return "Storage"
        case .sharedFolders: return "Shared Folders"
        case .mountedFolders: return "Mount External Folders"
        case .iCloud: return "iCloud Sync"
        case .backup: return "Backup & Restore"
        case .permissions: return "Permissions"
        case .faceID: return "\(BiometricAuth.biometryDisplayName) Protection"
        case .logs: return "Logs"
        case .about: return "About Satchel"
        }
    }

    var symbol: String {
        switch self {
        case .providers: return "key"
        case .modelGroups: return "pin"
        case .tokenUsage: return "chart.line.uptrend.xyaxis"
        case .appearance: return "paintbrush"
        case .chat: return "bubble.left"
        case .tools: return "wrench.and.screwdriver"
        case .subAgents: return "person.2"
        case .skills: return "puzzlepiece.extension"
        case .personality: return "sparkles"
        case .memory: return "brain.head.profile"
        case .mcp: return "point.3.connected.trianglepath.dotted"
        case .environment: return "curlybraces"
        case .browser: return "globe"
        case .linux: return "terminal"
        case .storage: return "archivebox"
        case .sharedFolders: return "folder.badge.person.crop"
        case .mountedFolders: return "externaldrive"
        case .iCloud: return "icloud"
        case .backup: return "arrow.clockwise.icloud"
        case .permissions: return "hand.raised"
        case .faceID: return BiometricAuth.biometryIconName
        case .logs: return "doc.text"
        case .about: return "info.circle"
        }
    }

    /// Words for the settings inside the page, and other names people use.
    var keywords: String {
        switch self {
        case .providers: return "api key oauth opencode openai anthropic model provider login account"
        case .modelGroups: return "pinned models default model thinking fallback groups order sub agent routine work light work hard work handed off delegate cheap strong planning"
        case .tokenUsage: return "tokens cost spend statistics"
        case .appearance: return "theme dark light font size text size language reading font serif"
        case .chat: return "return key send newline keep screen awake screen saver auto-focus keyboard "
            + "confirm before stopping thinking collapse steps tool calls on launch open to last chat new chat"
        case .tools: return "tools switches enable disable web search shell"
        case .subAgents: return "helpers delegate agents"
        case .skills: return "skills install slash commands"
        case .personality: return "soul persona name instructions system prompt character"
        case .memory: return "memories remember forget"
        case .mcp: return "mcp servers connectors integrations"
        case .environment: return "env variables secrets"
        case .browser: return "browser search engine duckduckgo google user agent desktop cookies tabs clear data"
        case .linux: return "rootfs alpine packages shell terminal reset"
        case .storage: return "disk space delete cache files"
        case .sharedFolders: return "share folders files app"
        case .mountedFolders: return "mount folder external files icloud drive"
        case .iCloud: return "sync devices cloud"
        case .backup: return "backup restore export import"
        case .permissions: return "permissions approve allow ask offload"
        case .faceID: return "face id touch id lock passcode privacy biometric"
        case .logs: return "logs diagnostics crash debug"
        case .about: return "version build github licence license open minis"
        }
    }

    /// Pages that exist on this device, in the order Settings lists them.
    static func available(hasBrowser: Bool) -> [SatchelSettingsPage] {
        allCases.filter { page in
            switch page {
            case .browser: return hasBrowser
            case .iCloud:
                if #available(iOS 17.0, *) { return SatchelEntitlements.hasCloudSync }
                return false
            case .faceID: return BiometricAuth.isAvailable
            default: return true
            }
        }
    }

    func matches(_ query: String) -> Bool {
        let haystack = (title + " " + keywords).lowercased()
        let terms = query.lowercased().split(separator: " ")
        return !terms.isEmpty && terms.allSatisfy { haystack.contains($0) }
    }
}

/// The screen a settings page opens.
struct SatchelSettingsPageView: View {
    let page: SatchelSettingsPage
    let browserPool: BrowserTabPool?

    var body: some View {
        switch page {
        case .providers: ProviderInstancesView()
        case .modelGroups: SatchelModelsSettingsView()
        case .tokenUsage: UsageStatsView()
        case .appearance: AppearanceSettingsView()
        case .chat: AppearanceSettingsView(page: .chat)
        case .tools: ToolsSettingsView()
        case .subAgents: HelperSettingsView()
        case .skills: SkillsManagementView()
        case .personality: SoulSettingsView()
        case .memory: MemoryManagementView()
        case .mcp: MCPIntegrationsView()
        case .environment: EnvironmentVariablesView()
        case .browser:
            if let browserPool {
                BrowserManagementView(pool: browserPool)
            } else {
                EmptyView()
            }
        case .linux: RootfsManagementView()
        case .storage: StorageManagementView()
        case .sharedFolders: SharedFoldersSettingsView()
        case .mountedFolders: MountedFoldersSettingsView()
        case .iCloud:
            if #available(iOS 17.0, *) {
                CloudSyncSettingsV2View()
            } else {
                EmptyView()
            }
        case .backup: BackupAndRestoreView()
        case .permissions: OffloadPermissionSettingsView()
        case .faceID: FaceIDProtectionSettingsView()
        case .logs: LogManagementView()
        case .about: AboutView()
        }
    }
}

/// A Settings row in the app's plain outline style.
struct SatchelSettingsRowLabel: View {
    let page: SatchelSettingsPage

    var body: some View {
        Label {
            Text(verbatim: page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(size: 17))
                .foregroundStyle(Color(UIColor.label))
                .frame(width: 26, height: 26)
        }
    }
}

/// The list shown while searching Settings.
struct SatchelSettingsSearchResults: View {
    let query: String
    let hasBrowser: Bool
    let open: (SatchelSettingsPage) -> Void

    var body: some View {
        let results = SatchelSettingsPage.available(hasBrowser: hasBrowser).filter { $0.matches(query) }
        List {
            if results.isEmpty {
                Text(verbatim: "No settings match \u{201C}\(query)\u{201D}")
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(results) { page in
                    Button {
                        open(page)
                    } label: {
                        HStack {
                            SatchelSettingsRowLabel(page: page)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color(UIColor.tertiaryLabel))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
