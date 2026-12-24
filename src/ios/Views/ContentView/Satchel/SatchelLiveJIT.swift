import SwiftUI

/// Settings › Linux System: the Live JIT switch.
///
/// With it on, Linux programs are translated to native code as they run,
/// which is several times faster than the built-in recorded code alone. iOS
/// only allows that for an app that has been granted JIT permission, which
/// SideStore and StikDebug can do each time the app is opened.
struct SatchelLiveJITSection: View {
    @State private var recorded = ISHKernel.isAOJITEnabled()
    @State private var wanted = ISHKernel.isLiveJITEnabled()
    @State private var usesScript = ISHKernel.usesJITScript()
    @State private var hasPermission = ISHKernel.hasJITPermission()
    private let active = ISHKernel.liveJITActive()

    var body: some View {
        Section {
            Toggle("Recorded Speed-Up Code", isOn: $recorded)
                .onChange(of: recorded) { on in
                    ISHKernel.setAOJITEnabled(on)
                    SatchelHaptics.tick()
                }
            HStack {
                Text("Programs Sped Up")
                Spacer()
                Text(verbatim: recorded ? "\(Self.recordedCount())" : "Off")
                    .foregroundStyle(SatchelStyle.secondaryText)
            }
            Toggle("Live JIT", isOn: $wanted)
                .onChange(of: wanted) { on in
                    ISHKernel.setLiveJITEnabled(on)
                    SatchelHaptics.tick()
                }
            HStack {
                Text("Status")
                Spacer()
                Text(status)
                    .foregroundStyle(statusColor)
                    .multilineTextAlignment(.trailing)
            }
            if wanted {
                Toggle("Use StikDebug's Script", isOn: $usesScript)
                    .onChange(of: usesScript) { on in
                        ISHKernel.setUsesJITScript(on)
                        SatchelHaptics.tick()
                    }
            }
            HStack {
                Text("JIT Permission")
                Spacer()
                Text(hasPermission ? "Granted" : "Not granted")
                    .foregroundStyle(hasPermission ? SatchelStyle.good : SatchelStyle.secondaryText)
            }
        } header: {
            Text("Speed")
        } footer: {
            Text("Recorded code speeds up the programs used most and needs nothing from you. Live JIT speeds up everything else, and is experimental.\n\nTo use Live JIT on iOS 26 with an iPhone 13 or newer: in StikDebug, touch and hold Satchel, choose Assign Script and pick universal.js. Then turn Live JIT on here, close Satchel, and open it from StikDebug with Enable JIT.\n\nIf Satchel freezes as it opens, StikDebug has no script assigned: open Satchel from the Home Screen instead and it runs as normal. On older iPhones or iOS versions, turn Use StikDebug's Script off.")
        }
        .onAppear { hasPermission = ISHKernel.hasJITPermission() }
    }

    /// How many programs and libraries have recorded code in use, read from
    /// the engine's own report ("images: 23 in use, 0 rejected").
    private static func recordedCount() -> Int {
        let report = ISHKernel.aojitStatusReport()
        guard let range = report.range(of: "images: ") else { return 0 }
        let digits = report[range.upperBound...].prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    private var status: String {
        if active { return wanted ? "On" : "On until Satchel is reopened" }
        if !wanted { return "Off" }
        return hasPermission ? "Starts when Satchel is reopened" : "Waiting for JIT permission"
    }

    private var statusColor: Color {
        if active && wanted { return SatchelStyle.good }
        if wanted && !hasPermission { return SatchelStyle.warning }
        return SatchelStyle.secondaryText
    }
}
