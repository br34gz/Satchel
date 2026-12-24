//
//  SettingsSheet.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  The settings screen presented from the home toolbar: its navigation
//  destinations and the top-level list linking to every settings page.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

// MARK: - Settings Sheet

private enum SettingsDestination: Hashable {
    case providers
    case providerDetail(instanceId: String)
    case modelGroups
    case modelGroupDetail(groupId: String)
    case usage
    case skills
    // [T-ios-assistant-header-open-soul]
    case soul
    // [T-tools-master-switch]
    case tools
    case memory
    case storage
    case mountedFolders
    case sharedFolders
    case logs
    case appearance
    case background
    case about
    case permissions
    case environments
    // [T-net-ios-phase2]
    case network
    // [T-ios-network-section]
    case tailscale
    case proxies
    case proxyDetail(proxyId: String)
    case containerDns
    // [T-mcp-oauth-deeplink]
    case mcpIntegrations
    case mcpServerDetail(serverId: String)
}

struct SettingsSheet: View {
    @Binding var showTerminal: Bool
    /// [Satchel] For the Browser settings row; nil hides it.
    var browserPool: BrowserTabPool? = nil
    @State private var searchText = ""
    @AppStorage("appearanceMode") private var appearanceMode: Int = 0
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @State private var navPath = NavigationPath()
    @State private var showFeedbackDialog = false
    @AppStorage(SatchelUI.developerItemsKey) private var developerItems = false

    var body: some View {
        NavigationStack(path: $navPath) {
            Group {
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                // [Satchel] Search: pages listed by what is inside them.
                SatchelSettingsSearchResults(query: searchText, hasBrowser: browserPool != nil) { page in
                    navPath.append(page)
                }
            } else {
            List {
                Section {
                    NavigationLink {
                        ProviderInstancesView()
                    } label: {
                        if #available(iOS 26, *) {
                            Label("Manage Providers", systemImage: "key")
                                .listItemTint(Color(UIColor.label))
                        } else {
                            Label("Manage Providers", systemImage: "lock")
                                .listItemTint(Color(UIColor.label))
                        }
                    }

                    NavigationLink {
                        SatchelModelsSettingsView()
                    } label: {
                        Label("Models", systemImage: "pin")
                            .listItemTint(Color(UIColor.label))
                    }

                    NavigationLink {
                        UsageStatsView()
                    } label: {
                        Label("Token Usage", systemImage: "chart.line.uptrend.xyaxis")
                            .listItemTint(Color(UIColor.label))
                    }
                } header: {
                    Text("Models and Providers")
                } footer: {
                    Text("Add providers and sign in to them, pin the models you use and choose the ones for handed-off work, and see what you have used.")
                }

                // [Satchel] How the app looks, and how a chat behaves.
                Section("Chat and Appearance") {
                    NavigationLink(value: SatchelSettingsPage.appearance) {
                        SatchelSettingsRowLabel(page: .appearance)
                    }
                    NavigationLink(value: SatchelSettingsPage.chat) {
                        SatchelSettingsRowLabel(page: .chat)
                    }
                }

                Section("Tools") {
                    // [T-tools-granular-switches] First row: per-tool switches.
                    NavigationLink {
                        ToolsSettingsView()
                    } label: {
                        Label {
                            Text(AppLocalized("Agent Tools"))
                        } icon: {
                            Image(systemName: "wrench.and.screwdriver")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    // [T-sub-agents-v1] Directly under Agent Tools: the two pages
                    // are the tool surface (which tools exist) and the delegation
                    // surface (who runs a delegated task), so they read as a pair.
                    NavigationLink {
                        HelperSettingsView()
                    } label: {
                        Label {
                            Text(AppLocalized("Sub Agents"))
                        } icon: {
                            // [T-agent-icon] Same violet and glyph the agent block
                            // and tool sheet use in chat, so the settings row reads
                            // as the same feature. `glyph` is the bare figure pair
                            // meant for a caller that already draws the disc — the
                            // wider person.2.wave.2 reached the edge of the 21pt
                            // circle at this section's icon size.
                            Image(systemName: HelperAccent.glyph)
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        SkillsManagementView()
                    } label: {
                        Label {
                            Text("Skills")
                        } icon: {
                            Image(systemName: "puzzlepiece.extension")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        SoulSettingsView()
                    } label: {
                        Label {
                            Text("Personality")
                        } icon: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        MemoryManagementView()
                    } label: {
                        Label {
                            Text("Memory")
                        } icon: {
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        MCPIntegrationsView()
                    } label: {
                        Label {
                            Text("MCP Integrations")
                        } icon: {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        EnvironmentVariablesView()
                    } label: {
                        Label {
                            Text("Environment Variables")
                        } icon: {
                            Image(systemName: "terminal")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }

                    // [Satchel] Settings for the two tools opened from the chat list.
                    if browserPool != nil {
                        NavigationLink(value: SatchelSettingsPage.browser) {
                            SatchelSettingsRowLabel(page: .browser)
                        }
                    }
                    NavigationLink(value: SatchelSettingsPage.linux) {
                        SatchelSettingsRowLabel(page: .linux)
                    }
                }

                Section("Data and Privacy") {
                    NavigationLink {
                        StorageManagementView()
                    } label: {
                        Label {
                            Text("Storage")
                        } icon: {
                            Image(systemName: "archivebox")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        SharedFoldersSettingsView()
                    } label: {
                        Label {
                            Text("Shared Folders")
                        } icon: {
                            Image(systemName: "folder.badge.person.crop")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    NavigationLink {
                        MountedFoldersSettingsView()
                    } label: {
                        Label {
                            // [FIX-261024-07] Red dot while a mount needs its
                            // folder re-selected (new device / restored backup).
                            HStack {
                                Text("Mount External Folders")
                                Spacer()
                                MountReauthorizationDot()
                            }
                        } icon: {
                            Image(systemName: "externaldrive.badge.plus")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    if #available(iOS 17.0, *) {
                        NavigationLink {
                            // v2 is the default sync engine; legacy v1
                            // settings page is unreachable from here.
                            CloudSyncSettingsV2View()
                        } label: {
                            Label {
                                Text("iCloud Sync")
                            } icon: {
                                Image(systemName: "icloud")
                                    .font(.system(size: 17))
                                    // [Satchel] Plain outline icons, as in the rest of the app.
                                    .foregroundStyle(Color(UIColor.label))
                                    .frame(width: 26, height: 26)
                            }
                        }
                    }
                    NavigationLink {
                        BackupAndRestoreView()
                    } label: {
                        Label {
                            // Not just "Backup": this screen is both halves of
                            // the feature, and on a new device restore is the
                            // only one the user is looking for.
                            Text("Backup & Restore")
                        } icon: {
                            // arrow.triangle.2.circlepath reads as a round trip
                            // rather than a one-way export.
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }

                // [T-net-ios-phase2] Built-in Tailscale + proxies.
                // [T-ios-network-section] Its own section below Storage (it
                // was one "Network" row in Agent Runtime): routing, proxies,
                // Tailscale, and the Shell Container's DNS, which the Rootfs
                // Management page also keeps.
                Section("Network") {
                    NavigationLink(value: SettingsDestination.network) {
                        settingsRow("Network Routing", symbol: "network", color: .indigo)
                    }
                    NavigationLink(value: SettingsDestination.proxies) {
                        settingsRow("Proxies", symbol: "arrow.triangle.branch", color: .orange)
                    }
                    NavigationLink(value: SettingsDestination.tailscale) {
                        settingsRow("Tailscale", symbol: "point.3.connected.trianglepath.dotted", color: .blue)
                    }
                    NavigationLink(value: SettingsDestination.containerDns) {
                        settingsRow("Shell Container DNS", symbol: "server.rack", color: .teal)
                    }
                    // [FEAT-261019-10] minis-bonjour on/off (default on).
                    LocalDiscoveryToggle()
                }

                    NavigationLink {
                        OffloadPermissionSettingsView()
                    } label: {
                        Label {
                            Text("Permissions")
                        } icon: {
                            Image(systemName: "lock.shield")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    if BiometricAuth.isAvailable {
                        NavigationLink {
                            FaceIDProtectionSettingsView()
                        } label: {
                            Label {
                                Text("\(BiometricAuth.biometryDisplayName) Protection")
                            } icon: {
                                // Match SF Symbol to the device's actual sensor — Touch ID
                                // devices showed a Face ID glyph here before.
                                Image(systemName: BiometricAuth.biometryIconName)
                                    .font(.system(size: 17))
                                    // [Satchel] Plain outline icons, as in the rest of the app.
                                    .foregroundStyle(Color(UIColor.label))
                                    .frame(width: 26, height: 26)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        LogManagementView()
                    } label: {
                        Label {
                            Text("Logs")
                        } icon: {
                            Image(systemName: "doc.text")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }

                    NavigationLink {
                        AboutView()
                    } label: {
                        Label {
                            Text("About Satchel")
                        } icon: {
                            Image(systemName: "info")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    Button {
                        showFeedbackDialog = true
                    } label: {
                        Label {
                            Text("Feedback")
                        } icon: {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.system(size: 17))
                                // [Satchel] Plain outline icons, as in the rest of the app.
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                    .foregroundStyle(.primary)
                    .confirmationDialog("Feedback", isPresented: $showFeedbackDialog, titleVisibility: .visible) {
                        Button("Report a Problem on GitHub") {
                            if let url = Self.makeBugReportURL() { UIApplication.shared.open(url) }
                        }
                        Button("Cancel", role: .cancel) {}
                    }
                    // [Satchel] Tools for finding faults stay out of the
                    // everyday menus unless this is on.
                    Toggle(isOn: $developerItems) {
                        Label {
                            Text("Developer Items")
                        } icon: {
                            Image(systemName: "hammer")
                                .font(.system(size: 17))
                                .foregroundStyle(Color(UIColor.label))
                                .frame(width: 26, height: 26)
                        }
                    }
                } header: {
                    Text("About")
                } footer: {
                    Text("Developer Items adds sync forcing and similar tools to the chat menus.")
                }

            }
            }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("Search settings"))
            .navigationDestination(for: SatchelSettingsPage.self) { page in
                SatchelSettingsPageView(page: page, browserPool: browserPool)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: SettingsDestination.self) { dest in
                switch dest {
                case .providers:
                    ProviderInstancesView()
                case .providerDetail(let id):
                    ProviderInstanceDetailView(instanceId: id)
                case .modelGroups:
                    ModelGroupsView()
                case .modelGroupDetail(let id):
                    ModelGroupDetailView(groupId: id)
                case .usage:
                    UsageStatsView()
                case .skills:
                    SkillsManagementView()
                case .soul:
                    SoulSettingsView()
                case .tools:
                    ToolsSettingsView()
                case .memory:
                    MemoryManagementView()
                case .storage:
                    StorageManagementView()
                case .mountedFolders:
                    MountedFoldersSettingsView()
                case .sharedFolders:
                    SharedFoldersSettingsView()
                case .logs:
                    // Pull a one-shot tab hint from the deep link router
                    // (e.g. `?tab=config-audit`). LogManagementView clears
                    // its local state independently; the published value
                    // here is consumed once and reset to nil.
                    LogManagementView(initialTab: deepLink.pendingLogsTab ?? "logs")
                        .onAppear { deepLink.pendingLogsTab = nil }
                case .appearance:
                    AppearanceSettingsView()
                case .background:
                    EnhancedBackgroundSettingsView()
                case .about:
                    AboutView()
                case .environments:
                    EnvironmentVariablesView()
                case .network:
                    NetworkSettingsView(page: .routing)
                case .tailscale:
                    NetworkSettingsView(page: .tailscale)
                case .proxies:
                    NetworkSettingsView(page: .proxies)
                case .proxyDetail(let proxyId):
                    NetworkSettingsView(page: .proxies, initialEditProxyId: proxyId)
                case .containerDns:
                    ContainerDnsSettingsView()
                case .permissions:
                    OffloadPermissionSettingsView()
                // [T-mcp-oauth-deeplink] Detail = the list view told to open
                // the server's edit sheet on appear; a deleted/unknown server
                // just lands on the list (no crash, sensible fallback).
                case .mcpIntegrations:
                    MCPIntegrationsView()
                case .mcpServerDetail(let serverId):
                    MCPIntegrationsView(initialEditServerId: serverId)
                }
            }
            .onAppear {
                applyPendingDeepLink()
                // Legacy flags — kept so older call sites keep working.
                if deepLink.showEnvironmentVariables {
                    navPath.append(SettingsDestination.environments)
                    deepLink.showEnvironmentVariables = false
                }
                if deepLink.showPermissions {
                    navPath.append(SettingsDestination.permissions)
                    deepLink.showPermissions = false
                }
                // Restore the user's location after a language-change rebuild.
                // AppearanceSettingsView's language picker writes this flag
                // right before flipping `appLanguage`, knowing the root
                // `.id(appLanguage)` will tear the whole tree down. ContentView
                // re-opens the sheet on re-mount; here we push back to the
                // destination so the user lands where they were, now rendered
                // in the new language.
                if let dest = UserDefaults.standard.string(forKey: "pendingSettingsReopen") {
                    UserDefaults.standard.removeObject(forKey: "pendingSettingsReopen")
                    switch dest {
                    case "appearance":
                        navPath.append(SettingsDestination.appearance)
                    default:
                        break
                    }
                }
            }
            .onChange(of: deepLink.pendingSettingsTarget) { _ in
                applyPendingDeepLink()
            }
        }
        // [FEAT-261105-11] Mirrored in Arabic / Persian; a no-op otherwise.
        .settingsLayoutDirection()
        .preferredColorScheme(appearanceMode == 1 ? .light : appearanceMode == 2 ? .dark : nil)
        .appFontScale()
    }

    /// A settings row: a title and a white symbol in a coloured circle, like
    /// every other row on this page.
    private func settingsRow(_ title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 17))
                // [Satchel] Plain outline icons, as in the rest of the app.
                .foregroundStyle(Color(UIColor.label))
                .frame(width: 26, height: 26)
        }
    }

    /// Translate `DeepLinkCoordinator.pendingSettingsTarget` into a
    /// NavigationStack push and clear the pending value. Called from
    /// `onAppear` (cold-start deep link) and `onChange` (deep link
    /// arriving while the sheet is already open).
    ///
    /// `.environments` keeps its existing prefill semantics — the
    /// environments view consumes `pendingEnvVarCreate` separately on
    /// appear, so we only have to navigate here.
    private func applyPendingDeepLink() {
        guard let target = deepLink.pendingSettingsTarget else { return }
        // Reset path so deep links are predictable: a deep link always
        // lands on the requested destination as the only stack entry,
        // not on top of whatever the user was browsing earlier.
        navPath = NavigationPath()
        switch target {
        case .home:
            break // already at Settings root
        case .providers:
            navPath.append(SettingsDestination.providers)
        case .providerDetail(let id):
            navPath.append(SettingsDestination.providers)
            navPath.append(SettingsDestination.providerDetail(instanceId: id))
        case .modelGroups:
            navPath.append(SettingsDestination.modelGroups)
        case .modelGroupDetail(let id):
            navPath.append(SettingsDestination.modelGroups)
            navPath.append(SettingsDestination.modelGroupDetail(groupId: id))
        case .usage:
            navPath.append(SettingsDestination.usage)
        case .skills:
            navPath.append(SettingsDestination.skills)
        case .soul:
            navPath.append(SettingsDestination.soul)
        case .tools:
            navPath.append(SettingsDestination.tools)
        case .memory:
            navPath.append(SettingsDestination.memory)
        case .storage:
            navPath.append(SettingsDestination.storage)
        case .mountedFolders:
            navPath.append(SettingsDestination.mountedFolders)
        case .sharedFolders:
            navPath.append(SettingsDestination.sharedFolders)
        case .logs:
            navPath.append(SettingsDestination.logs)
        case .appearance:
            navPath.append(SettingsDestination.appearance)
        case .background:
            navPath.append(SettingsDestination.background)
        case .about:
            navPath.append(SettingsDestination.about)
        case .permissions:
            navPath.append(SettingsDestination.permissions)
        case .environments:
            navPath.append(SettingsDestination.environments)
        case .network:
            navPath.append(SettingsDestination.network)
        case .tailscale:
            navPath.append(SettingsDestination.tailscale)
        case .proxies:
            navPath.append(SettingsDestination.proxies)
        case .proxyDetail(let id):
            navPath.append(SettingsDestination.proxyDetail(proxyId: id))
        case .containerDns:
            navPath.append(SettingsDestination.containerDns)
        case .mcpIntegrations:
            navPath.append(SettingsDestination.mcpIntegrations)
        case .mcpServerDetail(let id):
            navPath.append(SettingsDestination.mcpServerDetail(serverId: id))
        }
        deepLink.pendingSettingsTarget = nil
    }

    /// Build the GitHub Issue URL with a bilingual bug-report template
    /// pre-filled with platform / OS / app / device info. SwiftUI `Link`
    /// hands the URL to UIApplication.shared.open, which routes to Safari.
    fileprivate static func makeBugReportURL() -> URL? {
        let bundle = Bundle.main
        let appVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let iosVersion = UIDevice.current.systemVersion
        let device = machineIdentifier()

        let body = """
        ## 📝 Problem Summary

        <!-- Briefly describe the issue you encountered -->


        ## 📱 Basic Information

        | Field | Value |
        |-------|-------|
        | Platform | iOS |
        | OS Version | iOS \(iosVersion) |
        | Satchel Version | \(appVersion) (build \(build)) |
        | Device Model | \(device) |

        ## 🔁 Steps to Reproduce

        1.
        2.
        3.

        ## ❌ Error Details

        ```
        paste error here
        ```

        ## ✅ Expected Behavior



        ## 🗂️ Additional Information

        """

        var components = URLComponents(string: "https://github.com/br34gz/Satchel/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "title", value: "[Bug] "),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }

    /// Returns the hardware model identifier, e.g. "iPhone16,2".
    /// `UIDevice.current.model` returns the generic "iPhone" / "iPad" and
    /// isn't useful in a bug report, so we fall back to utsname.
    private static func machineIdentifier() -> String {
        var sys = utsname()
        uname(&sys)
        let id = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
        return id.isEmpty ? UIDevice.current.model : id
    }
}

#Preview {
    ContentView()
}
