import SwiftUI

/// Settings › Linux System: the Live JIT switch.
///
/// With it on, Linux programs are translated to native code as they run,
/// which is several times faster than the built-in recorded code alone. iOS
/// only allows that for an app that has been granted JIT permission, which
/// SideStore and StikDebug can do each time the app is opened.
struct SatchelLiveJITSection: View {
    @State private var wanted = ISHKernel.isLiveJITEnabled()
    @State private var hasPermission = ISHKernel.hasJITPermission()
    private let active = ISHKernel.liveJITActive()

    var body: some View {
        Section {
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
            HStack {
                Text("JIT Permission")
                Spacer()
                Text(hasPermission ? "Granted" : "Not granted")
                    .foregroundStyle(hasPermission ? SatchelStyle.good : SatchelStyle.secondaryText)
            }
        } header: {
            Text("Speed")
        } footer: {
            Text("Live JIT runs Linux programs several times faster. Before opening Satchel, enable JIT for it in SideStore or StikDebug, then turn this on and open Satchel again. Without permission Satchel runs as normal. Experimental: if Linux programs start crashing, turn it off.")
        }
        .onAppear { hasPermission = ISHKernel.hasJITPermission() }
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
