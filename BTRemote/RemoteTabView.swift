import BTHIDKit
import SwiftUI

enum RemoteMode: String {
    case mouse, keyboard, remote
}

struct RemoteTabView: View {
    let goToSetup: () -> Void

    @AppStorage(AppSettings.remoteModeKey) private var mode = RemoteMode.mouse
    @AppStorage(AppSettings.liveTypingKey) private var liveTyping = true

    var body: some View {
        #if os(macOS)
            NavigationStack { titledContent }
        #else
            NavigationView { titledContent }
                .navigationViewStyle(.stack)
        #endif
    }

    private var titledContent: some View {
        content
            .navigationTitle("PocketMouse")
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .toolbar { menu }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .mouse: PocketMousePanel(goToSetup: goToSetup)
        case .keyboard: KeyboardView(goToSetup: goToSetup)
        case .remote: RemoteView(goToSetup: goToSetup)
        }
    }

    @ToolbarContentBuilder
    private var menu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker(L10n.Remote.mode, selection: $mode) {
                    Label("Mouse", systemImage: "computermouse").tag(RemoteMode.mouse)
                    Label(L10n.Tab.keyboard, systemImage: "keyboard").tag(RemoteMode.keyboard)
                    Label(L10n.Tab.remote, systemImage: "gamecontroller").tag(RemoteMode.remote)
                }
                if mode == .keyboard {
                    Toggle(L10n.Keyboard.liveTyping, isOn: $liveTyping)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
        }
    }
}

struct NotConnectedView: View {
    let icon: String
    let goToSetup: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 56))
                .foregroundColor(.secondary)
            Text(L10n.Remote.notConnectedTitle)
                .font(.title2.weight(.semibold))
            Text(L10n.Remote.notConnectedMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button(L10n.Remote.openSetup, action: goToSetup)
                .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
    #Preview {
        RemoteTabView(goToSetup: {})
    }
#endif


struct PocketMousePanel: View {
    let goToSetup: () -> Void
    @Environment(\.hid) private var hid
    @AppStorage(HIDSettings.developerModeKey) private var developerMode = false
    @AppStorage(AppSettings.touchpadSensitivityKey) private var sensitivity = AppSettings.defaultPointerSensitivity

    var body: some View {
        if hid.isActive || developerMode {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(hid.isActive ? "Bluetooth connected" : "Preview only", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(hid.isActive ? .green : .secondary)
                    Spacer()
                    Button("Setup", action: goToSetup)
                }
                Text("Your wireless trackpad")
                    .font(.title2.bold())
                TrackpadPanel(hid: hid)
                    .frame(maxHeight: .infinity)
                Text("One finger to move • Tap to click • Two fingers to scroll")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                HStack {
                    Image(systemName: "tortoise")
                    Slider(value: $sensitivity, in: 0.5...3)
                    Image(systemName: "hare")
                }
                .accessibilityLabel("Pointer sensitivity")
            }
            .padding()
        } else {
            NotConnectedView(icon: "computermouse", goToSetup: goToSetup)
        }
    }
}
